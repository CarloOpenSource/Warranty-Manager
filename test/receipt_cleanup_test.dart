import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/OCR/receipt_cleanup.dart';
import 'package:image/image.dart' as img;

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('ocr_cleanup_test');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('erkennt den Beleg-Bereich auf dunklem Hintergrund', () async {
    // 600x800 dunkler Hintergrund mit hellem Beleg (300x600) und Zeilen.
    final image = img.Image(width: 600, height: 800);
    img.fill(image, color: img.ColorRgb8(30, 30, 30));
    img.fillRect(image,
        x1: 150, y1: 100, x2: 450, y2: 700, color: img.ColorRgb8(245, 245, 245));
    for (var y = 140; y < 680; y += 40) {
      img.fillRect(image,
          x1: 180, y1: y, x2: 420, y2: y + 8, color: img.ColorRgb8(10, 10, 10));
    }
    final src = '${tempDir.path}/photo.png';
    File(src).writeAsBytesSync(img.encodePng(image));

    final out = await ReceiptCleanup.prepare(src, tempDir.path);
    expect(out, isNotNull);
    final cleaned = img.decodeImage(File(out!).readAsBytesSync())!;
    // Auf den hellen Bereich zugeschnitten statt das ganze Foto zu behalten.
    expect(cleaned.width, greaterThan(250));
    expect(cleaned.width, lessThan(400));
    expect(cleaned.height, greaterThan(550));
    expect(cleaned.height, lessThan(750));
  });

  test('gleichmäßig helles Bild wird nicht zugeschnitten', () async {
    final image = img.Image(width: 400, height: 400);
    img.fill(image, color: img.ColorRgb8(240, 240, 240));
    final src = '${tempDir.path}/uniform.png';
    File(src).writeAsBytesSync(img.encodePng(image));

    final out = await ReceiptCleanup.prepare(src, tempDir.path);
    expect(out, isNull);
  });

  test('ungültige Datei liefert null statt Absturz', () async {
    final src = '${tempDir.path}/kaputt.png';
    File(src).writeAsBytesSync([1, 2, 3, 4]);
    final out = await ReceiptCleanup.prepare(src, tempDir.path);
    expect(out, isNull);
  });
}
