import 'dart:math' as math;

/// A text line with position (from the OCR) – independent of the engine,
/// so the file also compiles in the web build.
class LayoutLine {
  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double? confidence;

  const LayoutLine(
    this.text, {
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.confidence,
  });

  double get height => bottom - top;
  double get centerY => (top + bottom) / 2;
}

/// Pairs product names and prices via the spatial arrangement of text lines
/// (in addition to pure text evaluation).
///
/// Idea: lines with a similar y-position form a "band" (a table row).
/// Within a band the price is the amount farthest to the right, the name
/// is the text to its left. This allows multi-column invoices to be
/// matched cleanly:  `SIGN Wallet Cover …   |   24.90`
class LayoutProductExtractor {
  LayoutProductExtractor._();

  static final RegExp _priceEnd = RegExp(r'(\d{1,6}[.,]\d{2})\s*[€$]?\s*$');
  static final RegExp _letters = RegExp(r'[A-Za-zÀ-ÿ]{3,}');

  static List<Map<String, String>> extract(List<LayoutLine> lines) {
    if (lines.isEmpty) return const [];

    final sorted = List<LayoutLine>.from(lines)
      ..sort((a, b) => a.top.compareTo(b.top));

    // Group lines into bands (vertical overlap/proximity).
    final bands = <List<LayoutLine>>[];
    for (final line in sorted) {
      if (bands.isNotEmpty) {
        final band = bands.last;
        final bandCenter = band
                .map((l) => l.centerY)
                .reduce((a, b) => a + b) /
            band.length;
        final tolerance = math.max(line.height, band.first.height) * 0.6;
        if ((line.centerY - bandCenter).abs() <= tolerance) {
          band.add(line);
          continue;
        }
      }
      bands.add([line]);
    }

    final results = <Map<String, String>>[];
    final seen = <String>{};

    for (final band in bands) {
      band.sort((a, b) => a.left.compareTo(b.left));

      // Price: rightmost line that ends with an amount.
      LayoutLine? priceLine;
      RegExpMatch? priceMatch;
      for (final l in band.reversed) {
        final m = _priceEnd.firstMatch(l.text.trim());
        if (m != null) {
          priceLine = l;
          priceMatch = m;
          break;
        }
      }
      if (priceLine == null || priceMatch == null) continue;

      // Name: everything to the left of the price (incl. text before the amount in the price line).
      final nameParts = <String>[];
      for (final l in band) {
        var t = l.text.trim();
        if (identical(l, priceLine)) {
          t = t.substring(0, priceMatch.start).trim();
        } else if (l.left >= priceLine.left) {
          continue; // right of the price → ignore
        }
        if (t.isNotEmpty) nameParts.add(t);
      }
      final name = nameParts.join(' ').trim();
      if (name.length < 3) continue;
      if (!_letters.hasMatch(name)) continue;

      final price = priceMatch.group(1)!.replaceAll(',', '.');
      final key = '${name.toLowerCase()}|$price';
      if (!seen.add(key)) continue;
      results.add({'name': name, 'preis': price});
    }

    return results;
  }
}
