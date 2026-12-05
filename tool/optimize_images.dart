// ignore_for_file: avoid_print
import 'dart:io';

import 'package:image/image.dart' as img;

/// Verlustfreie PNG-Optimierung + Logo-Verkleinerung.
/// Aufruf: dart run tool/optimize_images.dart
void main() {
  // 1) logo.png auf 512x512 verkleinern (max. Anzeigegröße in der App: 170 px).
  final logo = File('assets/logo.png');
  final logoBytes = logo.readAsBytesSync();
  final logoImg = img.decodeImage(logoBytes);
  if (logoImg != null && (logoImg.width > 512 || logoImg.height > 512)) {
    final resized = img.copyResize(
      logoImg,
      width: 512,
      height: 512,
      interpolation: img.Interpolation.cubic,
    );
    final encoded = img.encodePng(resized, level: 9);
    logo.writeAsBytesSync(encoded);
    print('logo.png: ${logoBytes.length} -> ${encoded.length} Bytes (512x512)');
  }

  // 2) Alle PNGs verlustfrei mit maximaler Kompression neu kodieren.
  var totalBefore = 0;
  var totalAfter = 0;
  final dirs = [
    Directory('android/app/src/main/res'),
    Directory('web'),
    Directory('assets'),
  ];
  for (final dir in dirs) {
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.toLowerCase().endsWith('.png')) {
        continue;
      }
      try {
        final bytes = entity.readAsBytesSync();
        final decoded = img.decodeImage(bytes);
        if (decoded == null) continue;
        final encoded = img.encodePng(decoded, level: 9);
        totalBefore += bytes.length;
        if (encoded.length < bytes.length) {
          entity.writeAsBytesSync(encoded);
          totalAfter += encoded.length;
        } else {
          totalAfter += bytes.length;
        }
      } catch (e) {
        print('Übersprungen: ${entity.path} ($e)');
      }
    }
  }
  print('PNG gesamt: $totalBefore -> $totalAfter Bytes '
      '(${totalBefore == 0 ? 0 : ((1 - totalAfter / totalBefore) * 100).toStringAsFixed(1)} % gespart)');
}
