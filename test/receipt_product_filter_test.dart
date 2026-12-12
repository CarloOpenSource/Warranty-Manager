import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/OCR/entity_extractor_regex.dart';
import 'package:garantiemanager/Services/OCR/ocr_service.dart';

void main() {
  late EntityExtractorRegex extractor;

  setUpAll(() {
    final stores =
        (jsonDecode(File('assets/ocr/stores.json').readAsStringSync()) as List)
            .cast<Map<String, dynamic>>();
    final mfg =
        (jsonDecode(File('assets/ocr/manufacturers.json').readAsStringSync())
                as List)
            .cast<String>();
    extractor =
        EntityExtractorRegex(stores: stores, manufacturers: mfg);
  });

  List<String> names(String text) => extractor
      .extractProducts(text)
      .map((p) => p.name.toLowerCase())
      .toList();

  test('einfacher Beleg mit Rundung, MwSt und Zahlung: nur echte Produkte',
      () {
    final n = names('ALDI SUED\n'
        'Filiale 1234\n'
        'Datum: 05.12.2026\n'
        'Kuehlschrank Bosch KGN39 549,00\n'
        'Rundung -0,02\n'
        'SUMME 548,98\n'
        'EC-Karte 548,98\n');
    expect(n.length, 1);
    expect(n.first, contains('kuehlschrank'));
    expect(n.any((x) => x.contains('rundung')), isFalse);
    expect(n.any((x) => x.contains('summe')), isFalse);
    expect(n.any((x) => x.contains('karte')), isFalse);
  });

  test('Rappenrundung (CH) wird nicht als Produkt angeboten', () {
    final n = names('MIGROS\n'
        'Datum: 05.12.2026\n'
        'Yogurt 2,10\n'
        'Rappenrundung 0,03\n'
        'Total CHF 2,13\n');
    expect(n, ['yogurt']);
  });

  test('MwSt-Block, Barzahlung und Rueckgeld werden ignoriert', () {
    final n = names('REWE\n'
        'Datum: 01.12.2026\n'
        'Milch 1,29\n'
        'Brot 2,49\n'
        'MwSt A 19% 0,80\n'
        'MwSt B 7% 0,16\n'
        'Zu zahlen 4,58\n'
        'Bar 5,00\n'
        'Rueckgeld 0,42\n');
    expect(n, containsAll(['milch', 'brot']));
    expect(n.any((x) => x.contains('mwst')), isFalse);
    expect(n.any((x) => x.contains('bar')), isFalse);
    expect(n.any((x) => x.contains('rueckgeld')), isFalse);
  });

  test('TWINT, Cumulus und Karte sind keine Produkte', () {
    final n = names('COOP\n'
        'Datum: 04.12.2026\n'
        'Schokolade 2,50\n'
        'TWINT 2,50\n'
        'Cumulus 5 Punkte\n');
    expect(n, ['schokolade']);
  });

  test('EAN/GTIN werden nie Produktname', () {
    final n = names('Media Markt\n'
        '05.12.2026\n'
        '4006381333931\n'
        'Sony Kopfhoerer WH-1000XM5 279,00\n'
        'EAN 4006381333932\n'
        'Summe 279,00\n');
    expect(n.length, 1);
    expect(n.first, contains('kopfhoerer'));
    expect(RegExp(r'\d{8,13}').hasMatch(n.first), isFalse);
  });

  test('Barcode-Balken, Trennlinien und Konsonantenrauschen werden verworfen',
      () {
    final n = names('||||||||||||\n'
        '============\n'
        'XQZTR BNFG\n'
        'Datum: 05.12.2026\n'
        'Kabel USB-C 12,99\n'
        '----\n'
        'Summe 12,99\n');
    expect(n, ['kabel usb-c']);
  });

  test('leerer Produktbereich: keine Vorschlaege bei reinem Summenbon', () {
    final n = names('ALDI\n05.12.2026\nSUMME 3,00\nEC 3,00\n');
    expect(n, isEmpty);
  });

  test('Footer nach der Summe wird nicht als Produkt erkannt', () {
    final n = names('REWE\n'
        'Datum: 05.12.2026\n'
        'Milch 1,29\n'
        'SUMME 1,29\n'
        'Bonus 5,00\n');
    expect(n, ['milch']);
  });

  test('Saldo in der Kopfzone (vor Datum) wird nicht als Produkt erkannt', () {
    final n = names('MIGROS\n'
        'Kunde: Frau Meier\n'
        'Saldo: 25,00\n'
        'Datum: 05.12.2026\n'
        'Yogurt 2,10\n'
        'Summe 2,10\n');
    expect(n, ['yogurt']);
  });

  test('Preis-Label (PRES) wird nicht als Produkt angeboten', () async {
    final candidates = await OcrService.extractCandidates(
        'PRES 9,50\nKabel 12,99\nSumme 22,49\n');
    final named = candidates
        .where((c) => (c['name'] ?? '').isNotEmpty)
        .map((c) => c['name']!)
        .toList();
    expect(named.length, 1);
    expect(named.first, 'Kabel');
  });

  test('findSummaryLineIndex liefert die Summenzeile', () {
    const text = 'REWE\nDatum: 05.12.2026\nMilch 1,29\nSUMME 1,29\nBonus 5,00';
    expect(EntityExtractorRegex.findSummaryLineIndex(text), 3);
  });

  test('findSummaryLineIndex ohne Summenzeile', () {
    const text = 'REWE\nDatum: 05.12.2026\nMilch 1,29';
    expect(EntityExtractorRegex.findSummaryLineIndex(text), -1);
  });

  test('verrauschter Beleg: Produkt bleibt, Muell fliegt raus', () {
    final n = names('ALDI SUED\n'
        'Datum: 05.12.2026\n'
        'Sam5ung Galaxy S24 899,OO\n'
        'Rundung O,02\n'
        'SUMME 899,02\n'
        'VISA 899,02\n');
    expect(n.length, 1);
    expect(n.first.toLowerCase(), contains('galaxy'));
  });
}
