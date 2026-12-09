import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;

/// Erkennt auf einem Foto den Beleg-Bereich (helle Fläche) und liefert ein
/// zugeschnittenes, kontrast-normalisiertes PNG für die OCR.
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
      // EXIF-Orientierung anwenden (Leptonica/Tesseract wertet sie nicht aus).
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

      // Kleine Maske (Breite ~400) für die Projektion.
      const maskWidth = 400;
      final small = img.copyResize(
        img.grayscale(work.clone()),
        width: maskWidth,
        height: math.max(1, (work.height * maskWidth / work.width).round()),
      );
      final threshold = _otsu(small);
      final sw = small.width;
      final sh = small.height;
      final maxVal = small.maxChannelValue;

      final rowHits = List<int>.filled(sh, 0);
      final colHits = List<int>.filled(sw, 0);
      for (var y = 0; y < sh; y++) {
        for (var x = 0; x < sw; x++) {
          final v = small.getPixel(x, y).r / maxVal;
          if (v > threshold) {
            rowHits[y]++;
            colHits[x]++;
          }
        }
      }

      final rowProfile =
          List<double>.generate(sh, (y) => rowHits[y] / sw);
      final colProfile =
          List<double>.generate(sw, (x) => colHits[x] / sh);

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

      var cropped =
          img.copyCrop(work, x: x0, y: y0, width: cropW, height: cropH);
      cropped = _normalizeAndStretch(img.grayscale(cropped));

      final outPath = path.join(
          outDir, 'ocr_clean_${DateTime.now().millisecondsSinceEpoch}.png');
      File(outPath).writeAsBytesSync(img.encodePng(cropped));
      return outPath;
    } catch (_) {
      return null;
    }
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
