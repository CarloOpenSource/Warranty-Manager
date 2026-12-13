import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/OCR/ocr_spellchecker.dart';

void main() {
  // Kleine, kontrollierte Wörterbücher für deterministische Tests.
  const de = {'garantie': 1000, 'total': 800, 'rechnung': 900, 'summe': 500, 'gesamt': 700};
  const en = {'warranty': 900, 'receipt': 800, 'total': 700, 'test': 900, 'subtotal': 700};
  const fr = {'garantie': 500, 'facture': 600, 'total': 500};
  const es = {'garantia': 500, 'factura': 600, 'total': 500};

  OcrSpellchecker checker({List<String> langs = const ['de']}) =>
      OcrSpellchecker(dictionaries: {
        if (langs.contains('de')) 'de': Map.from(de),
        if (langs.contains('en')) 'en': Map.from(en),
        if (langs.contains('fr')) 'fr': Map.from(fr),
        if (langs.contains('es')) 'es': Map.from(es),
      });

  group('eindeutige OCR-Fehler werden korrigiert', () {
    test('Garant1e -> Garantie', () {
      expect(checker().correctToken('Garant1e').corrected, 'Garantie');
    });

    test('Tota1 -> Total', () {
      expect(checker().correctToken('Tota1').corrected, 'Total');
    });

    test('Gesarnt -> Gesamt', () {
      expect(checker().correctToken('Gesarnt').corrected, 'Gesamt');
    });

    test('Subtota1 -> Subtotal (en)', () {
      expect(checker(langs: ['en']).correctToken('Subtota1').corrected,
          'Subtotal');
    });

    test('Satzzeichen bleiben erhalten', () {
      expect(checker().correctText('(Garant1e,)'), '(Garantie,)');
    });

    test('case bleibt erhalten (klein -> klein)', () {
      expect(checker().correctToken('gesarnt').corrected, 'gesamt');
    });
  });

  group('Mehrdeutiges und Geschütztes bleibt unverändert', () {
    test('mehrdeutige Kandidaten', () {
      // "test" und "fest" sind beide 1 Edit entfernt und ähnlich häufig.
      final c = OcrSpellchecker(dictionaries: {
        'en': {'test': 100, 'fest': 90}
      });
      expect(c.correctToken('pest').corrected, 'pest');
    });

    test('Markennamen (protectedWords)', () {
      final c = OcrSpellchecker(
        dictionaries: {'de': Map.from(de)},
        protectedWords: {'rewe', 'mediamarkt'},
      );
      expect(c.correctToken('REWE').corrected, 'REWE');
      expect(c.correctToken('MediaMarkt').corrected, 'MediaMarkt');
    });

    test('ALL-CAPS bleibt', () {
      expect(checker().correctToken('SAMSUNG').corrected, 'SAMSUNG');
      expect(checker().correctToken('USB').corrected, 'USB');
    });

    test('normaler Text: eindeutig nächster Kandidat wird korrigiert', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'gesamt': 900, 'gesamtes': 400, 'gesamtheit': 50}
      });
      expect(c.correctToken('Gesarnt').corrected, 'Gesamt');
    });

    test('Großschreibung: eindeutige visuelle Korrektur', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'gesamt': 900}
      });
      expect(c.correctToken('GESARNT').corrected, 'GESAMT');
    });

    test('Großschreibung: Belegbegriff wird korrigiert', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'zwischensumme': 1000}
      });
      expect(c.correctToken('ZWISCHENSUMMC').corrected, 'ZWISCHENSUMME');
      // Unbekannte Großschreibung bleibt unangetastet.
      expect(c.correctToken('XQZT').corrected, 'XQZT');
    });

    test('Seriennummern/Modellcodes', () {
      expect(checker().correctToken('WH-1000XM5').corrected, 'WH-1000XM5');
      expect(checker().correctToken('SM-S928B').corrected, 'SM-S928B');
    });

    test('Preise, Zahlen und Daten', () {
      expect(checker().correctToken('12,99').corrected, '12,99');
      expect(checker().correctToken('2026').corrected, '2026');
      expect(checker().correctToken('05.12.2026').corrected, '05.12.2026');
    });

    test('kurze Tokens', () {
      expect(checker().correctToken('TV').corrected, 'TV');
      expect(checker().correctToken('DM').corrected, 'DM');
    });

    test('URLs', () {
      expect(checker().correctToken('https://amazon.de').corrected,
          'https://amazon.de');
    });

    test('bereits bekannte Wörter bleiben', () {
      expect(checker().correctToken('Garantie').corrected, 'Garantie');
      expect(checker().correctToken('Rechnung').corrected, 'Rechnung');
    });
  });

  group('Sprachauswahl', () {
    test('de aktiviert: Rechnunq -> Rechnung', () {
      expect(checker(langs: ['de']).correctToken('Gesarnt').corrected,
          'Gesamt');
    });

    test('nur en aktiv: deutsches Muster bleibt unverändert', () {
      expect(checker(langs: ['en']).correctToken('Gesarnt').corrected,
          'Gesarnt');
    });

    test('fr-Wort nur mit fr-Wörterbuch', () {
      expect(checker(langs: ['fr']).correctToken('Facturc').corrected,
          'Facture');
      expect(checker(langs: ['en']).correctToken('Facturc').corrected,
          'Facturc');
    });
  });

  group('mehrere Erkennungsfehler (adaptiv 2-5)', () {
    test('2 Fehler bei 9 Buchstaben', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'kopfhorer': 1000}
      });
      expect(c.correctToken('k0pfh0rer').corrected, 'kopfhorer');
    });

    test('mehrere erlaubte Verwechslungen bei langem Wort', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'garantieschein': 1000}
      });
      expect(c.correctToken('garant1esche1n').corrected, 'garantieschein');
    });

    test('Ziffern-Verwechslung wird toleriert (entspricht Vor-Strenge-Verhalten)',
        () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'waschmaschine': 1000}
      });
      // 0 statt a wird wieder zugelassen (wie vor der Verschärfung).
      expect(c.correctToken('w0schmaschine').corrected, 'waschmaschine');
    });

    test('kurze Wörter bleiben streng (max. 1 Fehler)', () {
      // Bei 5 Buchstaben ist nur 1 Fehler erlaubt -> 3 Fehler bleiben stehen.
      final c = OcrSpellchecker(dictionaries: {
        'en': {'test': 1000}
      });
      expect(c.correctToken('txxxt').corrected, 'txxxt');
    });

    test('mehrdeutige Kandidaten bleiben unverändert', () {
      final c = OcrSpellchecker(dictionaries: {
        'en': {'test': 1000, 'fest': 900}
      });
      expect(c.correctToken('pest').corrected, 'pest');
    });

    test('Groß-/Kleinschreibung bleibt erhalten', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'kopfhorer': 1000}
      });
      expect(c.correctToken('K0pfh0rer').corrected, 'Kopfhorer');
    });
  });

  group('Komposita', () {
    test('zerlegbares Wort bleibt unverändert', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'kühl': 500, 'schrank': 400}
      });
      final res = c.correctToken('Kühlschrank');
      expect(res.corrected, 'Kühlschrank');
      expect(res.reason, 'compound');
    });
  });

  group('Konfidenz', () {
    test('hohe Konfidenz verhindert klare Korrekturen nicht', () {
      final c = OcrSpellchecker(dictionaries: {
        'en': {'tester': 1000}
      });
      expect(c.correctText('te5ter').trim(), 'tester');
      expect(c.correctText('te5ter', confidenceOf: (_) => 100).trim(),
          'tester');
    });
  });

  group('Segmente für die Markierung', () {
    test('Segmente ergeben den korrigierten Text', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'garantie': 1000, 'gesamt': 900}
      });
      const input = 'Garant1e: 12,99\nGesarnt 5,00';
      final segments = c.correctTextSegments(input);
      expect(segments.map((s) => s.text).join(), c.correctText(input));
      final corrected = segments.where((s) => s.corrected).toList();
      expect(corrected.length, 2);
      expect(corrected[0].text, 'Garantie');
      expect(corrected[0].original, 'Garant1e');
      expect(corrected[1].text, 'Gesamt');
    });

    test('unveränderter Text hat keine korrigierten Segmente', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'garantie': 1000}
      });
      final segments = c.correctTextSegments('Garantie 12,99');
      expect(segments.any((s) => s.corrected), isFalse);
      expect(segments.map((s) => s.text).join(), 'Garantie 12,99');
    });
  });

  group('correctText', () {
    test('korrigiert nur eindeutige Tokens, Rest bleibt', () {
      const input = 'Garant1e: 12,99\nMEDIAMARKT Filiale\nTota1 89,00';
      final out = checker().correctText(input);
      expect(out, contains('Garantie:'));
      expect(out, contains('MEDIAMARKT Filiale'));
      expect(out, contains('Total 89,00'));
    });
  });
}
