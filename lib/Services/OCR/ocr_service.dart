import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart' show Rect;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:image/image.dart' as img;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:google_mlkit_entity_extraction/google_mlkit_entity_extraction.dart';

/// Offline OCR Service (on-device, via Google ML Kit Text Recognition).
/// No network calls are made.
class OcrService {
  OcrService._();
  static final OcrService instance = OcrService._();

  TextRecognizer? _recognizer;

  TextRecognizer get _textRecognizer {
    _recognizer ??= TextRecognizer(script: TextRecognitionScript.latin);
    return _recognizer!;
  }

  // ── Daten aus assets/ocr/*.json (lazy, gecacht) ────────────────────────
  static List<Map<String, dynamic>>? _storesCache;
  static List<String>? _manufacturersCache;

  static Future<void> _ensureDataLoaded() async {
    if (_storesCache != null && _manufacturersCache != null) return;
    try {
      final storesJson = await rootBundle.loadString('assets/ocr/stores.json');
      final mfgJson = await rootBundle.loadString('assets/ocr/manufacturers.json');
      _storesCache = (jsonDecode(storesJson) as List).cast<Map<String, dynamic>>();
      _manufacturersCache = (jsonDecode(mfgJson) as List).cast<String>();
    } catch (_) {
      _storesCache ??= <Map<String, dynamic>>[];
      _manufacturersCache ??= <String>[];
    }
  }

  static List<Map<String, dynamic>> get _stores => _storesCache ?? <Map<String, dynamic>>[];
  static List<String> get _manufacturers => _manufacturersCache ?? <String>[];

  static bool _hasLegalForm(String lower) {
    const forms = [
      'gmbh', 'ag', 'kg', 'ohg', 'gbr', 'ltd', 'llc', 'inc', 'plc', 'corp',
      'co.', 'sa', 'sarl', 'sas', 'sl', 's.l.', 'bv', 'nv', 'spa', 'srl',
      'gmbh & co', 'e.k.', 'ek',
    ];
    return forms.any((f) => lower.contains(f));
  }

  // ── Kopfzeilen-Müllwörter (DE/EN/FR/ES) ───────────────────────────────
  static const Set<String> _headerJunk = {
    'kassenbon', 'quittung', 'rechnung', 'beleg', 'filiale', 'willkommen',
    'uid', 'mwst', 'ust', 'ust-id', 'tel', 'telefon', 'phone', 'fax',
    'adresse', 'strasse', 'straße', 'str.', 'plz', 'ort', 'kunde', 'kunden',
    'kassenbeleg', 'zwischensumme', 'summe', 'bar', 'karte', 'kreditkarte',
    'receipt', 'invoice', 'welcome', 'customer', 'cash', 'card', 'change',
    'subtotal', 'total', 'vat', 'tax', 'store', 'branch', 'zip', 'postal',
    'ticket de caisse', 'facture', 'bienvenue', 'client', 'especes',
    'carte', 'monnaie', 'sous-total', 'tva', 'telephone',
    'recibo', 'factura', 'bienvenido', 'cliente', 'efectivo', 'tarjeta',
    'cambio', 'iva', 'direccion', 'telefono',
  };

  // ── Nicht-Produkt-Zeilen ──────────────────────────────────────────────
  static bool _isNonProductLine(String line) {
    final l = line.toLowerCase();
    const junk = [
      'total', 'summe', 'zwischensumme', 'subtotal', 'mwst', 'ust', 'ust-id', 'tax',
      'bar', 'karte', 'card', 'cash', 'rückgeld', 'change', 'rabatt',
      'discount', 'pfand', 'deposit', 'datum', 'date', 'uhrzeit', 'time',
      'kassen', 'kasse', 'bon', 'beleg', 'nr.', 'nr ', 'id:', 'uid',
      'tel', 'telefon', 'phone', 'fax', 'iban', 'bic', 'uid-nr',
      'mwst.', 'mwst%', 'mwst %', 'mwst-id', 'rechnung', 'quittung',
      'sous-total', 'tva', 'especes', 'monnaie', 'remise',
      'ticket de caisse', 'facture', 'efectivo', 'tarjeta', 'cambio', 'iva',
      'recibo', 'factura',
    ];
    for (final j in junk) {
      if (l == j || l.startsWith('$j ') || l.startsWith('$j:') ||
          l.startsWith('$j.') || l.contains(' $j ') || l.contains(' $j:')) {
        return true;
      }
    }
    if (RegExp(r'^[\d\s\-\.]+$').hasMatch(line.trim())) return true;
    if (RegExp(r'^\d{1,6}[.,]\d{2}\s*€?\$?$').hasMatch(line.trim())) return true;
    return false;
  }

  static bool isLabelLine(String s) {
    final l = s.toLowerCase();
    return l.contains('date') || l.contains('datum') || l.contains('price') ||
        l.contains('preis') || l.contains('bought') || l.contains('gekauft') ||
        l.contains('store') || l.contains('kauf') || l.contains('hersteller') ||
        l.contains('manufacturer') || l.contains('fabricant') || l.contains('fabricante') ||
        l.contains('total') || l.contains('summe') || l.contains('mwst') ||
        l.contains('tax') || l.contains('receipt') || l.contains('kassenbon') ||
        l.contains('subtotal') || l.contains('tva') || l.contains('iva') ||
        l.contains('recibo') || l.contains('factura');
  }

  /// Preprocesses an image to improve OCR accuracy.
  Future<String> prepareImage(String sourcePath) async {
    try {
      final bytes = await File(sourcePath).readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return sourcePath;

      img.Image work = decoded;
      if (work.width < 1000) {
        final scale = 1000 / work.width;
        work = img.copyResize(work,
            width: (work.width * scale).round(),
            height: (work.height * scale).round(),
            interpolation: img.Interpolation.cubic);
      }

      work = img.grayscale(work);
      work = img.adjustColor(work, contrast: 1.4, brightness: 1.05);
      work = img.convolution(work, filter: [0, -1, 0, -1, 5, -1, 0, -1, 0]);

      final tempDir = await getTemporaryDirectory();
      final outPath = path.join(tempDir.path,
          'ocr_prep_${DateTime.now().millisecondsSinceEpoch}.png');
      final png = img.encodePng(work);
      await File(outPath).writeAsBytes(png);
      return outPath;
    } catch (_) {
      return sourcePath;
    }
  }

  /// Runs OCR on the given image path and returns the recognized text.
  Future<String> recognizeText(String imagePath) async {
    final prepared = await prepareImage(imagePath);
    String best = '';
    for (final candidate in <String>[prepared, imagePath]) {
      if (candidate.isEmpty) continue;
      try {
        final inputImage = InputImage.fromFilePath(candidate);
        final result = await _textRecognizer.processImage(inputImage);
        if (result.text.trim().length > best.trim().length) {
          best = result.text;
        }
      } catch (_) {}
    }
    return best;
  }

  /// Crops a region from [sourcePath] given normalized rect (0..1) and runs OCR.
  Future<String> recognizeRegion(String sourcePath, Rect region) async {
    try {
      final bytes = await File(sourcePath).readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return await recognizeText(sourcePath);

      final x = (region.left * decoded.width).round().clamp(0, decoded.width - 1);
      final y = (region.top * decoded.height).round().clamp(0, decoded.height - 1);
      final w = (region.width * decoded.width).round().clamp(1, decoded.width - x);
      final h = (region.height * decoded.height).round().clamp(1, decoded.height - y);

      final cropped = img.copyCrop(decoded, x: x, y: y, width: w, height: h);
      final tempDir = await getTemporaryDirectory();
      final outPath = path.join(tempDir.path,
          'ocr_crop_${DateTime.now().millisecondsSinceEpoch}.png');
      await File(outPath).writeAsBytes(img.encodePng(cropped));
      return await recognizeText(outPath);
    } catch (_) {
      return await recognizeText(sourcePath);
    }
  }

  /// Parses recognized text into warranty-relevant fields.
  /// Returns a map with keys: name, woGekauft, preis, hersteller, kaufDatum, kategorie.
  static Future<Map<String, String>> parseFields(String text, {String languageCode = 'de'}) async {
    await _ensureDataLoaded();
    final result = <String, String>{
      'name': '',
      'woGekauft': '',
      'preis': '',
      'hersteller': '',
      'kaufDatum': '',
      'kategorie': '',
    };

    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    // ── 1. Händlererkennung (Whitelist aus JSON) ──────────────────────
    final lowerText = text.toLowerCase();
    for (final store in _stores) {
      final name = store['name'] as String;
      final variants = (store['variants'] as List).cast<String>();
      for (final v in variants) {
        if (lowerText.contains(v.toLowerCase())) {
          result['woGekauft'] = _cleanStore(name);
          break;
        }
      }
      if (result['woGekauft']!.isNotEmpty) break;
    }

    // Fallback: erste 3-5 Zeilen, smarte Firmenerkennung (auch Rechtsformen)
    if (result['woGekauft']!.isEmpty) {
      for (final line in lines.take(5)) {
        final lower = line.toLowerCase();
        final hasLegal = _hasLegalForm(lower);
        if (!hasLegal) {
          if (_headerJunk.any((j) => lower.contains(j))) continue;
          if (RegExp(r'^\d').hasMatch(line)) continue;
          if (RegExp(r'\d{4,}').hasMatch(line)) continue;
        }
        if (line.length < 3) continue;
        String storeVal = line;
        final ci = line.indexOf(RegExp(r'[:：]'));
        if (ci != -1) storeVal = line.substring(ci + 1);
        result['woGekauft'] = _cleanStore(storeVal);
        break;
      }
    }

    // ── 2. Hersteller erkennen ─────────────────────────────────────────
    for (final line in lines) {
      final lower = line.toLowerCase();
      for (final m in _manufacturers) {
        if (lower.contains(m)) {
          final idx = lower.indexOf(m);
          final original = line.substring(idx, idx + m.length);
          result['hersteller'] = _titleCaseWord(original);
          break;
        }
      }
      if (result['hersteller']!.isNotEmpty) break;
    }

    // ── 3. Datum ───────────────────────────────────────────────────────
    final dateRegex = RegExp(r'(\d{1,2})[./-](\d{1,2})[./-](\d{2,4})');
    String? chosenDate;
    for (final line in lines) {
      final lower = line.toLowerCase();
      final isDateLine = lower.contains('datum') || lower.contains('date') ||
          lower.contains('kauf') || lower.contains('bought') ||
          lower.contains('purchase') || lower.contains('fecha') ||
          lower.contains('achat');
      final m = dateRegex.firstMatch(line);
      if (m != null) {
        final d = m.group(1)!.padLeft(2, '0');
        final mo = m.group(2)!.padLeft(2, '0');
        var y = m.group(3)!;
        if (y.length == 2) y = '20$y';
        final candidate = '$d.$mo.$y';
        if (isDateLine) {
          chosenDate = candidate;
          break;
        }
        chosenDate ??= candidate;
      }
    }
    if (chosenDate != null) {
      result['kaufDatum'] = chosenDate;
    }

    // ── 4. Preis ───────────────────────────────────────────────────────
    final priceRegex = RegExp(r'(\d{1,6}[.,]\d{2})');
    final prices = <String>[];
    for (final line in lines) {
      for (final m in priceRegex.allMatches(line)) {
        prices.add(m.group(1)!.replaceAll(',', '.'));
      }
    }
    if (prices.isNotEmpty) {
      double best = 0;
      String bestStr = prices.last;
      for (final p in prices) {
        final v = double.tryParse(p) ?? 0;
        if (v >= best) {
          best = v;
          bestStr = p;
        }
      }
      result['preis'] = bestStr;
    }

    // ── 5. Produktname ─────────────────────────────────────────────────
    for (final line in lines) {
      if (_isNonProductLine(line)) continue;
      final m = priceRegex.firstMatch(line);
      String namePart = '';
      if (m != null) {
        namePart = line.substring(0, m.start).trim();
        if (namePart.isEmpty) {
          final afterPrice = line.substring(m.end).trim();
          if (afterPrice.length > 2) namePart = afterPrice;
        }
      } else {
        namePart = line;
      }
      namePart = namePart.replaceFirst(
          RegExp(r'^(name|produkt|product|artikel|item|bezeichnung|beschreibung)\s*[:：]?\s*',
              caseSensitive: false),
          '');
      final ci = namePart.indexOf(RegExp(r'[:：]'));
      if (ci != -1 && ci < namePart.length - 1) {
        final after = namePart.substring(ci + 1).trim();
        if (after.isNotEmpty) namePart = after;
      }
      namePart = namePart
          .replaceAll(RegExp(r'\b\d+x\b', caseSensitive: false), '')
          .replaceAll(RegExp(r'\bstk\b', caseSensitive: false), '')
          .replaceAll(RegExp(r'\bpcs\b', caseSensitive: false), '')
          .replaceAll(RegExp(r'^[\d.\-•\s]+'), '')
          .trim();
      namePart = namePart.replaceFirst(RegExp(r'^\d{4,}\s+'), '');
      if (namePart.length > 2 && !isLabelLine(namePart)) {
        result['name'] = _cleanName(_toTitleCase(namePart));
        break;
      }
    }
    if (result['name']!.isEmpty) {
      String? best;
      int bestScore = 0;
      for (final line in lines) {
        final lower = line.toLowerCase();
        if (line.length < 3) continue;
        if (dateRegex.hasMatch(line)) continue;
        if (_isNonProductLine(line)) continue;
        if (isLabelLine(lower)) continue;
        final letters = line.replaceAll(RegExp(r'[^a-zA-ZäöüÄÖÜß]'), '').length;
        if (letters > bestScore) {
          bestScore = letters;
          best = line;
        }
      }
      if (best != null) {
        result['name'] = _cleanName(_toTitleCase(best));
      }
    }
    if (result['name']!.isEmpty) {
      for (final line in lines) {
        if (line.trim().length > 2 && !dateRegex.hasMatch(line) && !_isNonProductLine(line)) {
          result['name'] = _cleanName(_toTitleCase(line));
          break;
        }
      }
    }

    // ── 6. Kategorie erkennen ───────────────────────────────────────────
    final combined = ('${result['name']} $text').toLowerCase();
    const categoryMap = <String, List<String>>{
      'electronics': [
        'phone', 'smartphone', 'laptop', 'notebook', 'tv', 'fernseher',
        'computer', 'tablet', 'kopfhörer', 'headphone', 'kamera', 'camera',
        'elektronik', 'electronic', 'monitor', 'drucker', 'printer'
      ],
      'furniture': [
        'stuhl', 'chair', 'tisch', 'table', 'schrank', 'cabinet', 'sofa',
        'bett', 'bed', 'möbel', 'furniture', 'regal', 'shelf'
      ],
      'household': [
        'staubsauger', 'vacuum', 'mixer', 'toaster', 'kühlschrank', 'fridge',
        'waschmaschine', 'washer', 'haushalt', 'household', 'küche', 'kitchen',
        'bügeleisen', 'iron'
      ],
    };
    for (final entry in categoryMap.entries) {
      if (entry.value.any((k) => combined.contains(k))) {
        result['kategorie'] = entry.key;
        break;
      }
    }

    // ── 7. Entity Extraction (Datetime & Money) ────────────────────────
    try {
      final lang = _mapEntityLanguage(languageCode);
      final extractor = EntityExtractor(language: lang);
      final annotations = await extractor.annotateText(
        text,
        entityTypesFilter: const [EntityType.dateTime, EntityType.money],
      );
      for (final ann in annotations) {
        for (final e in ann.entities) {
          if (e is DateTimeEntity && result['kaufDatum']!.isEmpty) {
            final dt = DateTime.fromMillisecondsSinceEpoch(e.timestamp, isUtc: true).toLocal();
            result['kaufDatum'] =
                '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}.${dt.year}';
          } else if (e is MoneyEntity && result['preis']!.isEmpty) {
            final frac = e.fractionPart.toString().padLeft(2, '0');
            result['preis'] = '${e.integerPart}.$frac';
          }
        }
      }
      await extractor.close();
    } catch (_) {
      // Fallback: Regex-Ergebnisse bleiben erhalten.
    }

    return result;
  }

  static EntityExtractorLanguage _mapEntityLanguage(String code) {
    switch (code.toLowerCase()) {
      case 'de':
        return EntityExtractorLanguage.german;
      case 'fr':
        return EntityExtractorLanguage.french;
      case 'es':
        return EntityExtractorLanguage.spanish;
      default:
        return EntityExtractorLanguage.english;
    }
  }

  /// Extracts product candidates (name + price) from receipt text.
  static List<Map<String, String>> extractCandidates(String text) {
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final priceRegex = RegExp(r'(\d{1,6}[.,]\d{2})');
    final candidates = <Map<String, String>>[];
    for (final line in lines) {
      if (_isNonProductLine(line)) continue;
      final lower = line.toLowerCase();
      if (lower.contains('total') || lower.contains('summe') || lower.contains('mwst') ||
          lower.contains('tax') || lower.contains('subtotal') || lower.contains('tva') ||
          lower.contains('iva')) {
        continue;
      }
      final m = priceRegex.firstMatch(line);
      if (m != null) {
        var namePart = line.substring(0, m.start).trim();
        namePart = namePart.replaceFirst(
            RegExp(r'^(name|produkt|product|artikel|item|bezeichnung)\s*[:：]?\s*',
                caseSensitive: false),
            '');
        final price = m.group(1)!.replaceAll(',', '.');
        if (namePart.length > 1) {
          candidates.add({
            'name': _cleanName(_toTitleCase(namePart)),
            'preis': price,
          });
        }
      }
    }
    if (candidates.isEmpty) {
      candidates.add({'name': '', 'preis': ''});
    }
    return candidates;
  }

  // ── Helpers ────────────────────────────────────────────────────────────

  static String _cleanStore(String s) {
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.length > 20) s = s.substring(0, 20);
    return s.toUpperCase();
  }

  static String _cleanName(String s) {
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    s = s.replaceFirst(RegExp(r'^[\d.\-•\s]+'), '');
    if (s.length > 40) s = s.substring(0, 40);
    return s;
  }

  static String _titleCaseWord(String w) {
    if (w.isEmpty) return w;
    const abbrevs = {'usb', 'led', 'tv', 'gb', 'ssd', 'hd', '4k', 'wifi', 'hdmi', 'ram', 'cpu', 'gpu'};
    if (abbrevs.contains(w.toLowerCase())) return w.toUpperCase();
    return w[0].toUpperCase() + w.substring(1).toLowerCase();
  }

  static String _toTitleCase(String s) {
    const abbrevs = {'usb', 'led', 'tv', 'gb', 'ssd', 'hd', '4k', 'wifi', 'hdmi', 'ram', 'cpu', 'gpu', 'tb'};
    return s.split(RegExp(r'\s+')).map((w) {
      if (w.isEmpty) return w;
      final lower = w.toLowerCase();
      if (abbrevs.contains(lower)) return w.toUpperCase();
      if (w == w.toUpperCase() && w.length > 1 && RegExp(r'[A-Z]').hasMatch(w)) {
        return w[0].toUpperCase() + w.substring(1).toLowerCase();
      }
      return w;
    }).join(' ');
  }

  static Future<bool> isEntityModelReady(String languageCode) async {
    try {
      final manager = EntityExtractorModelManager();
      final lang = _mapEntityLanguage(languageCode);
      return await manager.isModelDownloaded(lang.name);
    } catch (_) {
      return false;
    }
  }

  void dispose() {
    _recognizer?.close();
    _recognizer = null;
  }
}