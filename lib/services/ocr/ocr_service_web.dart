// Web stub for OcrService (OCR not available on web).
// IMPORTANT: This file must be located at lib/services/ocr/ocr_service_web.dart,
// so that the conditional import in add_screen.dart takes effect:
//   import '…/OCR/ocr_service.dart'
//       if (dart.library.html) '…/OCR/ocr_service_web.dart';
import 'package:flutter/material.dart' show Rect;
import 'layout_product_extractor.dart';
import 'ocr_spellchecker.dart';

class OcrService {
  OcrService._();
  static final OcrService instance = OcrService._();

  /// Debug builds only: path of the last OCR diagnostics export.
  static String? lastDebugDir;

  /// Selected recognition model ('latin' | 'multilingual') – web: stub.
  static String ocrModel = 'latin';

  /// Confidence per detected line of the last OCR (web: empty).
  static Map<String, double> lastLineConfidence = const {};

  /// Detected lines with position (web: empty).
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

  /// Brand/dealer names for the spellchecker (web: empty).
  static Future<Set<String>> protectedBrandWords() async => <String>{};

  /// Debug export of the spellcheck corrections (web: no-op).
  static Future<void> logSpellcheckCorrections(
      Iterable<SpellcheckSegment> segments) async {}

  Future<void> warmUp() async {}

  static Future<bool> hasModels() async => false;

  Future<void> dispose() async {}
}
