// Web stub for OcrService (OCR not available on web).
// WICHTIG: Diese Datei muss unter lib/Services/OCR/ocr_service_web.dart liegen,
// damit der bedingte Import in add_screen.dart greift:
//   import '…/OCR/ocr_service.dart'
//       if (dart.library.html) '…/OCR/ocr_service_web.dart';
import 'package:flutter/material.dart' show Rect;

class OcrService {
  OcrService._();
  static final OcrService instance = OcrService._();

  Future<String> prepareImage(String sourcePath) async => sourcePath;
  Future<String> recognizeText(String imagePath) async => '';
  Future<String> recognizeRegion(String sourcePath, Rect region) async => '';

  static Future<Map<String, String>> parseFields(
    String text, {
    String languageCode = 'de',
  }) async =>
      {
        'name': '',
        'woGekauft': '',
        'preis': '',
        'hersteller': '',
        'kaufDatum': '',
        'kategorie': '',
      };

  static List<Map<String, String>> extractCandidates(String text) => [];

  static Future<bool> isEntityModelReady(String languageCode) async => false;

  void dispose() {}
}