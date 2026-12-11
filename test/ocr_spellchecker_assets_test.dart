import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/OCR/ocr_spellchecker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('echte Wörterbücher laden und korrigieren', () async {
    final dicts =
        await OcrSpellchecker.loadDictionaries(['de', 'en', 'fr', 'es']);
    // Assets müssen wirklich geladen werden (nicht nur Domänenbegriffe).
    expect(dicts['de']!.length, greaterThan(40000));
    expect(dicts['en']!.length, greaterThan(45000));

    final checker = OcrSpellchecker(dictionaries: dicts);
    expect(checker.correctToken('waschmasch1ne').corrected, 'waschmaschine');
    expect(checker.correctToken('Garant1e').corrected, 'Garantie');
    expect(checker.correctToken('Rechnunq').corrected, 'Rechnung');
    // Marken bleiben unangetastet.
    expect(checker.correctToken('SAMSUNG').corrected, 'SAMSUNG');

    // Laufzeit-Check (nur Info, kein harter Assert).
    final sw = Stopwatch()..start();
    checker.correctText('Garant1e Rechnunq K0pfhorer W0schmasch1ne '
        'Summe 1O99,OO Datum 05.12.2026 Filiale 1234');
    sw.stop();
    // ignore: avoid_print
    print('Spellcheck-Laufzeit: ${sw.elapsedMilliseconds} ms');
  });
}
