import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Latin-Zeichenliste enthält die geforderten Zeichen', () async {
    final raw = await rootBundle
        .loadString('assets/paddle/latin_ppocr_keys_utf8.txt');
    final chars = raw.split('\n').toSet();
    const required = 'ÄÖÜäöüßÀÂÇÉÈÊËÎÏÔŒÙÛÜŸàâçéèêëîïôœùûüÿÁÉÍÓÚÑáéíóúñ';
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
