import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart' show Rect;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:image/image.dart' as img;
import 'package:flutter_tesseract_ocr/flutter_tesseract_ocr.dart';
import 'entity_extractor_regex.dart';
import 'image_preprocessor.dart';
import 'ocr_debug.dart';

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

  /// Mappt den App-Sprachcode auf das primäre Tesseract-Sprachmodell.
  /// Bewusst nur eine Sprache: Tesseract ist mit mehreren Sprachen
  /// gleichzeitig deutlich ungenauer (offizielle Empfehlung).
  static String tessLanguageFor(String languageCode) {
    switch (languageCode.toLowerCase()) {
      case 'de':
        return 'deu';
      case 'fr':
        return 'fra';
      case 'es':
        return 'spa';
      default:
        return 'eng';
    }
  }

  /// Stellt sicher, dass die auf dem Gerät kopierten Tesseract-Sprachmodelle
  /// zum aktuell gebündelten Stand passen. Das Plugin kopiert nur, wenn die
  /// Datei fehlt – veraltete (z. B. tessdata_fast) oder abgebrochen kopierte
  /// Modelle würden sonst für immer verwendet. Bei Größenabweichung wird die
  /// Datei gelöscht, damit das Plugin sie neu aus den Assets kopiert.
  Future<void> _ensureTessdataCurrent() async {
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final tessDir = Directory(path.join(appDir.path, 'tessdata'));
      final configRaw = await rootBundle.loadString('assets/tessdata_config.json');
      final config = jsonDecode(configRaw) as Map<String, dynamic>;
      final files = (config['files'] as List).cast<String>();
      for (final f in files) {
        final localFile = File(path.join(tessDir.path, f));
        if (!await localFile.exists()) continue;
        final data = await rootBundle.load('assets/tessdata/$f');
        final localLen = await localFile.length();
        if (localLen != data.lengthInBytes) {
          await localFile.delete();
        }
      }
    } catch (_) {
      // Kein harter Fehler – das Plugin kopiert fehlende Dateien selbst.
    }
  }

  /// Preprocesses an image and returns the path of the primary variant
  /// (normalized grayscale). Kept for API compatibility.
  Future<String> prepareImage(String sourcePath) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final variants = await ImagePreprocessor.prepare(sourcePath, tempDir.path);
      if (variants.isNotEmpty) return variants.first.filePath;
    } catch (_) {}
    return sourcePath;
  }

  /// Letztes Debug-Verzeichnis (nur Debug-Builds) – für „Diagnose teilen".
  static String? lastDebugDir;

  /// Einfacher Text-Score für die Varianten-Auswahl (0..1).
  static double scoreText(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 0;
    final tokens = trimmed.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return 0;
    final plausible = tokens.where((t) {
      final hasLetter = RegExp(r'[A-Za-zÀ-ÿ]').hasMatch(t);
      final hasAlnum = RegExp(r'[A-Za-zÀ-ÿ0-9]').hasMatch(t);
      return hasAlnum && (hasLetter || RegExp(r'^\d+[.,]?\d*$').hasMatch(t));
    }).length;
    final ratio = plausible / tokens.length;
    final lengthScore = (trimmed.length / 200).clamp(0.0, 1.0);
    return 0.6 * ratio + 0.4 * lengthScore;
  }

  /// Runs OCR on the given image path and returns the recognized text.
  /// Probiert mehrere Varianten und PSM-Modi, bei schlechtem Ergebnis auch
  /// gedrehte Varianten (90°/180°/270°). Gesamt-Timeout 20 s – es wird immer
  /// das bisher beste Ergebnis zurückgegeben.
  Future<String> recognizeText(String imagePath,
      {String language = 'deu'}) async {
    await _ensureTessdataCurrent();
    final debug = await OcrDebugSession.create();
    if (debug != null) lastDebugDir = debug.directory.path;
    final started = DateTime.now();
    final deadline = started.add(const Duration(seconds: 20));
    final tempDir = await getTemporaryDirectory();

    String best = '';
    var bestScore = 0.0;
    Object? lastError;

    bool timeLeft() => DateTime.now().isBefore(deadline);

    Future<void> run(String filePath, String psm, String lang) async {
      if (filePath.isEmpty || !timeLeft()) return;
      final sw = Stopwatch()..start();
      try {
        final result = await FlutterTesseractOcr.extractText(
          filePath,
          language: lang,
          args: {
            'preserve_interword_spaces': '1',
            'psm': psm,
            // Verhindert eine falsche DPI-Schätzung durch Tesseract.
            'user_defined_dpi': '300',
          },
        ).timeout(const Duration(seconds: 20));
        final score = scoreText(result);
        if (score > bestScore ||
            (score == bestScore && result.trim().length > best.trim().length)) {
          best = result;
          bestScore = score;
        }
        await debug?.logVariant(
          variant: filePath == imagePath ? 'original' : path.basename(filePath),
          psm: psm,
          language: lang,
          durationMs: sw.elapsedMilliseconds,
          score: score,
          text: result,
        );
      } catch (e) {
        lastError = e;
        await debug?.log(
            'ERROR variant=$filePath psm=$psm lang=$lang error=$e');
      }
    }

    // Block 1: Bildvarianten (bereits orientierungskorrigiert, normalisiert).
    List<PreparedVariant> variants = const [];
    try {
      variants = await ImagePreprocessor.prepare(imagePath, tempDir.path);
      for (final v in variants) {
        await debug?.saveBytes(
            'variant_${v.label}', await File(v.filePath).readAsBytes());
      }
    } catch (e) {
      await debug?.log('preprocess error: $e');
    }

    // Beleg-Modus: Textblock (PSM 6) auf allen Varianten.
    for (final v in variants) {
      await run(v.filePath, '6', language);
      if (bestScore > 0.65) break; // gut genug – Zeit sparen
    }
    // Original als Fallback.
    if (bestScore < 0.4) {
      await run(imagePath, '6', language);
    }
    // PSM 4 (einzelne Spalte) und 11 (verstreuter Text), z. B. für Verpackungen.
    if (bestScore < 0.4 && variants.isNotEmpty) {
      await run(variants.first.filePath, '4', language);
      await run(variants.last.filePath, '11', language);
    }
    // Andere Sprache probieren (eng für Zahlen/Latein oft besser).
    if (bestScore < 0.25 && language != 'eng') {
      await run(variants.isNotEmpty ? variants.first.filePath : imagePath,
          '6', 'eng');
    }
    // Sehr schlecht: alle Sprachen kombinieren.
    if (bestScore < 0.25 && language != 'deu+eng+fra+spa') {
      await run(variants.isNotEmpty ? variants.first.filePath : imagePath,
          '6', 'deu+eng+fra+spa');
    }

    // Orientierung: bei schlechtem Ergebnis gedrehte Varianten testen.
    if (bestScore < 0.35 && variants.isNotEmpty && timeLeft()) {
      try {
        final rotations = await ImagePreprocessor.rotate(
            variants.first.filePath, tempDir.path, [90, 180, 270]);
        for (final r in rotations) {
          await run(r.filePath, '6', language);
          if (bestScore > 0.5) break;
        }
      } catch (e) {
        await debug?.log('rotation error: $e');
      }
    }

    final durationMs = DateTime.now().difference(started).inMilliseconds;
    if (best.trim().isEmpty && lastError != null) {
      await debug?.log('total=${durationMs}ms RESULT=error error=$lastError');
      throw Exception('OCR failed: $lastError');
    }
    await debug?.log(
        'total=${durationMs}ms RESULT=ok chars=${best.length} score=${bestScore.toStringAsFixed(3)}');
    return best;
  }

  /// Crops a region from [sourcePath] given normalized rect (0..1) and runs OCR.
  /// Die Koordinaten beziehen sich auf das angezeigte (EXIF-korrigierte) Bild.
  Future<String> recognizeRegion(String sourcePath, Rect region,
      {String language = 'deu'}) async {
    try {
      final bytes = await File(sourcePath).readAsBytes();
      var decoded = img.decodeImage(bytes);
      if (decoded == null) {
        return await recognizeText(sourcePath, language: language);
      }
      // Gleiche Orientierung wie die Anzeige im Auswahl-Dialog.
      decoded = img.bakeOrientation(decoded);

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

  /// Parst OCR-Text in die relevanten Felder (siehe EntityExtractorRegex).
  /// Rückgabe: name, woGekauft, preis, hersteller, kaufDatum, kategorie
  /// (leer, wenn nicht zuverlässig erkannt).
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

    // Produktname nur aus eindeutig erkannten Produktzeilen.
    final candidates = await extractCandidates(text);
    final named =
        candidates.where((c) => (c['name'] ?? '').isNotEmpty).toList();
    if (named.isNotEmpty) {
      final candidate = named.first;
      final candidateName = candidate['name']!;
      final fromLine = candidate['hersteller'] ?? '';
      if (!(fromLine.isNotEmpty &&
          candidateName.toLowerCase() == fromLine.toLowerCase())) {
        result['name'] = candidateName;
      }
      if (fromLine.isNotEmpty) {
        result['hersteller'] = fromLine;
      }
    }

    // Kategorie erkennen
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
  /// Optimized for long receipts: lines with only a price are combined with
  /// the name from the previous line, summary/payment lines are skipped and
  /// duplicates are removed.
  static Future<List<Map<String, String>>> extractCandidates(String text) async {
    await _ensureDataLoaded();
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final candidates = <Map<String, String>>[];
    final seen = <String>{};
    String? pendingName;

    void addCandidate(String rawName, String rawPrice) {
      var namePart = rawName
          .replaceFirst(
              RegExp(r'^(name|produkt|product|artikel|item|bezeichnung)\s*[:：]?\s*',
                  caseSensitive: false),
              '')
          .replaceAll(RegExp(r'\b\d+\s*[xX*]\b'), '')
          .replaceAll(RegExp(r'\b\d+\s*stk\b', caseSensitive: false), '')
          .replaceAll(RegExp(r'\b\d+\s*pcs\b', caseSensitive: false), '')
          .replaceAll(RegExp(r'^[\d.\-•\s]+'), '')
          .trim();
      namePart = namePart.replaceFirst(RegExp(r'^\d{4,}\s+'), '');
      if (namePart.length <= 1) return;

      // Eindeutigkeit: mindestens 3 Buchstaben im Namen.
      final letterCount =
          namePart.replaceAll(RegExp(r'[^a-zA-ZäöüÄÖÜßéèàçñ]'), '').length;
      if (letterCount < 3) return;

      // Keine Firmennamen, Adressen oder Händler als Produktname übernehmen.
      final lowerName = namePart.toLowerCase();
      const legalForms = [
        'gmbh', ' ag', 'kg', 'ohg', 'gbr', 'ltd', 'llc', 'inc', 'plc',
        'corp', 'sarl', 'sas', 's.a.', 's.l.', 'spa', 'srl',
      ];
      if (legalForms.any((f) => lowerName.contains(f))) return;
      if (RegExp(r'(straße|strasse|str\.|weg|gasse|platz|allee)\s*\d',
              caseSensitive: false)
          .hasMatch(namePart)) {
        return;
      }
      for (final store in _stores) {
        final storeName = (store['name'] as String? ?? '').toLowerCase().trim();
        if (storeName.length > 2 && lowerName.contains(storeName)) return;
      }

      final price = rawPrice.replaceAll(',', '.');
      final name = _cleanName(_toTitleCase(namePart));
      final key = '$name|$price';
      if (seen.contains(key)) return;
      seen.add(key);

      String hersteller = '';
      for (final man in _manufacturers) {
        final ml = man.toLowerCase();
        final hit = ml.length <= 2
            ? namePart.contains(man.toUpperCase())
            : lowerName.contains(ml);
        if (hit) {
          hersteller = ml.length <= 3
              ? man.toUpperCase()
              : man[0].toUpperCase() + man.substring(1);
          break;
        }
      }
      candidates.add({'name': name, 'preis': price, 'hersteller': hersteller});
    }

    for (final line in lines) {
      final lower = line.toLowerCase();
      final matches = _priceRegex.allMatches(line).toList();

      // Datumszeilen nie als Produkt interpretieren (12.03.2025 sieht
      // für den Preis-Regex sonst wie "12.03" aus).
      if (_dateRegex.hasMatch(line)) {
        pendingName = null;
        continue;
      }

      // Reine Preiszeile (z. B. "899,00", "19,99 A"): Name aus Vorzeile.
      if (matches.length == 1 && _isPurePriceLine(line)) {
        if (pendingName != null) {
          addCandidate(pendingName, matches.first.group(1)!);
          pendingName = null;
        }
        continue;
      }

      if (_isNonProductLine(line) || _isSummaryLine(lower)) {
        pendingName = null;
        continue;
      }

      if (matches.isEmpty) {
        // Mögliche Produktzeile ohne Preis (Name steht in eigener Zeile).
        if (_looksLikeProductText(line)) pendingName = line;
        continue;
      }

      // Preis am Zeilenende ist der Zeilensumme am nächsten.
      final price = matches.last.group(1)!;
      final before = line.substring(0, matches.first.start).trim();
      if (before.isEmpty) {
        if (pendingName != null) {
          addCandidate(pendingName, price);
          pendingName = null;
        }
      } else {
        addCandidate(before, price);
        pendingName = null;
      }
    }

    if (candidates.isEmpty) {
      candidates.add({'name': '', 'preis': '', 'hersteller': ''});
    }
    return candidates;
  }

  static final RegExp _priceRegex = RegExp(r'(\d{1,6}[.,]\d{2})');
  static final RegExp _dateRegex = RegExp(r'\d{1,2}[./-]\d{1,2}[./-]\d{2,4}');

  /// Zeile besteht (nahezu) nur aus einem Preis.
  static bool _isPurePriceLine(String line) {
    return RegExp(r'^[^\w]{0,3}\d{1,6}[.,]\d{2}\s*[€$]?\s*[A-Za-z*%]{0,3}$')
        .hasMatch(line.trim());
  }

  /// Typische Summen-/Zahlungszeilen, die nie ein Produkt sind.
  static bool _isSummaryLine(String lower) {
    const words = [
      'total', 'summe', 'zwischensumme', 'subtotal', 'mwst', 'ust', 'tax',
      'tva', 'iva', 'gegeben', 'zahlung', 'payment', 'bezahlt', 'paid',
      'rückgeld', 'wechselgeld', 'change', 'monnaie', 'cambio',
      'bar', 'karte', 'card', 'visa', 'mastercard', 'maestro', 'ec-karte',
      'rabatt', 'discount', 'remise', 'descuento', 'gutschein', 'coupon',
      'pfand', 'deposit', 'netto', 'brutto', 'gratis', 'free',
      'kassenbon', 'beleg', 'rechnung', 'receipt', 'invoice', 'quittung',
      'datum', 'date', 'uhrzeit', 'time', 'kasse', 'kassen', 'uid',
      'tse', 'signatur', 'seriennummer', 'terminal', 'transaktion',
      'transaction', 'authorization', 'genehmigung', 'kartenzahlung',
      'trinkgeld', 'tip',
    ];
    return words.any((w) =>
        lower == w ||
        lower.startsWith('$w ') ||
        lower.startsWith('$w:') ||
        lower.startsWith('$w.') ||
        lower.contains(' $w ') ||
        lower.contains(' $w:'));
  }

  /// Sieht wie eine Produktbezeichnung aus (kein Müll, kein Datum, kein Preis).
  static bool _looksLikeProductText(String line) {
    final l = line.trim();
    if (l.length < 3 || l.length > 60) return false;
    if (_priceRegex.hasMatch(l)) return false;
    if (isLabelLine(l)) return false;
    if (RegExp(r'^[\d\s\-\.*#/:]+$').hasMatch(l)) return false;
    if (RegExp(r'\d{1,2}[./-]\d{1,2}[./-]\d{2,4}').hasMatch(l)) return false;
    final letters = l.replaceAll(RegExp(r'[^a-zA-ZäöüÄÖÜßéèàçñ]'), '').length;
    return letters >= 3;
  }

  // ── Nicht-Produkt-Zeilen ──────────────────────────────────────────────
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
