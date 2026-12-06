import 'package:flutter/material.dart' show Rect;
import 'package:flutter_tesseract_ocr/flutter_tesseract_ocr.dart';

/// Eine erkannte Textzeile mit optionaler Position und Konfidenz.
class OcrLine {
  final String text;
  final Rect? bbox;
  final double? confidence; // 0..100 (Tesseract x_wconf)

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
  Future<OcrResult> recognize(
    String imagePath, {
    required String language,
    required String psm,
  });
}

/// Tesseract-Implementierung über `flutter_tesseract_ocr`.
/// Nutzt hOCR für Wort-Konfidenzen und Bounding-Boxen.
class TesseractOcrEngine implements OcrEngine {
  const TesseractOcrEngine();

  static const Map<String, String> _baseArgs = {
    'preserve_interword_spaces': '1',
    'user_defined_dpi': '300',
  };

  @override
  Future<OcrResult> recognize(
    String imagePath, {
    required String language,
    required String psm,
  }) async {
    final args = <String, String>{..._baseArgs, 'psm': psm};

    // hOCR liefert Text + BBox + Konfidenz in einem Aufruf.
    try {
      final hocr = await FlutterTesseractOcr.extractHocr(
        imagePath,
        language: language,
        args: args,
      );
      final parsed = parseHocr(hocr);
      if (!parsed.isEmpty) {
        return OcrResult(
          text: parsed.text,
          lines: parsed.lines,
          score: scoreOcrText(parsed.text, parsed.lines),
        );
      }
    } catch (_) {
      // Fallback unten.
    }

    final text = await FlutterTesseractOcr.extractText(
      imagePath,
      language: language,
      args: args,
    );
    return OcrResult(
      text: text,
      lines: const [],
      score: scoreOcrText(text, const []),
    );
  }

  /// Parst Tesseracts hOCR: Zeilen (`ocr_line`) mit BBox, Wörter
  /// (`ocrx_word`) mit BBox und `x_wconf`.
  static HocrParse parseHocr(String hocr) {
    final lines = <OcrLine>[];
    final lineStarts =
        RegExp(r"<span class='ocr_line'").allMatches(hocr).toList();
    for (var i = 0; i < lineStarts.length; i++) {
      final start = lineStarts[i].start;
      final end = i + 1 < lineStarts.length
          ? lineStarts[i + 1].start
          : hocr.length;
      final segment = hocr.substring(start, end);
      final lineTag = segment.substring(0, segment.indexOf('>') + 1);
      final title = RegExp(r'''title=['"]([^'"]*)['"]''').firstMatch(lineTag)?.group(1);
      Rect? bbox;
      if (title != null) {
        final b = RegExp(r'bbox (\d+) (\d+) (\d+) (\d+)').firstMatch(title);
        if (b != null) {
          bbox = Rect.fromLTRB(
            double.parse(b.group(1)!),
            double.parse(b.group(2)!),
            double.parse(b.group(3)!),
            double.parse(b.group(4)!),
          );
        }
      }

      final wordMatches = RegExp(
              r'''<span class='ocrx_word'[^>]*title=['"]([^'"]*)['"][^>]*>(.*?)</span>''',
              dotAll: true)
          .allMatches(segment);
      final words = <String>[];
      final confs = <double>[];
      for (final w in wordMatches) {
        final wTitle = w.group(1) ?? '';
        final conf = RegExp(r'x_wconf (\d+)').firstMatch(wTitle);
        if (conf != null) confs.add(double.parse(conf.group(1)!));
        final wordText =
            (w.group(2) ?? '').replaceAll(RegExp(r'<[^>]+>'), '').trim();
        if (wordText.isNotEmpty) words.add(wordText);
      }

      final lineText = words.isNotEmpty
          ? words.join(' ')
          : segment
              .substring(lineTag.length)
              .replaceAll(RegExp(r'<[^>]+>'), ' ')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
      if (lineText.isEmpty) continue;

      lines.add(OcrLine(
        lineText,
        bbox: bbox,
        confidence: confs.isEmpty
            ? null
            : confs.reduce((a, b) => a + b) / confs.length,
      ));
    }

    return HocrParse(
      text: lines.map((l) => l.text).join('\n'),
      lines: lines,
    );
  }
}

class HocrParse {
  final String text;
  final List<OcrLine> lines;
  const HocrParse({required this.text, required this.lines});
  bool get isEmpty => text.trim().isEmpty;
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
  final signalScore = (signals / 4).clamp(0.0, 1.0);

  final lengthScore = (trimmed.length / 200).clamp(0.0, 1.0);

  return (0.40 * confidence +
          0.30 * plausibility +
          0.20 * signalScore +
          0.10 * lengthScore)
      .clamp(0.0, 1.0);
}
