import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/services/ocr/ocr_spellchecker.dart';

/// Repräsentative Produktnamen aus Elektronik, Möbeln und Haushalt
/// (DE/EN/FR/ES gemischt) – unabhängig von der internen Liste gewählt.
const List<String> _products = [
  // Elektronik
  'fernseher', 'kopfhörer', 'lautsprecher', 'soundbar', 'verstärker',
  'laptop', 'notebook', 'computer', 'monitor', 'bildschirm', 'tastatur',
  'maus', 'drucker', 'scanner', 'kamera', 'smartphone', 'handy', 'tablet',
  'smartwatch', 'konsole', 'controller', 'router', 'modem', 'festplatte',
  'prozessor', 'grafikkarte', 'netzteil', 'gehäuse', 'lüfter', 'beamer',
  'akku', 'ladegerät', 'powerbank', 'kabel', 'adapter', 'mikrofon',
  'webcam', 'stativ', 'speicherkarte', 'fernbedienung', 'headphones',
  'charger', 'speaker', 'keyboard', 'printer', 'camara', 'telefono',
  'ecouteurs', 'enceinte', 'televiseur', 'clavier', 'souris', 'imprimante',
  'chargeur', 'cable', 'casque', 'altavoz', 'teclado', 'raton', 'impresora',
  // Möbel
  'sofa', 'sessel', 'stuhl', 'tisch', 'schreibtisch', 'regal', 'schrank',
  'bett', 'matratze', 'lattenrost', 'kommode', 'sideboard', 'lampe',
  'teppich', 'vorhang', 'spiegel', 'kissen', 'bettdecke', 'garderobe',
  'esstisch', 'hocker', 'nachttisch', 'kleiderschrank', 'vitrine',
  'couch', 'silla', 'mesa', 'armario', 'cama', 'colchon', 'lampara',
  'alfombra', 'cortina', 'espejo', 'almohada', 'chaise', 'armoire',
  'etagere', 'commode', 'rideau', 'oreiller', 'fauteuil',
  // Haushalt
  'staubsauger', 'waschmaschine', 'trockner', 'kühlschrank',
  'gefrierschrank', 'herd', 'backofen', 'mikrowelle', 'geschirrspüler',
  'kaffeemaschine', 'wasserkocher', 'toaster', 'mixer', 'pürierstab',
  'fritteuse', 'bügeleisen', 'luftreiniger', 'heizung', 'klimaanlage',
  'entfeuchter', 'staubsaugerbeutel', 'filter', 'wischmopp', 'eimer',
  'geschirr', 'pfanne', 'messer', 'gabel', 'löffel', 'teller', 'tasse',
  'vacuum', 'washing', 'fridge', 'freezer', 'oven', 'microwave',
  'dishwasher', 'coffee', 'kettle', 'iron', 'heater', 'filter',
  'aspirateur', 'lave-linge', 'refrigerateur', 'four', 'micro-ondes',
  'lave-vaisselle', 'cafetiere', 'bouilloire', 'fer', 'chauffage',
  'climatiseur', 'aspiradora', 'lavadora', 'refrigerador', 'horno',
  'microondas', 'lavavajillas', 'cafetera', 'hervidor', 'plancha',
  'calefaccion', 'aire acondicionado',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Produktabdeckung ≥ 95 % (Elektronik/Möbel/Haushalt)', () async {
    final dicts =
        await OcrSpellchecker.loadDictionaries(['de', 'en', 'fr', 'es']);
    final checker = OcrSpellchecker(dictionaries: dicts, primaryLanguage: 'de');

    var covered = 0;
    final notCovered = <String>[];
    for (final p in _products) {
      final res = checker.correctToken(p);
      final ok = res.reason == 'unchanged' ||
          res.reason == 'compound' ||
          res.corrected.toLowerCase() == p.toLowerCase();
      if (ok) {
        covered++;
      } else {
        notCovered.add('$p -> ${res.corrected} (${res.reason})');
      }
    }
    // ignore: avoid_print
    print('Produktabdeckung: $covered/${_products.length} '
        '(${(covered / _products.length * 100).toStringAsFixed(1)}%)');
    if (notCovered.isNotEmpty) {
      // ignore: avoid_print
      print('Nicht abgedeckt: $notCovered');
    }
    expect(covered / _products.length, greaterThanOrEqualTo(0.95));
  });

  test('1-Zeichen-Fehler in Produkten werden korrigiert', () async {
    final dicts =
        await OcrSpellchecker.loadDictionaries(['de', 'en', 'fr', 'es']);
    final checker = OcrSpellchecker(dictionaries: dicts, primaryLanguage: 'de');

    // OCR-typische Einzelzeichen-Fehler erzeugen (nur erlaubte
    // Verwechslungen: l/I/1, O/0, S/5, B/8, rn/m, ii/u, e/c, u/v).
    String corrupt(String word) {
      final idx = word.length ~/ 2;
      final ch = word[idx];
      const map = {
        'i': '1', 'l': '1', 'o': '0', 's': '5', 'b': '8',
        'm': 'rn', 'u': 'ii', 'e': 'c', 'v': 'u', 'c': 'e',
      };
      final repl = map[ch];
      if (repl != null) return word.replaceRange(idx, idx + 1, repl);
      return word; // nicht verfälschbar ohne nicht-erlaubte Verwechslung
    }

    var fixed = 0;
    var total = 0;
    final failures = <String>[];
    for (final p in _products) {
      final bad = corrupt(p);
      if (bad == p) continue;
      total++;
      final res = checker.correctToken(bad);
      if (res.corrected.toLowerCase() == p.toLowerCase()) {
        fixed++;
      } else {
        failures.add('$bad -> ${res.corrected} (${res.reason}, erwartet $p)');
      }
    }
    // ignore: avoid_print
    print('1-Fehler-Korrektur: $fixed/$total '
        '(${(fixed / total * 100).toStringAsFixed(1)}%)');
    if (failures.isNotEmpty) {
      // ignore: avoid_print
      print('Fehlgeschlagen: ${failures.take(20).toList()}');
    }
    expect(fixed / total, greaterThanOrEqualTo(0.85));
  });
}
