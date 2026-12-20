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
import 'layout_product_extractor.dart';
import 'ocr_debug.dart';
import 'ocr_engine.dart';
import 'ocr_model_manager.dart';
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
    // Erweiterte Listen nach dem Laden der Dateien
    await _extendDataLoaded();
  }

  /// Erweiterte Händler- und Hersteller-Listen nach Basis-Daten-Ladung.
  static Future<void> _extendDataLoaded() async {
    // Zusätzliche häufige Händler hinzufügen
    final additionalStores = [
      {'name': 'Amazon', 'variants': ['amazon', 'amzn', 'amazon.de', 'amazon.co.uk']},
      {'name': 'MediaMarkt', 'variants': ['mediamarkt', 'media markt', 'media-markt', 'medlamarkt', 'mm']},
      {'name': 'Saturn', 'variants': ['saturn', 'saturn.de', 'saturn.ch']},
      {'name': 'Apple', 'variants': ['apple', 'apple.de', 'apple.com', 'appel']},
      {'name': 'IKEA', 'variants': ['ikea', 'ikéa', 'ikéa.de']},
      {'name': 'Mediamarkt', 'variants': ['mediamarkt', 'media market', 'media-markt', 'mm']},
      {'name': 'Conrad', 'variants': ['conrad', 'conrad.de']},
      {'name': 'Expert', 'variants': ['expert', 'expert.de', 'expert.ch']},
      {'name': 'Euronics', 'variants': ['euronics', 'euronic', 'euronics.de']},
      {'name': 'Notebooksbilliger', 'variants': ['notebooksbilliger', 'nbg', 'nbg.de']},
      {'name': 'Thalia', 'variants': ['thalia', 'thalia.ch']},
      {'name': 'Staples', 'variants': ['staples', 'staples.de']},
      {'name': 'Smyths Toys', 'variants': ['smyths toys', 'smyths', 'smythstoys']},
      {'name': 'Fust', 'variants': ['fust', 'fust.ch']},
      {'name': 'Interdiscount', 'variants': ['interdiscount', 'inter discount', 'interdiscount.ch']},
      {'name': 'Brack', 'variants': ['brack.ch', 'brack elektronik']},
      {'name': 'Microspot', 'variants': ['microspot']},
      {'name': 'Manor', 'variants': ['manor', 'manor.ch']},
      {'name': 'REWE', 'variants': ['rewe', 'rewe markt', 'rewe-markt', 'rewe.de']},
      {'name': 'Edeka', 'variants': ['edeka', 'edeka markt', 'edeka.de']},
      {'name': 'Kaufland', 'variants': ['kaufland', 'kaufland stiftung']},
      {'name': 'Penny', 'variants': ['penny', 'penny markt']},
      {'name': 'Netto', 'variants': ['netto marken-discount', 'netto marken discount']},
      {'name': 'Norma', 'variants': ['norma']},
      {'name': 'Denner', 'variants': ['denner']},
      {'name': 'Volg', 'variants': ['volg']},
      {'name': 'Famila', 'variants': ['famila']},
      {'name': 'Globus', 'variants': ['globus']},
      {'name': 'Aldi', 'variants': ['aldi', 'aldi sued', 'aldi süd', 'aldi nord']},
      {'name': 'Lidl', 'variants': ['lidl']},
      {'name': 'Migros', 'variants': ['migros']},
      {'name': 'Coop', 'variants': ['coop', 'für mich und dich', 'fur mich und dich', 'for mich und dich']},
      {'name': 'dm', 'variants': ['dm-drogerie markt', 'dm drogerie markt', 'dm-drogeriemarkt']},
      {'name': 'Rossmann', 'variants': ['rossmann']},
      {'name': 'Müller', 'variants': ['mueller', 'muller', 'müller']},
      {'name': 'Budni', 'variants': ['budni']},
      {'name': 'Obi', 'variants': ['obi']},
      {'name': 'Hagebau', 'variants': ['hagebau']},
      {'name': 'Toom', 'variants': ['toom']},
      {'name': 'Hornbach', 'variants': ['hornbach']},
      {'name': 'Bauhaus', 'variants': ['bauhaus']},
      {'name': 'Poco', 'variants': ['poco']},
      {'name': 'Roller', 'variants': ['roller']},
      {'name': 'Segmüller', 'variants': ['segmueller', 'segmuller', 'segmüller']},
      {'name': 'H&M', 'variants': ['h&m', 'h & m']},
      {'name': 'Zara', 'variants': ['zara']},
      {'name': 'C&A', 'variants': ['c&a', 'c & a', 'c and a']},
      {'name': 'Deichmann', 'variants': ['deichmann']},
      {'name': 'Decathlon', 'variants': ['decathlon']},
      {'name': 'Intersport', 'variants': ['intersport']},
      {'name': 'Foot Locker', 'variants': ['foot locker', 'footlocker']},
      {'name': 'Snipes', 'variants': ['snipes']},
      {'name': 'TK Maxx', 'variants': ['tk maxx', 'tkmaxx']},
      {'name': 'Aral', 'variants': ['aral']},
      {'name': 'Shell', 'variants': ['shell']},
      {'name': 'TotalEnergies', 'variants': ['totalenergies', 'total energies']},
      {'name': 'Esso', 'variants': ['esso']},
      {'name': 'Agip', 'variants': ['agip']},
      {'name': 'OMV', 'variants': ['omv']},
      {'name': 'Medimops', 'variants': ['medimops']},
      {'name': 'Walmart', 'variants': ['walmart']},
      {'name': 'Target', 'variants': ['target']},
      {'name': 'Best Buy', 'variants': ['best buy', 'bestbuy']},
      {'name': 'Costco', 'variants': ['costco']},
      {'name': 'Home Depot', 'variants': ['home depot', 'homedepot']},
      {'name': "Lowe's", 'variants': ["lowe's", 'lowes']},
      {'name': 'Tesco', 'variants': ['tesco']},
      {'name': "Sainsbury's", 'variants': ["sainsbury's", 'sainsburys']},
      {'name': 'Asda', 'variants': ['asda']},
      {'name': 'Morrisons', 'variants': ['morrisons']},
      {'name': 'Waitrose', 'variants': ['waitrose']},
      {'name': 'Marks & Spencer', 'variants': ['marks & spencer', 'marks and spencer', 'm&s']},
      {'name': 'John Lewis', 'variants': ['john lewis']},
      {'name': 'Argos', 'variants': ['argos']},
      {'name': 'Currys', 'variants': ['currys']},
      {'name': 'Boots', 'variants': ['boots']},
      {'name': 'Superdrug', 'variants': ['superdrug']},
      {'name': 'Carrefour', 'variants': ['carrefour']},
      {'name': 'Auchan', 'variants': ['auchan']},
      {'name': 'Leclerc', 'variants': ['leclerc', 'e.leclerc']},
      {'name': 'Monoprix', 'variants': ['monoprix']},
      {'name': 'Fnac', 'variants': ['fnac']},
      {'name': 'Darty', 'variants': ['darty']},
      {'name': 'Boulanger', 'variants': ['boulanger']},
      {'name': 'Mercadona', 'variants': ['mercadona']},
      {'name': 'El Corte Inglés', 'variants': ['el corte ingles', 'el corte inglés', 'corte ingles']},
      {'name': 'Soriana', 'variants': ['soriana']},
      {'name': 'Palacio de Hierro', 'variants': ['palacio de hierro']},
      {'name': 'Falabella', 'variants': ['falabella']},
      {'name': 'Ripley', 'variants': ['ripley']},
      {'name': 'Cencosud', 'variants': ['cencosud']},
      {'name': 'Lider', 'variants': ['lider']},
      {'name': 'Tottus', 'variants': ['tottus']},
      {'name': 'Woolworths', 'variants': ['woolworths']},
      {'name': 'Coles', 'variants': ['coles']},
      {'name': 'JB Hi-Fi', 'variants': ['jb hi-fi', 'jb hifi', 'jbhi-fi']},
      {'name': 'Harvey Norman', 'variants': ['harvey norman']},
      {'name': 'Officeworks', 'variants': ['officeworks']},
      {'name': 'Bunnings', 'variants': ['bunnings']},
      {'name': 'Leroy Merlin', 'variants': ['leroy merlin']},
      {'name': 'PcComponentes', 'variants': ['pccomponentes', 'pc componentes']},
    ];

    for (final store in additionalStores) {
      final nameValue = store['name'];
      if (nameValue is! String) continue;
      final lowerStoreName = nameValue.toLowerCase();
      final exists = _stores.any((s) {
        final name = s['name'];
        if (name is! String) return false;
        return name.toLowerCase() == lowerStoreName;
      });
      if (!exists) {
        _stores.add(store);
      }
    }

    // Erweiterte Hersteller-Liste
    // Hersteller-Liste (kann bei Fehler empty sein)
    final additionalManufacturers = [
      'samsung', 'apple', 'sony', 'bosch', 'logitech', 'nintendo', 'dyson',
      'lg', 'panasonic', 'philips', 'siemens', 'whirlpool', 'miele', 'aeg',
      'electrolux', 'delonghi', 'braun', 'rowenta', 'krups', 'moulinex',
      'tefal', 'ninja', 'kitchenaid', 'hp', 'dell', 'lenovo', 'asus', 'acer',
      'msi', 'canon', 'nikon', 'gopro', 'garmin', 'fitbit', 'xiaomi', 'huawei',
      'oppo', 'oneplus', 'google', 'microsoft', 'intel', 'amd', 'nvidia',
      'sage', 'smeg', 'neff', 'gaggenau', 'constructa', 'beko', 'grundig',
      'sharp', 'toshiba', 'hitachi', 'mitsubishi', 'daikin', 'fujitsu', 'jvc',
      'pioneer', 'yamaha', 'denon', 'marantz', 'onkyo', 'bose', 'sennheiser',
      'jbl', 'sonos', 'osram', 'ledvance', 'makita', 'dewalt', 'milwaukee',
      'hilti', 'festool', 'metabo', 'einhell', 'ryobi', 'black+decker',
      'stanley', 'stihl', 'husqvarna', 'gardena', 'karcher', 'nilfisk',
      'vileda', 'leifheit', 'wmf', 'zwilling', 'fissler', 'weber',
      'outdoorchef', 'campingaz', 'coleman', 'tp-link', 'netgear', 'linksys',
      'avm', 'devolo', 'd-link', 'belkin', 'razer', 'steelseries', 'corsair',
      'hyperx', 'kingston', 'sandisk', 'western digital', 'seagate', 'crucial',
      'noctua', 'be quiet', 'seasonic',
      'sanyo', 'harman', 'klipsch', 'facom', 'wiha', 'wera', 'knipex', 'silit',
      'rösle', 'napoleon', 'broil king', 'char-broil', 'signify', 'fritz',
      'g.skill', 'evga', 'gigabyte', 'zotac', 'palit', 'pny', 'sapphire',
      'powercolor', 'xfx', 'asrock', 'biostar',
      'bauknecht', 'v-zug', 'liebherr', 'jura', 'nespresso', 'gorenje', 'hisense',
      'tcl', 'epson', 'brother', 'medion', 'vorwerk',
    ];

    for (final man in additionalManufacturers) {
      if (!_manufacturers.contains(man)) {
        _manufacturers.add(man);
      }
    }
  }

  static List<Map<String, dynamic>> get _stores => _storesCache ?? <Map<String, dynamic>>[];
  static List<String> get _manufacturers => _manufacturersCache ?? <String>[];

  // ── PaddleOCR-Engine (lazy, gecacht) ──────────────────────────────────
  static PaddleOcrEngine? _engine;
  static String? _engineModel;

  /// Gewähltes Erkennungsmodell: 'latin' (Standard) oder 'multilingual'.
  static String ocrModel = 'latin';

  /// Prüft, ob ein Basismodell installiert ist (für UI-Entscheidungen).
  static Future<bool> hasModels() => OcrModelManager.hasBaseModels();

  Future<OcrEngine> _ensureEngine() async {
    if (_engine != null && _engineModel == ocrModel) return _engine!;
    if (_engine != null) {
      // Modellwechsel: alte Engine sauber freigeben.
      try {
        await _engine!.dispose();
      } catch (_) {}
      _engine = null;
    }

    final detPath = await OcrModelManager.requireFile('det.onnx');

    // Gewähltes Modell; fehlt es, auf das andere installierte zurückfallen.
    var model = ocrModel;
    String? recPath;
    String? dictPath;
    if (model == 'latin') {
      recPath = await OcrModelManager.filePath('latin_rec.onnx');
      dictPath = await OcrModelManager.filePath('latin_ppocr_keys_utf8.txt');
    }
    if (recPath == null || dictPath == null) {
      recPath = await OcrModelManager.filePath('rec.onnx');
      dictPath = await OcrModelManager.filePath('ppocr_keys_v5_utf8.txt');
      if (recPath != null && dictPath != null) model = 'multilingual';
    }
    if (recPath == null || dictPath == null) {
      recPath = await OcrModelManager.filePath('latin_rec.onnx');
      dictPath = await OcrModelManager.filePath('latin_ppocr_keys_utf8.txt');
      if (recPath != null && dictPath != null) model = 'latin';
    }
    if (recPath == null || dictPath == null) {
      throw const OcrModelMissingException('rec.onnx / latin_rec.onnx');
    }

    final engine = PaddleOcrEngine(
      detPath: detPath,
      recPath: recPath,
      dictPath: dictPath,
    );
    _engine = engine;
    _engineModel = model;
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

  /// Erkannte Zeilen mit Position der letzten OCR (für die Layout-Auswertung).
  static List<LayoutLine> lastLines = const [];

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
  Future<String> recognizeText(String imagePath,
      {bool cleanReceipt = true}) async {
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
      if (cleanReceipt && result.score < 0.8 && sw.elapsedMilliseconds < 12000) {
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
      lastLines = [
        for (final l in result.lines)
          if (l.bbox != null)
            LayoutLine(
              l.text,
              left: l.bbox!.left,
              top: l.bbox!.top,
              right: l.bbox!.right,
              bottom: l.bbox!.bottom,
              confidence: l.confidence,
            ),
      ];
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
  Future<String> recognizeRegion(String sourcePath, Rect region,
      {bool cleanReceipt = true}) async {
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
      return await recognizeText(outPath, cleanReceipt: cleanReceipt);
    } catch (_) {
      return await recognizeText(sourcePath, cleanReceipt: cleanReceipt);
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
      {String languageCode = 'de', bool documentMode = false}) async {
    await _ensureDataLoaded();
    final extractor = EntityExtractorRegex(
      stores: _stores,
      manufacturers: _manufacturers,
    );
    final extraction = extractor.extract(text, documentMode: documentMode);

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
