import 'dart:math' as math;

/// Eine Textzeile mit Position (aus der OCR) – unabhängig von der Engine,
/// damit die Datei auch im Web-Build kompiliert.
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

/// Paart Produktnamen und Preise über die räumliche Anordnung der Textzeilen
/// (zusätzlich zur reinen Text-Auswertung).
///
/// Idee: Zeilen mit ähnlicher y-Position bilden ein „Band" (eine Tabellenzeile).
/// Innerhalb eines Bands ist der Preis der Betrag am weitesten rechts, der Name
/// der Text links davon. Damit lassen sich mehrspaltige Rechnungen sauber
/// zuordnen:  `SIGN Wallet Cover …   |   24.90`
class LayoutProductExtractor {
  LayoutProductExtractor._();

  static final RegExp _priceEnd = RegExp(r'(\d{1,6}[.,]\d{2})\s*[€$]?\s*$');
  static final RegExp _letters = RegExp(r'[A-Za-zÀ-ÿ]{3,}');

  static List<Map<String, String>> extract(List<LayoutLine> lines) {
    if (lines.isEmpty) return const [];

    final sorted = List<LayoutLine>.from(lines)
      ..sort((a, b) => a.top.compareTo(b.top));

    // Zeilen zu Bändern gruppieren (vertikale Überlappung/Nähe).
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

      // Preis: rechteste Zeile, die mit einem Betrag endet.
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

      // Name: alles links vom Preis (inkl. Text vor dem Betrag in der Preiszeile).
      final nameParts = <String>[];
      for (final l in band) {
        var t = l.text.trim();
        if (identical(l, priceLine)) {
          t = t.substring(0, priceMatch.start).trim();
        } else if (l.left >= priceLine.left) {
          continue; // rechts vom Preis → ignorieren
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
