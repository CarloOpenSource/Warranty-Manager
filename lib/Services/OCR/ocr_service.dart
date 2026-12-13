import 'dart:io';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kDebugMode, debugPrint;
import 'package:flutter/material.dart' show Rect;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:image/image.dart' as img;
import 'entity_extractor_regex.dart';
import 'ocr_debug.dart';
import 'ocr_engine.dart';
import 'ocr_spellchecker.dart';
import 'receipt_cleanup.dart';

/// Offline OCR Service (on-device, via PaddleOCR/PP-OCRv5 + ONNX Runtime).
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

  // ── PaddleOCR-Engine (lazy, gecacht) ──────────────────────────────────
  static PaddleOcrEngine? _engine;
  static String? _engineModel;

  /// Gewähltes Erkennungsmodell: 'latin' (Standard) oder 'multilingual'.
  static String ocrModel = 'latin';

  static const List<String> _paddleAssets = [
    'det.onnx',
    'rec.onnx',
    'ppocr_keys_v5_utf8.txt',
    'latin_rec.onnx',
    'latin_ppocr_keys_utf8.txt',
  ];

  /// Kopiert die gebündelten Modelle beim ersten OCR-Aufruf in das
  /// App-Verzeichnis (absolute Pfade werden vom Plugin benötigt) und hält
  /// sie aktuell (Größenvergleich bei jedem Start).
  Future<String> _ensurePaddleModels() async {
    final appDir = await getApplicationDocumentsDirectory();
    final modelDir = Directory(path.join(appDir.path, 'paddle'));
    if (!await modelDir.exists()) {
      await modelDir.create(recursive: true);
    }
    for (final name in _paddleAssets) {
      final target = File(path.join(modelDir.path, name));
      final data = await rootBundle.load('assets/paddle/$name');
      if (!await target.exists() ||
          await target.length() != data.lengthInBytes) {
        final bytes = data.buffer.asUint8List(
            data.offsetInBytes, data.lengthInBytes);
        await target.writeAsBytes(bytes, flush: true);
      }
    }
    return modelDir.path;
  }

  Future<OcrEngine> _ensureEngine() async {
    if (_engine != null && _engineModel == ocrModel) return _engine!;
    if (_engine != null) {
      // Modellwechsel: alte Engine sauber freigeben.
      try {
        await _engine!.dispose();
      } catch (_) {}
      _engine = null;
    }
    final dir = await _ensurePaddleModels();
    final isLatin = ocrModel == 'latin';
    final engine = PaddleOcrEngine(
      detPath: path.join(dir, 'det.onnx'),
      recPath: path.join(dir, isLatin ? 'latin_rec.onnx' : 'rec.onnx'),
      dictPath: path.join(
          dir, isLatin ? 'latin_ppocr_keys_utf8.txt' : 'ppocr_keys_v5_utf8.txt'),
    );
    _engine = engine;
    _engineModel = ocrModel;
    return engine;
  }

  /// Lädt die Modelle vorab, damit Fehler beim Init früh und sichtbar
  /// auftreten (statt mitten in der Analyse).
  Future<void> warmUp() async {
    await _ensureEngine();
  }

  /// Letztes Debug-Verzeichnis (nur Debug-Builds) – für „Diagnose teilen".
  static String? lastDebugDir;

  /// Konfidenz pro erkannter Zeile (0..100) der letzten OCR – für die
  /// konservative Rechtschreibprüfung.
  static Map<String, double> lastLineConfidence = const {};

  /// Dreht das Bild gemäß EXIF-Orientierung (die OCR-Engine wertet EXIF
  /// nicht aus – ein Handyfoto wäre sonst seitwärts). Nur wenn nötig:
  /// ohne Drehung bleiben die Original-Bytes erhalten.
  static Future<Uint8List> _ensureUpright(Uint8List bytes) async {
    try {
      final exif = img.decodeJpgExif(bytes);
      final orientation = exif?.imageIfd.orientation;
      if (orientation == null || orientation == 1) return bytes;
      final baked = await Isolate.run(() {
        final decoded = img.decodeImage(bytes);
        if (decoded == null) return null;
        final upright = img.bakeOrientation(decoded);
        return img.encodeJpg(upright, quality: 95);
      });
      return baked == null ? bytes : Uint8List.fromList(baked);
    } catch (_) {
      return bytes;
    }
  }

  /// Runs OCR on the given image path and returns the recognized text.
  Future<String> recognizeText(String imagePath) async {
    final debug = await OcrDebugSession.create();
    if (debug != null) lastDebugDir = debug.directory.path;
    final sw = Stopwatch()..start();
    try {
      final original = await File(imagePath).readAsBytes();
      final bytes = await _ensureUpright(original);
      if (!identical(bytes, original)) {
        await debug?.log('EXIF-Orientierung korrigiert');
        await debug?.saveBytes('upright', bytes);
      }
      await debug?.saveBytes('input', bytes,
          ext: path.extension(imagePath).replaceFirst('.', ''));
      final engine = await _ensureEngine();
      var result = await engine.recognize(bytes).timeout(
            const Duration(seconds: 30),
          );
      await debug?.logVariant(
        variant: 'paddle',
        psm: '-',
        language: 'v5-$ocrModel',
        durationMs: sw.elapsedMilliseconds,
        score: result.score,
        text: result.text,
      );

      // Full-Scan mit Hintergrund/Störtext: Beleg-Bereich zuschneiden und
      // kontrast-normalisieren, wenn die Qualität nicht gut ist. Nur
      // übernehmen, wenn es messbar besser wird.
      if (result.score < 0.6 && sw.elapsedMilliseconds < 12000) {
        try {
          final tempDir = await getTemporaryDirectory();
          final cleanedPath =
              await ReceiptCleanup.prepare(imagePath, tempDir.path);
          if (cleanedPath != null) {
            final cleanedBytes = await File(cleanedPath).readAsBytes();
            await debug?.saveBytes('cleaned', cleanedBytes);
            final cleanedSw = Stopwatch()..start();
            final cleaned = await engine.recognize(cleanedBytes).timeout(
                  const Duration(seconds: 30),
                );
            await debug?.logVariant(
              variant: 'cleaned',
              psm: '-',
              language: 'v5-$ocrModel',
              durationMs: cleanedSw.elapsedMilliseconds,
              score: cleaned.score,
              text: cleaned.text,
            );
            if (cleaned.score > result.score) {
              result = cleaned;
            }
          }
        } catch (e) {
          await debug?.log('cleanup error: $e');
        }
      }

      if (kDebugMode) {
        debugPrint('[OCR] paddle chars=${result.text.length} '
            'score=${result.score.toStringAsFixed(2)} '
            'total=${sw.elapsedMilliseconds}ms');
      }
      lastLineConfidence = {
        for (final l in result.lines)
          if (l.confidence != null) l.text.trim(): l.confidence!,
      };
      return result.text;
    } catch (e) {
      await debug?.log('ERROR paddle: $e');
      rethrow;
    } finally {
      // Engine nach dem Scan freigeben: gibt den nativen Speicher
      // (ONNX-Arena, OpenCV-Puffer) zurück und verhindert OOM bei
      // wiederholten Scans. Wird beim nächsten Scan neu erzeugt.
      try {
        await _engine?.dispose();
      } catch (_) {}
      _engine = null;
      _engineModel = null;
    }
  }

  /// Crops a region from [sourcePath] given normalized rect (0..1) and runs OCR.
  /// Die Koordinaten beziehen sich auf das angezeigte (EXIF-korrigierte) Bild.
  Future<String> recognizeRegion(String sourcePath, Rect region) async {
    try {
      final bytes = await File(sourcePath).readAsBytes();
      var decoded = img.decodeImage(bytes);
      if (decoded == null) {
        return await recognizeText(sourcePath);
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
      return await recognizeText(outPath);
    } catch (_) {
      return await recognizeText(sourcePath);
    }
  }

  /// Marken-/Händlernamen, die die Rechtschreibprüfung nie verändern darf.
  static Future<Set<String>> protectedBrandWords() async {
    await _ensureDataLoaded();
    final out = <String>{};
    for (final store in _stores) {
      final name = (store['name'] as String? ?? '').trim();
      if (name.isNotEmpty) out.add(name.toLowerCase());
      final variants = (store['variants'] as List?)?.cast<String>() ?? const [];
      for (final v in variants) {
        final variant = v.trim();
        if (variant.isNotEmpty) out.add(variant.toLowerCase());
      }
    }
    for (final m in _manufacturers) {
      out.add(m.toLowerCase());
    }
    return out;
  }

  /// Schreibt Spellcheck-Korrekturen in den Debug-Export (nur Debug-Builds).
  static Future<void> logSpellcheckCorrections(
      Iterable<SpellcheckSegment> segments) async {
    final session = OcrDebugSession.last;
    if (session == null) return;
    final corrections = segments.where((s) => s.corrected).toList();
    if (corrections.isEmpty) return;
    await session.log('Spellcheck: ${corrections.length} Korrekturen');
    for (final s in corrections) {
      await session.log('  "${s.original}" -> "${s.text}" (${s.reason})');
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
        'elektronik', 'electronic', 'monitor', 'drucker', 'printer',
        'samsung', 'galaxy', 'iphone', 'ipad', 'macbook', 'apple', 'sony',
        'huawei', 'xiaomi', 'logitech', 'nintendo', 'playstation', 'xbox',
        'pixel', 'handy', 'headset', 'maus', 'tastatur', 'bildschirm',
        'ladekabel', 'akku', 'software'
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

  Future<void> dispose() async {
    await _engine?.dispose();
    _engine = null;
    _engineModel = null;
  }
}
