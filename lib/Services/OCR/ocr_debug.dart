import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// Schreibt OCR-Zwischenergebnisse ausschließlich in Debug-Builds nach
/// `<App-Dokumente>/ocr_debug/<Zeitstempel>/` (Bilder als PNG, Rohtext,
/// Scores, Dauer). Im Release-Build ist [enabled] false und es wird nichts
/// geschrieben.
class OcrDebugSession {
  OcrDebugSession._(this.directory);

  final Directory directory;

  /// Zuletzt erstellte Debug-Session (für spätere Log-Einträge).
  static OcrDebugSession? last;

  static bool get enabled => kDebugMode;

  static Future<OcrDebugSession?> create() async {
    if (!enabled) return null;
    try {
      final appDir = await getApplicationDocumentsDirectory();
      final ts = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-');
      final dir = Directory(path.join(appDir.path, 'ocr_debug', ts));
      await dir.create(recursive: true);
      final session = OcrDebugSession._(dir);
      last = session;
      return session;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveBytes(String label, List<int> bytes, {String ext = 'png'}) async {
    try {
      final safe = label.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');
      await File(path.join(directory.path, '$safe.$ext')).writeAsBytes(bytes);
    } catch (_) {}
  }

  Future<void> saveImage(String label, img.Image image) async {
    try {
      await saveBytes(label, img.encodePng(image));
    } catch (_) {}
  }

  Future<void> log(String message) async {
    try {
      final file = File(path.join(directory.path, 'log.txt'));
      final stamp = DateTime.now().toIso8601String();
      await file.writeAsString('[$stamp] $message\n',
          mode: FileMode.append);
    } catch (_) {}
  }

  Future<void> logVariant({
    required String variant,
    required String psm,
    required String language,
    required int durationMs,
    required double score,
    required String text,
  }) async {
    await log('variant=$variant psm=$psm lang=$language '
        'duration=${durationMs}ms score=${score.toStringAsFixed(3)} '
        'chars=${text.length}');
    try {
      final safe = '${variant}_psm${psm}_${language.replaceAll('+', '_')}';
      await File(path.join(directory.path, '${safe}_text.txt'))
          .writeAsString(text);
    } catch (_) {}
  }

  /// Loggt detaillierte OCR-Qualitätsinformationen für Diagnosezwecke.
  Future<void> logQualityMetrics({
    required double rawScore,
    required int lineCount,
    required double avgConfidence,
    required int plausibleTokenCount,
    required int implausibleTokenCount,
  }) async {
    await log('quality_metrics='
        'rawScore=${rawScore.toStringAsFixed(3)},'
        'lineCount=$lineCount,'
        'avgConf=${avgConfidence.toStringAsFixed(2)},'
        'plausible=$plausibleTokenCount,'
        'implausible=$implausibleTokenCount');
  }

  /// Loggt erkannte Entitäten aus der Extraktion.
  Future<void> logExtractionResults({
    required String merchant,
    required String date,
    required String total,
    required String manufacturer,
    required int productCount,
    required int warrantyMonths,
    required String serial,
  }) async {
    await log('extraction_results='
        'merchant=$merchant,'
        'date=$date,'
        'total=$total,'
        'manufacturer=$manufacturer,'
        'products=$productCount,'
        'warranty=$warrantyMonths,'
        'serial=$serial');
  }
}
