import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/OCR/entity_extractor_regex.dart';
import 'package:garantiemanager/Services/OCR/ocr_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('EntityExtractorRegex', () {
    const extractor = EntityExtractorRegex(
      stores: [
        {'name': 'MediaMarkt', 'variants': ['mediamarkt', 'media markt']},
        {'name': 'REWE', 'variants': ['rewe']},
      ],
      manufacturers: ['samsung', 'sony', 'lg'],
    );

    test('erkennt Datum (explizit, ISO und Fallback)', () {
      expect(extractor.extractDate('Kaufdatum: 12.03.2025'), '12.03.2025');
      expect(extractor.extractDate('2025-03-12'), '12.03.2025');
      expect(extractor.extractDate('irgendwas 05.06.24'), '05.06.2024');
    });

    test('erkennt Beträge mit und ohne Währung', () {
      expect(extractor.extractAmount('SUMME 49,90 EUR'), '49.90');
      expect(extractor.extractAmount('Total: 129.99'), '129.99');
    });

    test('OCR-Fehler in Schlüsselwörtern: PRES -> Preis erkannt', () {
      expect(extractor.extractAmount('PRES 9,50'), '9.50');
      expect(extractor.extractAmount('TOTAI 12,00'), '12.00');
      expect(extractor.extractDate('DATUN: 05.12.2026'), '05.12.2026');
    });

    test('Kaufdatum wird nicht als Betrag gewertet', () {
      expect(extractor.extractAmount('Datum: 05.12.2026\nKaese 4,50'), '4.50');
      expect(extractor.extractAmount('05.12.2026'), isNull);
    });

    test('erkennt Händler aus der Whitelist (nur Kopfzeilen)', () {
      expect(extractor.extractMerchant('Media Markt Filiale 12\nweiterer Text'),
          'MediaMarkt');
      expect(extractor.extractMerchant('REWE Markt GmbH'), 'REWE');
      // Summenzeile darf keinen falschen Händler liefern
      expect(extractor.extractMerchant('Kassenbon\nTotal 12,99'), isNull);
    });

    test('erkennt Hersteller in Originalschreibweise', () {
      expect(extractor.extractManufacturer('Samsung Galaxy S24'), 'Samsung');
      expect(extractor.extractManufacturer('TV von LG'), 'LG');
      expect(extractor.extractManufacturer('ohne Marke'), isNull);
    });
  });

  group('OcrService.parseFields', () {
    test('extrahiert Felder aus einem Kassenbon', () async {
      final result = await OcrService.parseFields(
        'MediaMarkt Filiale 12\n'
        'Samsung Galaxy S24 899,00\n'
        'Kaufdatum: 12.03.2025\n'
        'SUMME 899,00 EUR\n',
      );
      expect(result['woGekauft'], 'MediaMarkt');
      expect(result['hersteller'], 'Samsung');
      expect(result['kaufDatum'], '12.03.2025');
      expect(result['preis'], '899.00');
      expect(result['name'], contains('Galaxy'));
    });

    test('ohne erkennbares Produkt bleibt der Name leer', () async {
      final result = await OcrService.parseFields(
        'REWE Markt GmbH\nDatum: 01.12.2026\nSUMME 5,36\n',
      );
      expect(result['name'], '');
      expect(result['woGekauft'], 'REWE');
    });
  });

  group('OcrService.extractCandidates', () {
    test('langer Kassenbon: Produkte ja, Summen/Kartenzeilen nein', () async {
      final candidates = await OcrService.extractCandidates(
        'REWE Markt GmbH\n'
        'Hauptstrasse 1\n'
        'Datum: 01.12.2026\n'
        'Milch 1,29\n'
        'Brot 2,49\n'
        '2x Joghurt 0,79 1,58\n'
        'SUMME 5,36\n'
        'EC-Karte 5,36\n'
        'Rückgeld 0,00\n',
      );
      final names = candidates
          .map((c) => (c['name'] ?? '').toLowerCase())
          .where((n) => n.isNotEmpty)
          .toList();
      expect(names.any((n) => n.contains('milch')), isTrue);
      expect(names.any((n) => n.contains('brot')), isTrue);
      expect(names.any((n) => n.contains('joghurt')), isTrue);
      expect(names.any((n) => n.contains('summe')), isFalse);
      expect(names.any((n) => n.contains('karte')), isFalse);
      expect(names.any((n) => n.contains('rückgeld')), isFalse);
    });

    test('Name in eigener Zeile + Preiszeile wird kombiniert', () async {
      final candidates = await OcrService.extractCandidates(
        'Kopfzeile\nSamsung Galaxy S24\n899,00\n',
      );
      expect(candidates.first['name'], contains('Galaxy'));
      expect(candidates.first['preis'], '899.00');
    });
  });
}
