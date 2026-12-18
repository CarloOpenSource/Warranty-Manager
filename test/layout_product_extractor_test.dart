import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/OCR/layout_product_extractor.dart';

void main() {
  test('paart Name links mit Preis rechts im selben Band', () {
    const lines = [
      LayoutLine('SIGN Wallet Cover',
          left: 40, top: 100, right: 300, bottom: 130),
      LayoutLine('24.90', left: 500, top: 102, right: 560, bottom: 128),
      LayoutLine('Samsung Galaxy S26',
          left: 40, top: 140, right: 320, bottom: 170),
      LayoutLine('899.00', left: 500, top: 141, right: 570, bottom: 169),
    ];
    final result = LayoutProductExtractor.extract(lines);
    expect(result.length, 2);
    expect(result[0]['name'], contains('SIGN'));
    expect(result[0]['preis'], '24.90');
    expect(result[1]['name'], contains('Samsung'));
    expect(result[1]['preis'], '899.00');
  });

  test('einzelne Zeile mit Name und Preis', () {
    const lines = [
      LayoutLine('Kabel USB-C 12.99',
          left: 40, top: 200, right: 400, bottom: 230),
    ];
    final result = LayoutProductExtractor.extract(lines);
    expect(result.length, 1);
    expect(result.first['name'], 'Kabel USB-C');
    expect(result.first['preis'], '12.99');
  });

  test('Preis in anderem Band wird nicht zugeordnet', () {
    const lines = [
      LayoutLine('Kabel', left: 40, top: 100, right: 200, bottom: 130),
      LayoutLine('12.99', left: 500, top: 300, right: 560, bottom: 330),
    ];
    expect(LayoutProductExtractor.extract(lines), isEmpty);
  });

  test('reine Zahlenzeile ohne Namen ergibt kein Produkt', () {
    const lines = [
      LayoutLine('12.99', left: 500, top: 100, right: 560, bottom: 130),
    ];
    expect(LayoutProductExtractor.extract(lines), isEmpty);
  });
}
