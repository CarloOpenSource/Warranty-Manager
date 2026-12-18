import 'dart:typed_data';

import 'package:flutter/material.dart' show Offset, Rect;
import 'package:flutter_paddle_ocr_v5/flutter_paddle_ocr_v5.dart' as paddle;

/// Eine erkannte Textzeile mit optionaler Position und Konfidenz.
class OcrLine {
  final String text;
  final Rect? bbox;
  final double? confidence; // 0..100

  const OcrLine(this.text, {this.bbox, this.confidence});
}

/// Ergebnis einer OCR-Erkennung inkl. Qualitäts-Score (0..1).
class OcrResult {
  final String text;
  final List<OcrLine> lines;
  final double score;

  const OcrResult({required this.text, required this.lines, required this.score});

  bool get isEmpty => text.trim().isEmpty;
}

/// Austauschbare OCR-Engine.
abstract class OcrEngine {
  Future<OcrResult> recognize(Uint8List imageBytes);
}

/// PaddleOCR-Implementierung (PP-OCRv5, ONNX Runtime, vollständig offline).
class PaddleOcrEngine implements OcrEngine {
  PaddleOcrEngine({
    required this.detPath,
    required this.recPath,
    required this.dictPath,
    this.maxSideLen = 2400,
  });

  final String detPath;
  final String recPath;
  final String dictPath;
  final int maxSideLen;

  paddle.PaddleOcr? _ocr;

  Future<paddle.PaddleOcr> _ensureEngine() async {
    if (_ocr != null) return _ocr!;
    final engine = await paddle.PaddleOcr.create(
      source: paddle.ModelSource.filePaths(
        det: detPath,
        rec: recPath,
        dict: dictPath,
      ),
      cpuThreadNum: 4,
      // PP-OCRv5 mobile: Optimierte Werte für bessere Erkennungsqualität.
      // detDbThresh: Detektions-Schwelle (0.2–0.3, niedriger = mehr False Positives)
      detDbThresh: 0.25,
      // detDbBoxThresh: Box-Bestimmungs-Schwelle (0.5–0.7, niedriger = größere Boxen)
      detDbBoxThresh: 0.55,
      // detDbUnclipRatio: Box-Ausdehnungs-Verhältnis (1.0–2.0)
      detDbUnclipRatio: 1.6,
    );
    _ocr = engine;
    return engine;
  }

  @override
  Future<OcrResult> recognize(Uint8List imageBytes) async {
    final engine = await _ensureEngine();
    final raw = await engine.recognize(
      imageBytes,
      maxSideLen: maxSideLen,
      runDetection: true,
      runClassification: false,
      runRecognition: true,
    );

    // In Lesereihenfolge bringen (oben → unten, links → rechts).
    final sorted = List<paddle.OcrResult>.from(raw)
      ..sort((a, b) {
        final ay = a.points.isEmpty ? 0.0 : a.points.first.dy;
        final by = b.points.isEmpty ? 0.0 : b.points.first.dy;
        if ((ay - by).abs() > 10) return ay.compareTo(by);
        final ax = a.points.isEmpty ? 0.0 : a.points.first.dx;
        final bx = b.points.isEmpty ? 0.0 : b.points.first.dx;
        return ax.compareTo(bx);
      });

    final lines = <OcrLine>[];
    for (final r in sorted) {
      if (r.text.trim().isEmpty) continue;
      lines.add(OcrLine(
        r.text.trim(),
        bbox: _bboxOf(r.points),
        confidence: r.confidence * 100.0,
      ));
    }

    final text = lines.map((l) => l.text).join('\n');
    return OcrResult(text: text, lines: lines, score: scoreOcrText(text, lines));
  }

  static Rect? _bboxOf(List<Offset> points) {
    if (points.isEmpty) return null;
    var left = points.first.dx, right = points.first.dx;
    var top = points.first.dy, bottom = points.first.dy;
    for (final p in points) {
      if (p.dx < left) left = p.dx;
      if (p.dx > right) right = p.dx;
      if (p.dy < top) top = p.dy;
      if (p.dy > bottom) bottom = p.dy;
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  Future<void> dispose() async {
    await _ocr?.dispose();
    _ocr = null;
  }
}

/// Qualitäts-Score (0..1): Wortkonfidenz, Plausibilität der Tokens und
/// inhaltliche Signale (Datum, Betrag, Summen-/Händler-Schlüsselwörter).
double scoreOcrText(String text, List<OcrLine> lines) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 0;

  final tokens = trimmed.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
  if (tokens.isEmpty) return 0;

  final plausible = tokens.where((t) {
    final hasLetter = RegExp(r'[A-Za-zÀ-ÿ]').hasMatch(t);
    final hasAlnum = RegExp(r'[A-Za-zÀ-ÿ0-9]').hasMatch(t);
    return hasAlnum && (hasLetter || RegExp(r'^\d+[.,]?\d*$').hasMatch(t));
  }).length;
  final plausibility = plausible / tokens.length;

  final confs = lines.map((l) => l.confidence).whereType<double>().toList();
  final confidence = confs.isEmpty
      ? 0.5
      : (confs.reduce((a, b) => a + b) / confs.length) / 100.0;

  final lower = trimmed.toLowerCase();
  var signals = 0;
  if (RegExp(r'\d{1,2}[./-]\d{1,2}[./-]\d{2,4}').hasMatch(trimmed)) signals++;
  if (RegExp(r'\d+[.,]\d{2}').hasMatch(trimmed)) signals++;
  if (RegExp(r'total|summe|gesamt|amount|importe|à payer|a pagar')
      .hasMatch(lower)) {
    signals++;
  }
  if (lower.contains('€') || lower.contains('chf') || lower.contains('eur')) {
    signals++;
  }
  // Erweiterte Signal-Erkennung
  if (RegExp(r'[0-9]{1,3}(?:[.,][0-9]{2,3})?').hasMatch(trimmed)) signals++;
  if (RegExp(r'(name|produkt|produktname|bezeichnung|description)').hasMatch(trimmed)) signals++;
  if (RegExp(r'(garantie|garant|warranty|garantía)').hasMatch(lower)) signals++;
  if (RegExp(r'(seriennummer|serial|modell)').hasMatch(lower)) signals++;
  final signalScore = (signals / 6).clamp(0.0, 1.0);

  final lengthScore = (trimmed.length / 200).clamp(0.0, 1.0);

  return (0.35 * confidence +
          0.25 * plausibility +
          0.20 * signalScore +
          0.20 * lengthScore)
      .clamp(0.0, 1.0);
}
