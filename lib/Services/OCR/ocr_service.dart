import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart' show Rect;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:image/image.dart' as img;
import 'entity_extractor_regex.dart';
import 'image_preprocessor.dart';
import 'ocr_debug.dart';
import 'ocr_engine.dart';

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

  /// Austauschbare OCR-Engine (aktuell Tesseract).
  static const OcrEngine _engine = TesseractOcrEngine();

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
        final result = await _engine
            .recognize(filePath, language: lang, psm: psm)
            .timeout(const Duration(seconds: 20));
        final score = result.score;
        if (score > bestScore ||
            (score == bestScore &&
                result.text.trim().length > best.trim().length)) {
          best = result.text;
          bestScore = score;
        }
        await debug?.logVariant(
          variant: filePath == imagePath ? 'original' : path.basename(filePath),
          psm: psm,
          language: lang,
          durationMs: sw.elapsedMilliseconds,
          score: score,
          text: result.text,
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

  /// Parses recognized text into the warranty-relevant fields.
  /// Returns a map with keys: name, woGekauft, preis, hersteller, kaufDatum,
  /// kategorie, garantieMonate, seriennummer, qualitaet.
  static Future<Map<String, String>> parseFields(String text,
      {String languageCode = 'de'}) async {
    await _ensureDataLoaded();
    final extractor = EntityExtractorRegex(
      stores: _stores,
      manufacturers: _manufacturers,
    );
    final extraction = extractor.extract(text);

    // Produktname: ersten Kandidaten nehmen, der nicht nur die Marke ist.
    String name = '';
    for (final p in extraction.products) {
      if (extraction.manufacturer.isNotEmpty &&
          p.name.toLowerCase() == extraction.manufacturer.toLowerCase()) {
        continue;
      }
      name = p.name;
      break;
    }

    final result = <String, String>{
      'name': name,
      'woGekauft': extraction.merchant,
      'preis': extraction.total,
      'hersteller': extraction.manufacturer,
      'kaufDatum': extraction.date,
      'kategorie': '',
      'garantieMonate': extraction.warrantyMonths?.toString() ?? '',
      'seriennummer': extraction.serial,
      'qualitaet': extraction.quality,
    };

    // Category detection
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

  /// Extracts product candidates (name + price + manufacturer) from text,
  /// best candidate first.
  static Future<List<Map<String, String>>> extractCandidates(
      String text) async {
    await _ensureDataLoaded();
    final extractor = EntityExtractorRegex(
      stores: _stores,
      manufacturers: _manufacturers,
    );
    final products = extractor.extractProducts(text);
    if (products.isEmpty) {
      return [
        {'name': '', 'preis': '', 'hersteller': ''}
      ];
    }
    return products
        .map((p) => {
              'name': p.name,
              'preis': p.price,
              'hersteller': p.manufacturer,
            })
        .toList();
  }

  void dispose() {}
}
