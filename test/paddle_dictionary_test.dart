import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Die OCR-Modelle liegen seit dem Auslagern nicht mehr in der APK.
/// Der Test läuft nur, wenn die Modelle lokal unter tool/ocr_models/models
/// vorhanden sind (siehe tool/ocr_models/README).
void main() {
  test('Latin-Zeichenliste enthält die geforderten Zeichen', () async {
    final file = File('tool/ocr_models/models/latin_ppocr_keys_utf8.txt');
    if (!file.existsSync()) {
      // Modelle sind absichtlich nicht im Repo (separater Download).
      return;
    }
    final raw = await file.readAsString();
    final chars = raw.split('\n').toSet();
    const required =
        'ÄÖÜäöüßÀÂÇÉÈÊËÎÏÔŒÙÛÜŸàâçéèêëîïôœùûüÿÁÉÍÓÚÑáéíóúñ';
    final missing =
        required.split('').where((c) => !chars.contains(c)).toList();
    expect(missing, isEmpty, reason: 'Fehlende Zeichen: $missing');

    // Nur Bericht, kein Fehler:
    for (final c in '€¿¡«»'.split('')) {
      if (!chars.contains(c)) {
        // ignore: avoid_print
        print('Hinweis: "$c" ist nicht in der Latin-Zeichenliste');
      }
    }
  });
}
