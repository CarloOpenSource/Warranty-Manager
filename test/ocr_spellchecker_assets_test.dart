import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/OCR/ocr_spellchecker.dart';

Future<OcrSpellchecker> _realChecker() async {
  final dicts =
      await OcrSpellchecker.loadDictionaries(['de', 'en', 'fr', 'es']);
  final stores = (jsonDecode(File('assets/ocr/stores.json').readAsStringSync())
          as List)
      .cast<Map<String, dynamic>>();
  final mfg =
      (jsonDecode(File('assets/ocr/manufacturers.json').readAsStringSync())
              as List)
          .cast<String>();
  final protected = <String>{};
  for (final s in stores) {
    protected.add((s['name'] as String).toLowerCase());
    for (final v in (s['variants'] as List).cast<String>()) {
      protected.add(v.toLowerCase());
    }
  }
  for (final m in mfg) {
    protected.add(m.toLowerCase());
  }
  return OcrSpellchecker(
      dictionaries: dicts, protectedWords: protected, primaryLanguage: 'de');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('echte Wörterbücher laden und korrigieren', () async {
    final checker = await _realChecker();
    final dicts = checker.dictionaries;
    // Assets müssen wirklich geladen werden (nicht nur Domänenbegriffe).
    expect(dicts['de']!.length, greaterThan(40000));
    expect(dicts['en']!.length, greaterThan(45000));

    expect(checker.correctToken('waschmasch1ne').corrected, 'waschmaschine');
    expect(checker.correctToken('Garant1e').corrected, 'Garantie');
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

  test('Schutz: Marken, Modelle, Preise und Codes bleiben unverändert',
      () async {
    final checker = await _realChecker();
    const mustStay = [
      'WH-1000XM5', 'Bosch', 'Samsung', 'MediaMarkt', 'Galaxy', 'iPhone',
      'USB-C', 'www.digitec.ch', '4006381333931', '12,99', 'Nespresso',
      'Vorwerk', 'Liebherr', 'Bauknecht',
    ];
    for (final token in mustStay) {
      expect(checker.correctToken(token).corrected, token, reason: token);
    }
  });

  test('Schutz: 50 Marken/Händler mit Tippfehler werden nicht verfälscht',
      () async {
    final checker = await _realChecker();
    final brands = checker.protectedWords.toList()..sort();
    var checked = 0;
    for (final brand in brands) {
      if (checked >= 50) break;
      if (brand.length < 5 || !RegExp(r'^[a-z]+$').hasMatch(brand)) continue;
      checked++;
      // 1 Zeichen verfälschen (Tippfehler-Variante).
      final idx = brand.length ~/ 2;
      final typo = brand.replaceRange(
          idx, idx + 1, brand[idx] == 'x' ? 'y' : 'x');
      final corrected = checker.correctToken(typo).corrected.toLowerCase();
      expect(corrected, isNot(anyOf(equals('test'), equals('total'))),
          reason: '$typo wurde zu $corrected');
      // Darf nicht auf ein anderes häufiges Wort „korrigiert" werden.
      expect(checker.dictionaries.values.any((d) => d[corrected] != null &&
              d[corrected]! > 100000), isFalse,
          reason: '$typo wurde zu $corrected');
    }
    expect(checked, 50);
  });

  test('Korrekturen je Sprache', () async {
    final checker = await _realChecker();
    expect(checker.correctToken('Gesarnt').corrected, 'Gesamt');
    expect(checker.correctToken('Subtota1').corrected, 'Subtotal');
    expect(checker.correctToken('Tota1').corrected, 'Total');
    expect(checker.correctToken('lmporte').corrected.toLowerCase(), 'importe');
  });
}

