import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/OCR/ocr_spellchecker.dart';

void main() {
  // Kleine, kontrollierte Wörterbücher für deterministische Tests.
  const de = {'garantie': 1000, 'total': 800, 'rechnung': 900, 'summe': 500};
  const en = {'warranty': 900, 'receipt': 800, 'total': 700, 'test': 900};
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

    test('Rechnunq -> Rechnung', () {
      expect(checker().correctToken('Rechnunq').corrected, 'Rechnung');
    });

    test('Warranly -> Warranty (en)', () {
      expect(
          checker(langs: ['en']).correctToken('Warranly').corrected, 'Warranty');
    });

    test('Satzzeichen bleiben erhalten', () {
      expect(checker().correctText('(Garant1e,)'), '(Garantie,)');
    });

    test('case bleibt erhalten (klein -> klein)', () {
      expect(checker().correctToken('rechnunq').corrected, 'rechnung');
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
        'de': {'rechnung': 900, 'rechnungen': 400, 'rechnungswesen': 50}
      });
      expect(c.correctToken('Rechnnug').corrected, 'Rechnung');
    });

    test('Großschreibung: eindeutige visuelle Korrektur', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'rechnung': 900}
      });
      expect(c.correctToken('RECHNUNQ').corrected, 'RECHNUNG');
    });

    test('Großschreibung: Belegbegriff wird korrigiert', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'preis': 1000}
      });
      expect(c.correctToken('PRES').corrected, 'PREIS');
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
      expect(checker(langs: ['de']).correctToken('Rechnunq').corrected,
          'Rechnung');
    });

    test('nur en aktiv: Rechnunq bleibt unverändert', () {
      expect(checker(langs: ['en']).correctToken('Rechnunq').corrected,
          'Rechnunq');
    });

    test('fr-Wort nur mit fr-Wörterbuch', () {
      expect(checker(langs: ['fr']).correctToken('Factur3').corrected,
          'Facture');
      expect(checker(langs: ['en']).correctToken('Factur3').corrected,
          'Factur3');
    });
  });

  group('mehrere Erkennungsfehler (adaptiv 2-5)', () {
    test('2 Fehler bei 9 Buchstaben', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'kopfhorer': 1000}
      });
      expect(c.correctToken('k0pfh0rer').corrected, 'kopfhorer');
    });

    test('3 Fehler bei 13 Buchstaben', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'waschmaschine': 1000}
      });
      expect(c.correctToken('w0schm0sch1ne').corrected, 'waschmaschine');
    });

    test('5 Fehler bei 22 Buchstaben', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'geschirrspuelmaschine': 1000}
      });
      expect(c.correctToken('g3sch1rrspu3lmasch1n3').corrected,
          'geschirrspuelmaschine');
    });

    test('kurze Wörter bleiben streng (max. 1 Fehler)', () {
      // Bei 5 Buchstaben ist nur 1 Fehler erlaubt -> 3 Fehler bleiben stehen.
      final c = OcrSpellchecker(dictionaries: {
        'en': {'test': 1000}
      });
      expect(c.correctToken('txxxt').corrected, 'txxxt');
      expect(c.correctToken('tost').corrected, 'test');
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

  group('Sprach-Prior', () {
    test('Primärsprache gewinnt bei gleichwertigen Kandidaten', () {
      final c = OcrSpellchecker(
        dictionaries: {
          'de': {'test': 100},
          'en': {'fest': 80},
        },
        primaryLanguage: 'de',
      );
      expect(c.correctToken('pest').corrected, 'test');
    });

    test('ohne klaren Vorsprung bleibt es unverändert', () {
      final c = OcrSpellchecker(
        dictionaries: {
          'de': {'test': 100},
          'en': {'fest': 80},
        },
        primaryLanguage: 'en',
      );
      expect(c.correctToken('pest').corrected, 'pest');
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
    test('hohe Konfidenz: strengerer Vorsprung, aber klare Fälle bleiben', () {
      final c = OcrSpellchecker(dictionaries: {
        'en': {'test': 100, 'fest': 90}
      });
      // Mehrdeutiger Fall bleibt auch mit hoher Konfidenz unverändert.
      expect(c.correctText('pest', confidenceOf: (_) => 100).trim(), 'pest');
      // Eindeutiger Fall wird trotzdem korrigiert.
      final d = OcrSpellchecker(dictionaries: {
        'en': {'test': 1000}
      });
      expect(d.correctText('tost', confidenceOf: (_) => 100).trim(), 'test');
    });
  });

  group('Segmente für die Markierung', () {
    test('Segmente ergeben den korrigierten Text', () {
      final c = OcrSpellchecker(dictionaries: {
        'de': {'garantie': 1000, 'rechnung': 900}
      });
      const input = 'Garant1e: 12,99\nRechnunq 5,00';
      final segments = c.correctTextSegments(input);
      expect(segments.map((s) => s.text).join(), c.correctText(input));
      final corrected = segments.where((s) => s.corrected).toList();
      expect(corrected.length, 2);
      expect(corrected[0].text, 'Garantie');
      expect(corrected[0].original, 'Garant1e');
      expect(corrected[1].text, 'Rechnung');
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
