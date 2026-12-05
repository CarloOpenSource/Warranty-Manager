import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart' show Rect;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:image/image.dart' as img;
import 'package:flutter_tesseract_ocr/flutter_tesseract_ocr.dart';
import 'entity_extractor_regex.dart';

/// Offline OCR Service (on-device, via Tesseract).
/// No network calls are made – all recognition runs locally.
class OcrService {
  OcrService._();
  static final OcrService instance = OcrService._();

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

  /// Mappt den App-Sprachcode auf die gebündelten Tesseract-Sprachmodelle.
  static String tessLanguageFor(String languageCode) {
    switch (languageCode.toLowerCase()) {
      case 'de':
        return 'deu+eng';
      case 'fr':
        return 'fra+eng';
      case 'es':
        return 'spa+eng';
      default:
        return 'eng';
    }
  }

  /// Preprocesses an image to improve OCR accuracy:
  /// grayscale, contrast boost, mild sharpen. Returns path to prepared file.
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
  /// Tries both a preprocessed variant and the original image and keeps the
  /// result with more recognized text.
  Future<String> recognizeText(String imagePath,
      {String language = 'deu+eng'}) async {
    final prepared = await prepareImage(imagePath);
    String best = '';
    for (final candidate in <String>[prepared, imagePath]) {
      if (candidate.isEmpty) continue;
      try {
        final result = await FlutterTesseractOcr.extractText(
          candidate,
          language: language,
          args: {
            'preserve_interword_spaces': '1',
          },
        );
        if (result.trim().length > best.trim().length) {
          best = result;
        }
      } catch (_) {}
    }
    return best;
  }

  /// Crops a region from [sourcePath] given normalized rect (0..1) and runs OCR.
  Future<String> recognizeRegion(String sourcePath, Rect region,
      {String language = 'deu+eng'}) async {
    try {
      final bytes = await File(sourcePath).readAsBytes();
      final decoded = img.decodeImage(bytes);
      if (decoded == null) {
        return await recognizeText(sourcePath, language: language);
      }

      final x = (region.left * decoded.width).round().clamp(0, decoded.width - 1);
      final y = (region.top * decoded.height).round().clamp(0, decoded.height - 1);
      final w = (region.width * decoded.width).round().clamp(1, decoded.width - x);
      final h = (region.height * decoded.height).round().clamp(1, decoded.height - y);

      final cropped = img.copyCrop(decoded, x: x, y: y, width: w, height: h);
      final tempDir = await getTemporaryDirectory();
      final outPath = path.join(tempDir.path,
          'ocr_crop_${DateTime.now().millisecondsSinceEpoch}.png');
      await File(outPath).writeAsBytes(img.encodePng(cropped));
      return await recognizeText(outPath, language: language);
    } catch (_) {
      return await recognizeText(sourcePath, language: language);
    }
  }

  /// Parses recognized text into warranty-relevant fields.
  /// Returns a map with keys: name, woGekauft, preis, hersteller, kaufDatum, kategorie.
  static Future<Map<String, String>> parseFields(String text,
      {String languageCode = 'de'}) async {
    await _ensureDataLoaded();
    final extractor = EntityExtractorRegex(
      stores: _stores,
      manufacturers: _manufacturers,
    );

    final result = <String, String>{
      'name': '',
      'woGekauft': extractor.extractMerchant(text) ?? '',
      'preis': extractor.extractAmount(text) ?? '',
      'hersteller': extractor.extractManufacturer(text) ?? '',
      'kaufDatum': extractor.extractDate(text) ?? '',
      'kategorie': '',
    };

    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    // ── Produktname ────────────────────────────────────────────────────
    // Zuerst Zeilen mit Preis prüfen (typische Produktzeilen auf Belegen),
    // danach Zeilen ohne Preis. Die Händlerzeile wird nie als Produktname
    // übernommen.
    final merchantLower = (result['woGekauft'] ?? '').toLowerCase();
    String? nameFromLine(String line) {
      if (_isNonProductLine(line)) return null;
      final m = _priceRegex.firstMatch(line);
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
      if (namePart.length <= 2) return null;
      if (isLabelLine(namePart)) return null;
      final lowerPart = namePart.toLowerCase();
      if (merchantLower.isNotEmpty &&
          (lowerPart == merchantLower || merchantLower.contains(lowerPart))) {
        return null;
      }
      return _cleanName(_toTitleCase(namePart));
    }

    String? candidateName;
    for (final line in lines) {
      if (!_priceRegex.hasMatch(line)) continue;
      candidateName = nameFromLine(line);
      if (candidateName != null) break;
    }
    if (candidateName == null) {
      for (final line in lines) {
        if (_priceRegex.hasMatch(line)) continue;
        candidateName = nameFromLine(line);
        if (candidateName != null) break;
      }
    }
    if (candidateName != null) {
      result['name'] = candidateName;
    }
    // Kein aggressiver Fallback: wenn kein Produktname zuverlässig erkannt
    // wurde, bleibt das Feld leer, um falsche Einträge zu vermeiden.

    // ── Kategorie erkennen ─────────────────────────────────────────────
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

    return result;
  }

  /// Extracts product candidates (name + price) from receipt text.
  static Future<List<Map<String, String>>> extractCandidates(String text) async {
    await _ensureDataLoaded();
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final candidates = <Map<String, String>>[];
    for (final line in lines) {
      if (_isNonProductLine(line)) continue;
      final lower = line.toLowerCase();
      if (lower.contains('total') || lower.contains('summe') || lower.contains('mwst') ||
          lower.contains('tax') || lower.contains('subtotal') || lower.contains('tva') ||
          lower.contains('iva')) {
        continue;
      }
      final m = _priceRegex.firstMatch(line);
      if (m != null) {
        var namePart = line.substring(0, m.start).trim();
        namePart = namePart.replaceFirst(
            RegExp(r'^(name|produkt|product|artikel|item|bezeichnung)\s*[:：]?\s*',
                caseSensitive: false),
            '');
        // Menge/Anzahl entfernen (z. B. "2x", "2 x", "2 Stk")
        namePart = namePart
            .replaceAll(RegExp(r'\b\d+\s*[xX*]\b'), '')
            .replaceAll(RegExp(r'\b\d+\s*stk\b', caseSensitive: false), '')
            .replaceAll(RegExp(r'\b\d+\s*pcs\b', caseSensitive: false), '')
            .replaceAll(RegExp(r'^[\d.\-•\s]+'), '')
            .trim();
        namePart = namePart.replaceFirst(RegExp(r'^\d{4,}\s+'), '');
        final price = m.group(1)!.replaceAll(',', '.');
        if (namePart.length > 1) {
          String hersteller = '';
          final lowerName = namePart.toLowerCase();
          for (final man in _manufacturers) {
            final ml = man.toLowerCase();
            if (ml.length <= 2 ? namePart.contains(man.toUpperCase()) : lowerName.contains(ml)) {
              hersteller = man[0].toUpperCase() + man.substring(1);
              break;
            }
          }
          candidates.add({
            'name': _cleanName(_toTitleCase(namePart)),
            'preis': price,
            'hersteller': hersteller,
          });
        }
      }
    }
    if (candidates.isEmpty) {
      candidates.add({'name': '', 'preis': '', 'hersteller': ''});
    }
    return candidates;
  }

  static final RegExp _priceRegex = RegExp(r'(\d{1,6}[.,]\d{2})');

  // ── Nicht-Produkt-Zeilen ────────────────────────────────��─────────────
  static bool _isNonProductLine(String line) {
    final l = line.toLowerCase();
    const junk = [
      'total', 'summe', 'zwischensumme', 'subtotal', 'mwst', 'ust', 'ust-id', 'tax',
      'bar', 'karte', 'card', 'cash', 'rückgeld', 'change', 'rabatt',
      'discount', 'pfand', 'deposit', 'datum', 'date', 'uhrzeit', 'time',
      'kassen', 'kasse', 'bon', 'beleg', 'nr.', 'nr ', 'id:', 'uid',
      'tel', 'telefon', 'phone', 'fax',
      'iban', 'bic', 'swift',
      'kreditkarte', 'credit-card', 'mastercard', 'visa',
      'rest', 'wechselgeld', 'difference', 'difference due',
      'geld-zurück', 'cashback', 'coupon', 'gutschein',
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

  // ── Helpers ────────────────────────────────────────────────────────────

  static String _cleanName(String s) {
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    s = s.replaceFirst(RegExp(r'^[\d.\-•\s]+'), '');
    if (s.length > 40) s = s.substring(0, 40);
    return s;
  }

  /// Formatiert reine GROSSBUCHSTABEN-Wörter in Title Case, Abkürzungen bleiben groß.
  static String _toTitleCase(String s) {
    const abbrevs = {
      'usb', 'led', 'tv', 'gb', 'ssd', 'hd', '4k', 'wifi', 'hdmi', 'ram',
      'cpu', 'gpu', 'tb', 'stk', 'pcs', 'xl', 'xxl', 's', 'm', 'l'
    };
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

  void dispose() {}
}
