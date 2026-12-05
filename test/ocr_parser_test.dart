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

    test('erkennt Händler aus der Whitelist (nur Kopfzeilen)', () {
      expect(extractor.extractMerchant('Media Markt Filiale 12\nweiterer Text'),
          'MediaMarkt');
      expect(extractor.extractMerchant('REWE Markt GmbH'), 'REWE');
      // Summenzeile darf keinen falschen Händler liefern
      expect(extractor.extractMerchant('Kassenbon\nnoch was\nTotal 12,99'),
          isNull);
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
  });
}
