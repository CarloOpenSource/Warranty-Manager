import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/services/ocr/entity_extractor_regex.dart';

void main() {
  const extractor = EntityExtractorRegex(
    stores: [
      {'name': 'MediaMarkt', 'variants': ['mediamarkt', 'media markt']},
      {'name': 'REWE', 'variants': ['rewe']},
    ],
    manufacturers: ['samsung', 'lg', 'bosch'],
  );

  group('extractDate', () {
    test('TT.MM.JJJJ', () {
      expect(extractor.extractDate('Kaufdatum: 05.12.2026'), '05.12.2026');
    });

    test('kurzes Jahr TT.MM.JJ', () {
      expect(extractor.extractDate('Datum 5.12.26'), '05.12.2026');
    });

    test('ISO JJJJ-MM-TT', () {
      expect(extractor.extractDate('2026-12-05'), '05.12.2026');
    });

    test('Schrägstrich TT/MM/JJJJ', () {
      expect(extractor.extractDate('05/12/2026'), '05.12.2026');
    });

    test('OCR-Fehler: führendes O statt 0 wird toleriert', () {
      // Der Regex startet erst bei der ersten Ziffer, das führende "O"
      // wird dadurch ignoriert.
      expect(extractor.extractDate('O5.12.2026'), '05.12.2026');
    });

    test('OCR-Fehler: O statt 0 mitten im Datum', () {
      expect(extractor.extractDate('05.12.2O26'), '05.12.2026');
    });

    test('OCR-Fehler: l statt 1', () {
      expect(extractor.extractDate('O5.l2.2026'), '05.12.2026');
    });
  });

  group('extractAmount', () {
    test('Mengenzeile mit "2 Stk"', () {
      expect(extractor.extractAmount('2 Stk 49,90'), '49.90');
    });

    test('Mengenzeile mit "2 pcs" und Währung', () {
      expect(extractor.extractAmount('2 pcs 12,50 €'), '12.50');
    });

    test('bevorzugt Betrag mit Währungssymbol', () {
      expect(extractor.extractAmount('Artikel 5,00\nSUMME 19,99 €'), '19.99');
    });

    test('ohne Währung: größter Betrag', () {
      expect(extractor.extractAmount('5,00\n19,99\n3,00'), '19.99');
    });

    test('kein Betrag', () {
      expect(extractor.extractAmount('kein Preis vorhanden'), isNull);
    });
  });

  group('extractMerchant', () {
    test('Whitelist-Treffer', () {
      expect(extractor.extractMerchant('Media Markt Filiale 12'), 'MediaMarkt');
      expect(extractor.extractMerchant('REWE Markt GmbH'), 'REWE');
    });

    test('toleranter Treffer bei OCR-Tippfehler', () {
      // "mediamark" (fehlendes t) wird per Fuzzy-Matching erkannt.
      expect(extractor.extractMerchant('MEDIAMARK Filiale'), 'MediaMarkt');
    });

    test('nur Kopfzeilen (erste 25 Zeilen) werden geprüft', () {
      final within = '${List.filled(2, 'Zeile').join('\n')}\nREWE';
      expect(extractor.extractMerchant(within), 'REWE');
      final beyond = '${List.filled(25, 'Zeile').join('\n')}\nREWE';
      // REWE außerhalb der Kopfzeilen wird nicht mehr als Händler erkannt.
      expect(extractor.extractMerchant(beyond), isNot('REWE'));
    });

    test('unbekannter Händler: nur firmenartige Kopfzeile als Fallback', () {
      // Rechtsform gilt als Firmenname …
      expect(extractor.extractMerchant('KLEINE BAECKEREI AG'),
          'KLEINE BAECKEREI AG');
      // … reine Großschreibung ohne Rechtsform nicht mehr (zu unsicher).
      expect(extractor.extractMerchant('KLEINE BAECKEREI MEIER'), isNull);
      expect(extractor.extractMerchant('Kleine Bäckerei Meier'), isNull);
    });
  });

  group('extractManufacturer', () {
    test('Marke in Originalschreibweise', () {
      expect(extractor.extractManufacturer('Samsung Galaxy S24'), 'Samsung');
      expect(extractor.extractManufacturer('BOSCH Waschmaschine'), 'BOSCH');
    });

    test('OCR-Verwechslung: 4 statt A, S statt 5', () {
      // Fuzzy-Treffer liefert die kanonische Marke aus der Liste.
      expect(extractor.extractManufacturer('S4MSUNG TV'), 'Samsung');
    });

    test('kurze Marke nur in Großschreibung', () {
      expect(extractor.extractManufacturer('TV von LG'), 'LG');
      // "lg" in Kleinbuchstaben ist zu unspezifisch.
      expect(extractor.extractManufacturer('lorem ipsum lg'), isNull);
    });

    test('keine Marke', () {
      expect(extractor.extractManufacturer('Unbekanntes Produkt'), isNull);
    });
  });
}
