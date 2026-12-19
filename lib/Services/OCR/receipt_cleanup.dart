import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;

/// Erkennt auf einem Foto den Beleg-Bereich (helle Fläche), entzerrt die
/// Perspektive und liefert ein kontrast-normalisiertes PNG für die OCR.
///
/// 100 % offline (nur `package:image`), keine Netzwerkzugriffe.
class ReceiptCleanup {
  ReceiptCleanup._();

  /// Liefert den Pfad des bereinigten Bildes oder null, wenn kein sinnvoller
  /// Beleg-Bereich erkannt wurde (z. B. wenn das Bild bereits der Beleg ist).
  static Future<String?> prepare(String sourcePath, String outDir) async {
    return Isolate.run(() => _prepareSync(sourcePath, outDir));
  }

  static String? _prepareSync(String sourcePath, String outDir) {
    try {
      final bytes = File(sourcePath).readAsBytesSync();
      var decoded = img.decodeImage(bytes);
      if (decoded == null) return null;
      // EXIF-Orientierung anwenden (die native OCR wertet sie nicht aus).
      decoded = img.bakeOrientation(decoded);

      // Arbeitskopie auf max. 2000 px lange Seite begrenzen.
      final longSide = math.max(decoded.width, decoded.height);
      img.Image work = decoded;
      if (longSide > 2000) {
        final scale = 2000 / longSide;
        work = img.copyResize(
          decoded,
          width: (decoded.width * scale).round(),
          height: (decoded.height * scale).round(),
          interpolation: img.Interpolation.average,
        );
      }
      work = img.grayscale(work);

      // Kleine Maske (Breite ~400) für Projektion und Ecken-Erkennung.
      const maskWidth = 400;
      var small = img.copyResize(
        work.clone(),
        width: maskWidth,
        height: math.max(1, (work.height * maskWidth / work.width).round()),
      );
      var sw = small.width;
      var sh = small.height;

      // Luminanz einmal in ein Byte-Array extrahieren (schnellere Schleifen).
      final lum = Uint8List(sw * sh);
      var li = 0;
      for (final p in small) {
        lum[li++] = p.r.toInt().clamp(0, 255);
      }
      var threshold = _otsu(small) * 255.0;

      // Schräglage schätzen und korrigieren (nur wenn deutlich).
      final skew = _estimateSkew(lum, sw, sh, threshold);
      if (skew.abs() >= 1.0) {
        work = img.copyRotate(work,
            angle: -skew, interpolation: img.Interpolation.linear);
        small = img.copyResize(
          work.clone(),
          width: maskWidth,
          height: math.max(1, (work.height * maskWidth / work.width).round()),
        );
        sw = small.width;
        sh = small.height;
        var li2 = 0;
        for (final p in small) {
          lum[li2++] = p.r.toInt().clamp(0, 255);
        }
        threshold = _otsu(small) * 255.0;
      }

      final rowHits = List<int>.filled(sh, 0);
      final colHits = List<int>.filled(sw, 0);
      for (var y = 0; y < sh; y++) {
        for (var x = 0; x < sw; x++) {
          if (lum[y * sw + x] > threshold) {
            rowHits[y]++;
            colHits[x]++;
          }
        }
      }

      final rowProfile = List<double>.generate(sh, (y) => rowHits[y] / sw);
      final colProfile = List<double>.generate(sw, (x) => colHits[x] / sh);

      final rowRun = _longestRun(rowProfile);
      final colRun = _longestRun(colProfile);
      if (rowRun == null || colRun == null) return null;

      final y0 = (rowRun[0] / sh * work.height).round().clamp(0, work.height - 1);
      final y1 = (rowRun[1] / sh * work.height).round().clamp(1, work.height);
      final x0 = (colRun[0] / sw * work.width).round().clamp(0, work.width - 1);
      final x1 = (colRun[1] / sw * work.width).round().clamp(1, work.width);
      final cropW = x1 - x0;
      final cropH = y1 - y0;

      // Zu klein oder praktisch das ganze Bild? Dann nicht zuschneiden.
      if (cropW < work.width * 0.2 || cropH < work.height * 0.2) return null;
      if (cropW > work.width * 0.95 && cropH > work.height * 0.95) return null;

      // Perspektive entzerren, wenn vier plausible Beleg-Ecken gefunden werden.
      img.Image? cleaned;
      final quad =
          _detectQuad(lum, sw, sh, rowRun, colRun, threshold);
      if (quad != null) {
        cleaned = _rectify(work, quad, sw);
      }
      cleaned ??= img.copyCrop(work, x: x0, y: y0, width: cropW, height: cropH);
      cleaned = _normalizeAndStretch(cleaned);

      final outPath = path.join(
          outDir, 'ocr_clean_${DateTime.now().millisecondsSinceEpoch}.png');
      File(outPath).writeAsBytesSync(img.encodePng(cleaned));
      return outPath;
    } catch (_) {
      return null;
    }
  }

  /// Vier Ecken des hellen Belegs über Extrempunkte der hellen Maske.
  static _Quad? _detectQuad(Uint8List lum, int w, int h, List<int> rowRun,
      List<int> colRun, double threshold) {
    int? tlX, tlY, trX, trY, blX, blY, brX, brY;
    var minSum = 1 << 31;
    var maxSum = -1;
    var minDiff = 1 << 31;
    var maxDiff = -1;
    var bright = 0;
    for (var y = rowRun[0]; y < rowRun[1]; y++) {
      for (var x = colRun[0]; x < colRun[1]; x++) {
        if (lum[y * w + x] <= threshold) continue;
        bright++;
        final sum = x + y;
        final diff = x - y;
        if (sum < minSum) {
          minSum = sum;
          tlX = x;
          tlY = y;
        }
        if (sum > maxSum) {
          maxSum = sum;
          brX = x;
          brY = y;
        }
        if (diff > maxDiff) {
          maxDiff = diff;
          trX = x;
          trY = y;
        }
        if (diff < minDiff) {
          minDiff = diff;
          blX = x;
          blY = y;
        }
      }
    }
    if (tlX == null || trX == null || blX == null || brX == null) return null;
    if (bright < w * h * 0.05) return null;

    final quad = _Quad(tlX, tlY!, trX, trY!, blX, blY!, brX, brY!);
    // Fläche per Shoelace – muss zur hellen Fläche passen (nicht entartet).
    final area = quad.area();
    if (area < bright * 0.5 || area < w * h * 0.05) return null;
    return quad;
  }

  /// Entzerrt das Viereck auf ein Rechteck (Perspektiv-Korrektur).
  static img.Image? _rectify(img.Image work, _Quad quad, int smallWidth) {
    try {
      final scale = work.width / smallWidth;
      double dist(int ax, int ay, int bx, int by) {
        final dx = (bx - ax) * scale;
        final dy = (by - ay) * scale;
        return math.sqrt(dx * dx + dy * dy);
      }

      final topW = dist(quad.tlX, quad.tlY, quad.trX, quad.trY);
      final bottomW = dist(quad.blX, quad.blY, quad.brX, quad.brY);
      final leftH = dist(quad.tlX, quad.tlY, quad.blX, quad.blY);
      final rightH = dist(quad.trX, quad.trY, quad.brX, quad.brY);

      var outW = math.max(topW, bottomW).round();
      var outH = math.max(leftH, rightH).round();
      if (outW < 50 || outH < 50) return null;
      // Speicher/Zeit begrenzen.
      final longOut = math.max(outW, outH);
      if (longOut > 2400) {
        final s = 2400 / longOut;
        outW = (outW * s).round();
        outH = (outH * s).round();
      }

      return img.copyRectify(
        work,
        topLeft: img.Point(quad.tlX * scale, quad.tlY * scale),
        topRight: img.Point(quad.trX * scale, quad.trY * scale),
        bottomLeft: img.Point(quad.blX * scale, quad.blY * scale),
        bottomRight: img.Point(quad.brX * scale, quad.brY * scale),
        interpolation: img.Interpolation.linear,
        toImage: img.Image(
            width: outW, height: outH, numChannels: work.numChannels),
      );
    } catch (_) {
      return null;
    }
  }

  /// Schätzt die Schräglage (Grad, -8..8) über die Peakedness der
  /// Zeilen-Projektion der hellen Pixel.
  static double _estimateSkew(
      Uint8List lum, int w, int h, double threshold) {
    final points = <int>[];
    for (var i = 0; i < lum.length; i++) {
      if (lum[i] > threshold) points.add(i);
    }
    if (points.length < 100) return 0;

    final hist = List<int>.filled(h + w, 0);
    var bestAngle = 0.0;
    var bestScore = -1.0;
    for (var a = -8.0; a <= 8.0; a += 1.0) {
      final rad = a * math.pi / 180;
      final sin = math.sin(rad);
      final cos = math.cos(rad);
      hist.fillRange(0, hist.length, 0);
      for (final p in points) {
        final x = p % w;
        final y = p ~/ w;
        final y2 = ((y * cos - x * sin).round() + w).clamp(0, hist.length - 1);
        hist[y2]++;
      }
      var score = 0.0;
      for (final v in hist) {
        if (v > 0) score += v * v;
      }
      if (score > bestScore) {
        bestScore = score;
        bestAngle = a;
      }
    }
    return bestAngle;
  }

  /// Längster zusammenhängender Bereich, in dem das Profil über einem
  /// adaptiven Schwellwert liegt. Kleine Lücken (Textzeilen auf dem Beleg)
  /// werden toleriert. Rückgabe: [start, endExklusiv] oder null.
  static List<int>? _longestRun(List<double> profile) {
    if (profile.isEmpty) return null;
    final maxProfile = profile.reduce((a, b) => a > b ? a : b);
    final threshold = math.max(0.08, maxProfile * 0.2);
    final maxGap = (profile.length * 0.02).round().clamp(2, 20);

    int? bestStart;
    int? bestEnd;
    int? curStart;
    var curEnd = 0;
    var gap = 0;

    void finishRun() {
      if (curStart == null) return;
      if (bestStart == null || curEnd - curStart! > bestEnd! - bestStart!) {
        bestStart = curStart;
        bestEnd = curEnd;
      }
      curStart = null;
      gap = 0;
    }

    for (var i = 0; i < profile.length; i++) {
      if (profile[i] >= threshold) {
        curStart ??= i;
        curEnd = i + 1;
        gap = 0;
      } else if (curStart != null) {
        gap++;
        if (gap > maxGap) finishRun();
      }
    }
    finishRun();

    if (bestStart == null || bestEnd == null) return null;
    if (bestEnd! - bestStart! < profile.length * 0.1) return null;
    return [bestStart!, bestEnd!];
  }

  /// Otsu-Schwellwert (0..1) aus dem Graustufen-Histogramm.
  static double _otsu(img.Image gray) {
    final hist = List<int>.filled(256, 0);
    for (final p in gray) {
      final v = (p.luminanceNormalized * 255).round().clamp(0, 255);
      hist[v]++;
    }
    final total = hist.fold<int>(0, (a, b) => a + b);
    if (total == 0) return 0.5;
    double sumAll = 0;
    for (var i = 0; i < 256; i++) {
      sumAll += i * hist[i];
    }
    double sumB = 0;
    var wB = 0;
    double best = 0;
    var bestT = 127;
    for (var t = 0; t < 256; t++) {
      wB += hist[t];
      if (wB == 0) continue;
      final wF = total - wB;
      if (wF == 0) break;
      sumB += t * hist[t];
      final mB = sumB / wB;
      final mF = (sumAll - sumB) / wF;
      final between = wB * wF * (mB - mF) * (mB - mF);
      if (between > best) {
        best = between;
        bestT = t;
      }
    }
    return bestT / 255.0;
  }

  /// Hintergrund-Normalisierung + Kontrast-Streckung (Perzentile 2/98).
  static img.Image _normalizeAndStretch(img.Image gray) {
    final radius = math.max(8, gray.width ~/ 30);
    final bg = img.gaussianBlur(gray.clone(), radius: radius);
    final bgData = List<int>.filled(gray.width * gray.height, 0);
    var i = 0;
    for (final p in bg) {
      bgData[i++] = p.r.toInt().clamp(0, 255);
    }
    i = 0;
    for (final p in gray) {
      final b = bgData[i++];
      p.r = b == 0 ? p.r : (p.r * 128.0 / b).clamp(0, 255);
    }

    final hist = List<int>.filled(256, 0);
    for (final p in gray) {
      hist[p.r.toInt().clamp(0, 255)]++;
    }
    final total = hist.fold<int>(0, (a, b) => a + b);
    if (total == 0) return gray;

    int percentile(double q) {
      var acc = 0;
      for (var v = 0; v < 256; v++) {
        acc += hist[v];
        if (acc >= total * q) return v;
      }
      return 255;
    }

    final lo = percentile(0.02);
    final hi = percentile(0.98);
    if (hi <= lo) return gray;
    final lut = List<int>.generate(256, (v) {
      return (((v - lo) / (hi - lo)) * 255).clamp(0, 255).round();
    });
    for (final p in gray) {
      p.r = lut[p.r.toInt().clamp(0, 255)];
    }
    return gray;
  }
}

/// Viereck in Maske-Koordinaten.
class _Quad {
  final int tlX, tlY, trX, trY, blX, blY, brX, brY;

  const _Quad(this.tlX, this.tlY, this.trX, this.trY, this.blX, this.blY,
      this.brX, this.brY);

  double area() {
    // Shoelace über die vier Ecken (in Reihenfolge tl, tr, br, bl).
    final xs = [tlX, trX, brX, blX];
    final ys = [tlY, trY, brY, blY];
    var sum = 0.0;
    for (var i = 0; i < 4; i++) {
      final j = (i + 1) % 4;
      sum += xs[i] * ys[j] - xs[j] * ys[i];
    }
    return sum.abs() / 2;
  }
}
