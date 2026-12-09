import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/OCR/entity_extractor_regex.dart';

/// Realistische Rauschen-Varianten eines Belegtextes (deterministisch).
String addNoise(String text, Random rnd) {
  var t = text;

  // 1) OCR-Verwechslungen (0/O, 1/l, 5/S, 8/B)
  const confusions = {'0': 'O', '1': 'l', '5': 'S', '8': 'B'};
  final chars = t.split('');
  for (var i = 0; i < chars.length; i++) {
    final repl = confusions[chars[i]];
    if (repl != null && rnd.nextDouble() < 0.15) {
      chars[i] = repl;
    }
  }
  t = chars.join();

  // 2) Leerzeichen verlieren oder verdoppeln
  final lines = t.split('\n').map((line) {
    var l = line;
    final spaces = RegExp(r' ').allMatches(l).toList();
    if (spaces.isNotEmpty && rnd.nextDouble() < 0.4) {
      final idx = spaces[rnd.nextInt(spaces.length)].start;
      l = l.substring(0, idx) + l.substring(idx + 1);
    }
    if (rnd.nextDouble() < 0.4) {
      l = l.replaceFirst(' ', '  ');
    }
    return l;
  }).toList();

  // 3) Zeile abschneiden
  if (lines.length > 3 && rnd.nextDouble() < 0.3) {
    final idx = rnd.nextInt(lines.length);
    final l = lines[idx];
    if (l.length > 8) {
      lines[idx] = l.substring(0, (l.length * 0.8).round());
    }
  }

  // 4) Störzeilen einfügen
  const distractors = [
    'MwSt 19% 3,45',
    'EC-Karte 23,47',
    'Rückgeld 0,00',
    'Vielen Dank für Ihren Einkauf',
    'Kundennummer 12345',
    'UID: CHE-123.456.789',
  ];
  if (rnd.nextDouble() < 0.6) {
    lines.insert(rnd.nextInt(lines.length + 1),
        distractors[rnd.nextInt(distractors.length)]);
  }

  return lines.join('\n');
}

void main() {
  late EntityExtractorRegex extractor;

  setUpAll(() {
    final storesRaw = File('assets/ocr/stores.json').readAsStringSync();
    final manufacturersRaw =
        File('assets/ocr/manufacturers.json').readAsStringSync();
    extractor = EntityExtractorRegex(
      stores: (jsonDecode(storesRaw) as List).cast<Map<String, dynamic>>(),
      manufacturers: (jsonDecode(manufacturersRaw) as List).cast<String>(),
    );
  });

  List<File> fixtureFiles() {
    final files = Directory('test/fixtures/receipts')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.txt'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  Map<String, dynamic> expectedFor(File f) {
    final jsonPath = f.path.replaceAll('.txt', '.expected.json');
    return jsonDecode(File(jsonPath).readAsStringSync()) as Map<String, dynamic>;
  }

  /// OCR-tolerante Normalisierung für den Produktvergleich
  /// (Verwechslungen wie 1/l, 0/O, 5/S, 8/B).
  String ocrNorm(String s) {
    final folded = EntityExtractorRegex.fold(s);
    const map = {'0': 'o', '1': 'l', '5': 's', '8': 'b', '2': 'z', '6': 'g'};
    final sb = StringBuffer();
    for (final ch in folded.split('')) {
      sb.write(map[ch] ?? ch);
    }
    return sb.toString();
  }

  bool productInTop3(ReceiptExtraction r, String product) {
    final wanted = ocrNorm(product);
    return r.products.take(3).any((p) {
      final n = ocrNorm(p.name);
      return n.contains(wanted) || wanted.contains(n);
    });
  }

  test('mindestens 40 Fixtures vorhanden', () {
    expect(fixtureFiles().length, greaterThanOrEqualTo(40));
  });

  test('saubere Fixtures: Mindestquoten je Feld', () {
    var merchantOk = 0, dateOk = 0, totalOk = 0, productOk = 0, n = 0;
    for (final f in fixtureFiles()) {
      final exp = expectedFor(f);
      final r = extractor.extract(f.readAsStringSync());
      n++;
      if (r.merchant.toLowerCase() == (exp['merchant'] as String).toLowerCase()) {
        merchantOk++;
      } else {
        // ignore: avoid_print
        print('MERCHANT ${f.path}: "${r.merchant}" != "${exp['merchant']}"');
      }
      if (r.date == exp['date']) {
        dateOk++;
      } else {
        // ignore: avoid_print
        print('DATE ${f.path}: "${r.date}" != "${exp['date']}"');
      }
      if (r.total == exp['total']) {
        totalOk++;
      } else {
        // ignore: avoid_print
        print('TOTAL ${f.path}: "${r.total}" != "${exp['total']}"');
      }
      if (productInTop3(r, exp['product'] as String)) {
        productOk++;
      } else {
        // ignore: avoid_print
        print('PRODUCT ${f.path}: "${exp['product']}" nicht in Top-3 ${r.products.take(3).map((p) => p.name).toList()}');
      }
    }
    // ignore: avoid_print
    print('Quote $n Fixtures: Händler ${(merchantOk / n * 100).toStringAsFixed(0)}%, '
        'Datum ${(dateOk / n * 100).toStringAsFixed(0)}%, '
        'Summe ${(totalOk / n * 100).toStringAsFixed(0)}%, '
        'Produkt-Top3 ${(productOk / n * 100).toStringAsFixed(0)}%');
    expect(merchantOk / n, greaterThanOrEqualTo(0.85));
    expect(dateOk / n, greaterThanOrEqualTo(0.90));
    expect(totalOk / n, greaterThanOrEqualTo(0.85));
    expect(productOk / n, greaterThanOrEqualTo(0.80));
  });

  test('verrauschte Fixtures: Mindestquoten je Feld (≥ 85 %)', () {
    var merchantOk = 0, dateOk = 0, totalOk = 0, productOk = 0, n = 0;
    for (var variant = 0; variant < 3; variant++) {
      for (final f in fixtureFiles()) {
        final exp = expectedFor(f);
        final noisy =
            addNoise(f.readAsStringSync(), Random(42 + variant));
        final r = extractor.extract(noisy);
        n++;
        if (r.merchant.toLowerCase() ==
            (exp['merchant'] as String).toLowerCase()) {
          merchantOk++;
        } else {
          // ignore: avoid_print
          print('NOISY MERCHANT ${f.path} v$variant: "${r.merchant}" != "${exp['merchant']}"');
        }
        if (r.date == exp['date']) dateOk++;
        if (r.total == exp['total']) totalOk++;
        if (productInTop3(r, exp['product'] as String)) {
          productOk++;
        } else {
          // ignore: avoid_print
          print('NOISY PRODUCT ${f.path} v$variant: "${exp['product']}" nicht in Top-3 ${r.products.take(3).map((p) => p.name).toList()}');
        }
      }
    }
    final merchantRate = merchantOk / n;
    final dateRate = dateOk / n;
    final totalRate = totalOk / n;
    final productRate = productOk / n;
    // ignore: avoid_print
    print('Rauschen ($n Samples): Händler ${(merchantRate * 100).toStringAsFixed(0)}%, '
        'Datum ${(dateRate * 100).toStringAsFixed(0)}%, '
        'Summe ${(totalRate * 100).toStringAsFixed(0)}%, '
        'Produkt-Top3 ${(productRate * 100).toStringAsFixed(0)}%');
    expect(merchantRate, greaterThanOrEqualTo(0.85));
    expect(dateRate, greaterThanOrEqualTo(0.85));
    expect(totalRate, greaterThanOrEqualTo(0.85));
    expect(productRate, greaterThanOrEqualTo(0.80));
  });
}
