// Web stub for OcrService (OCR not available on web).
// WICHTIG: Diese Datei muss unter lib/Services/OCR/ocr_service_web.dart liegen,
// damit der bedingte Import in add_screen.dart greift:
//   import '…/OCR/ocr_service.dart'
//       if (dart.library.html) '…/OCR/ocr_service_web.dart';
import 'package:flutter/material.dart' show Rect;
import 'layout_product_extractor.dart';
import 'ocr_spellchecker.dart';

class OcrService {
  OcrService._();
  static final OcrService instance = OcrService._();

  /// Nur Debug-Builds: Pfad des letzten OCR-Diagnose-Exports.
  static String? lastDebugDir;

  /// Gewähltes Erkennungsmodell ('latin' | 'multilingual') – Web: Stub.
  static String ocrModel = 'latin';

  /// Konfidenz pro erkannter Zeile der letzten OCR (Web: leer).
  static Map<String, double> lastLineConfidence = const {};

  /// Erkannte Zeilen mit Position (Web: leer).
  static List<LayoutLine> lastLines = const [];

  Future<String> recognizeText(String imagePath,
          {bool cleanReceipt = true}) async =>
      '';
  Future<String> recognizeRegion(String sourcePath, Rect region,
          {bool cleanReceipt = true}) async =>
      '';

  static Future<Map<String, String>> parseFields(
    String text, {
    String languageCode = 'de',
    bool documentMode = false,
  }) async =>
      {
        'name': '',
        'woGekauft': '',
        'preis': '',
        'hersteller': '',
        'kaufDatum': '',
        'kategorie': '',
        'garantieMonate': '',
        'seriennummer': '',
        'qualitaet': '',
      };

  static Future<List<Map<String, String>>> extractCandidates(
          String text) async =>
      [];

  /// Marken-/Händlernamen für die Rechtschreibprüfung (Web: leer).
  static Future<Set<String>> protectedBrandWords() async => <String>{};

  /// Debug-Export der Spellcheck-Korrekturen (Web: no-op).
  static Future<void> logSpellcheckCorrections(
      Iterable<SpellcheckSegment> segments) async {}

  Future<void> warmUp() async {}

  static Future<bool> hasModels() async => false;

  Future<void> dispose() async {}
}
