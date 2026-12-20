import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/OCR/ocr_model_manager.dart';

/// Prüft das ausgelieferte OCR-Manifest (tool/ocr_models/ocr_models.json).
void main() {
  test('Manifest ist gültig und enthält die beiden Pakete', () {
    final file = File('tool/ocr_models/ocr_models.json');
    expect(file.existsSync(), isTrue,
        reason: 'Manifest fehlt: ${file.path}');

    final manifest = OcrModelManifest.parse(file.readAsStringSync());
    expect(manifest.schema, 1);

    final base = manifest.packageById(OcrModelManager.basePackageId);
    expect(base, isNotNull);
    expect(base!.requires, isNull);
    expect(base.files.map((f) => f.name), containsAll([
      'det.onnx',
      'latin_rec.onnx',
      'latin_ppocr_keys_utf8.txt',
    ]));
    // Ca. 12,9 MB
    expect(base.totalSize, inInclusiveRange(11 * 1024 * 1024, 14 * 1024 * 1024));
    expect(base.sizeLabel, endsWith('MB'));

    final multi = manifest.packageById(OcrModelManager.multilingualPackageId);
    expect(multi, isNotNull);
    expect(multi!.requires, OcrModelManager.basePackageId);
    expect(multi.files.map((f) => f.name),
        containsAll(['rec.onnx', 'ppocr_keys_v5_utf8.txt']));
    // Ca. 16,6 MB
    expect(multi.totalSize,
        inInclusiveRange(15 * 1024 * 1024, 17 * 1024 * 1024));
  });

  test('jede Datei hat Größe, Prüfsumme und Download-URL', () {
    final manifest = OcrModelManifest.parse(
        File('tool/ocr_models/ocr_models.json').readAsStringSync());
    for (final p in manifest.packages) {
      for (final f in p.files) {
        expect(f.size, greaterThan(0), reason: f.name);
        expect(f.sha256, matches(RegExp(r'^[0-9a-f]{64}$')), reason: f.name);
        expect(f.url, startsWith('https://'), reason: f.name);
      }
    }
  });
}
