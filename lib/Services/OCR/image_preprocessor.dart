import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;

/// Eine vorverarbeitete Bildvariante für Tesseract.
class PreparedVariant {
  final String label;
  final String filePath;
  final int width;
  final int height;

  const PreparedVariant(this.label, this.filePath, this.width, this.height);
}

/// Erzeugt Tesseract-freundliche Bildvarianten – vollständig offline.
///
/// Pipeline:
///  1. EXIF-Orientierung anwenden (Leptonica/Tesseract wertet EXIF nicht aus)
///  2. Skalierung auf ca. 2000–3000 px lange Seite, min. 1200 px Breite,
///     maximal 2× hochskalieren
///  3. Graustufen → Hintergrund-Normalisierung (Division durch geglätteten
///     Hintergrund) → Kontrast-Streckung (Perzentile 2/98)
///  4. Varianten: (A) normalisierte Graustufen, (B) adaptive Binarisierung
///     (Bradley), (C) Original-Polarität bei dunklem Bild, (D) 2× bei
///     kleiner Schrift
///  5. weißer Rand 24 px, Speicherung ausschließlich als PNG
///
/// Die rechenintensive Pixelarbeit läuft in [Isolate.run].
class ImagePreprocessor {
  ImagePreprocessor._();

  static const int _minWidth = 1200;
  static const int _minLongSide = 2000;
  static const int _maxLongSide = 3000;
  static const int _margin = 24;

  /// Erzeugt die Varianten und schreibt sie als PNG nach [outDir].
  static Future<List<PreparedVariant>> prepare(
      String sourcePath, String outDir) async {
    final raw = await Isolate.run(() => _prepareSync(sourcePath, outDir));
    return raw
        .map((m) => PreparedVariant(
              m['label'] as String,
              m['path'] as String,
              m['w'] as int,
              m['h'] as int,
            ))
        .toList();
  }

  /// Dreht ein bereits vorbereitetes Bild um die angegebenen Winkel
  /// (für die Orientierungs-Erkennung) und liefert die neuen Pfade.
  static Future<List<PreparedVariant>> rotate(
      String preparedPath, String outDir, List<int> angles) async {
    final raw = await Isolate.run(() => _rotateSync(preparedPath, outDir, angles));
    return raw
        .map((m) => PreparedVariant(
              m['label'] as String,
              m['path'] as String,
              m['w'] as int,
              m['h'] as int,
            ))
        .toList();
  }

  // ── Isolate-Teil (synchron, pur Dart) ─────────────────────────────────

  static List<Map<String, dynamic>> _prepareSync(
      String sourcePath, String outDir) {
    try {
      final bytes = File(sourcePath).readAsBytesSync();
      var decoded = img.decodeImage(bytes);
      if (decoded == null) return const [];

      // H1: EXIF-Orientierung anwenden.
      decoded = img.bakeOrientation(decoded);

      var work = _scaleForOcr(decoded);
      work = img.grayscale(work);

      final mean = _meanLuminance(work) * 255.0;
      final isDark = mean < 110;

      work = _normalizeBackground(work);
      work = _stretchContrast(work);

      final primary = isDark ? img.invert(work) : work;

      final results = <Map<String, dynamic>>[];
      final ts = DateTime.now().millisecondsSinceEpoch;

      void save(String label, img.Image im) {
        final bordered = img.copyExpandCanvas(
          im,
          padding: _margin,
          backgroundColor: img.ColorRgb8(255, 255, 255),
        );
        final p = path.join(outDir, 'ocr_${label}_$ts.png');
        File(p).writeAsBytesSync(img.encodePng(bordered));
        results.add({
          'label': label,
          'path': p,
          'w': bordered.width,
          'h': bordered.height,
        });
      }

      // A: normalisierte Graustufen (Tesseract binarisiert selbst).
      save('gray', primary);
      // B: adaptive Binarisierung.
      save('adaptive', _adaptiveThreshold(primary));
      // C: Original-Polarität, falls das Bild dunkel war.
      if (isDark) save('original_polarity', work);
      // D: 2× bei kleiner Schrift.
      if (work.width < 1400) {
        save(
          '2x',
          img.copyResize(
            primary,
            width: primary.width * 2,
            height: primary.height * 2,
            interpolation: img.Interpolation.cubic,
          ),
        );
      }
      return results;
    } catch (_) {
      return const [];
    }
  }

  static List<Map<String, dynamic>> _rotateSync(
      String preparedPath, String outDir, List<int> angles) {
    try {
      final decoded = img.decodeImage(File(preparedPath).readAsBytesSync());
      if (decoded == null) return const [];
      final results = <Map<String, dynamic>>[];
      final ts = DateTime.now().millisecondsSinceEpoch;
      for (final angle in angles) {
        final rotated = img.copyRotate(decoded, angle: angle);
        final p = path.join(outDir, 'ocr_rot${angle}_$ts.png');
        File(p).writeAsBytesSync(img.encodePng(rotated));
        results.add({
          'label': 'rot$angle',
          'path': p,
          'w': rotated.width,
          'h': rotated.height,
        });
      }
      return results;
    } catch (_) {
      return const [];
    }
  }

  // ── Bildoperationen ───────────────────────────────────────────────────

  static img.Image _scaleForOcr(img.Image src) {
    final long = math.max(src.width, src.height);
    var scale = 1.0;
    if (long < _minLongSide) scale = _minLongSide / long;
    if (long > _maxLongSide) scale = _maxLongSide / long;
    if (scale > 2.0) scale = 2.0; // maximal 2× hochskalieren
    var w = (src.width * scale).round();
    var h = (src.height * scale).round();
    if (w < _minWidth) {
      final s = math.min(_minWidth / src.width, 2.0);
      w = (src.width * s).round();
      h = (src.height * s).round();
    }
    if (w == src.width && h == src.height) return src;
    return img.copyResize(
      src,
      width: w,
      height: h,
      interpolation: scale > 1 ? img.Interpolation.cubic : img.Interpolation.average,
    );
  }

  static double _meanLuminance(img.Image im) {
    var sum = 0.0;
    var count = 0;
    for (final p in im) {
      sum += p.luminanceNormalized;
      count++;
    }
    return count == 0 ? 0 : sum / count;
  }

  /// Division durch den stark geglätteten Hintergrund (behebt Schatten und
  /// ungleichmäßiges Licht auf Thermopapier).
  static img.Image _normalizeBackground(img.Image gray) {
    final radius = math.max(10, gray.width ~/ 30);
    final bg = img.gaussianBlur(gray.clone(), radius: radius);
    final bgData = Uint8List(gray.width * gray.height);
    var i = 0;
    for (final p in bg) {
      bgData[i++] = p.r.toInt().clamp(0, 255);
    }
    i = 0;
    for (final p in gray) {
      final b = bgData[i++];
      final v = b == 0 ? p.r : (p.r * 128.0 / b);
      p.r = v.clamp(0, 255);
    }
    return gray;
  }

  /// Kontrast-Streckung auf die Perzentile 2 % / 98 %.
  static img.Image _stretchContrast(img.Image gray) {
    final hist = List<int>.filled(256, 0);
    for (final p in gray) {
      hist[p.r.toInt().clamp(0, 255)]++;
    }
    final total = hist.fold<int>(0, (a, b) => a + b);
    if (total == 0) return gray;
    int percentile(double q) {
      var acc = 0;
      for (var i = 0; i < 256; i++) {
        acc += hist[i];
        if (acc >= total * q) return i;
      }
      return 255;
    }

    final lo = percentile(0.02);
    final hi = percentile(0.98);
    if (hi <= lo) return gray;
    final lut = List<int>.generate(256, (i) {
      final v = ((i - lo) / (hi - lo)) * 255.0;
      return v.clamp(0, 255).round();
    });
    for (final p in gray) {
      p.r = lut[p.r.toInt().clamp(0, 255)];
    }
    return gray;
  }

  /// Bradley-Adaptive-Schwellwert (integralbildfrei, Sliding-Window).
  static img.Image _adaptiveThreshold(img.Image gray, {double t = 0.15}) {
    final w = gray.width;
    final h = gray.height;
    final lum = Uint8List(w * h);
    var i = 0;
    for (final p in gray) {
      lum[i++] = p.r.toInt().clamp(0, 255);
    }

    final out = Uint8List(w * h);
    final s = (w ~/ 8).clamp(15, 2000);
    final half = s ~/ 2;
    final colSum = Int32List(w);

    for (var y = 0; y < h; y++) {
      final addY = y + half;
      final subY = y - half - 1;
      for (var x = 0; x < w; x++) {
        if (addY < h) colSum[x] += lum[addY * w + x];
        if (subY >= 0) colSum[x] -= lum[subY * w + x];
      }
      var winSum = 0;
      for (var x = -half; x < w; x++) {
        final addX = x + half;
        final subX = x - half - 1;
        if (addX >= 0 && addX < w) winSum += colSum[addX];
        if (subX >= 0 && subX < w) winSum -= colSum[subX];
        if (x < 0) continue;
        final cx0 = math.max(x - half, 0);
        final cx1 = math.min(x + half, w - 1);
        final cy0 = math.max(y - half, 0);
        final cy1 = math.min(y + half, h - 1);
        final count = (cx1 - cx0 + 1) * (cy1 - cy0 + 1);
        final mean = winSum / count;
        final v = lum[y * w + x];
        out[y * w + x] = v < mean * (1 - t) ? 0 : 255;
      }
    }

    final result = img.Image(width: w, height: h, numChannels: 1);
    var k = 0;
    for (final p in result) {
      p.r = out[k++];
    }
    return result;
  }
}
