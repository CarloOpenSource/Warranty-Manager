/// Regelbasierte Entitätserkennung für OCR-Texte – vollständig offline,
/// ohne ML-Modelle oder Telemetrie.
///
/// Erkennt Datum, Betrag, Händler (gegen die lokale Händlerliste) und
/// Hersteller (gegen die lokale Markenliste).
class EntityExtractorRegex {
  final List<Map<String, dynamic>> stores;
  final List<String> manufacturers;

  const EntityExtractorRegex({
    this.stores = const [],
    this.manufacturers = const [],
  });

  static final RegExp _dateDmy = RegExp(r'(\d{1,2})[./-](\d{1,2})[./-](\d{2,4})');
  static final RegExp _dateIso = RegExp(r'(\d{4})-(\d{2})-(\d{2})');
  static final RegExp _amount = RegExp(r'(\d{1,6}[.,]\d{2})');
  static final RegExp _amountWithCurrency =
      RegExp(r'(?:€|CHF|\$|EUR|USD)\s*(\d{1,6}[.,]\d{2})|(\d{1,6}[.,]\d{2})\s*(?:€|CHF|EUR|\$|USD)',
          caseSensitive: false);

  /// Sucht ein Datum. Bevorzugt Zeilen mit explizitem Datums-/Kauf-Hinweis,
  /// sonst das erste gültige Datum (TT.MM.JJJJ oder JJJJ-MM-TT).
  String? extractDate(String text) {
    String? fallback;
    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final lower = line.toLowerCase();
      final isDateLine = lower.contains('datum') ||
          lower.contains('date') ||
          lower.contains('kauf') ||
          lower.contains('bought') ||
          lower.contains('purchase') ||
          lower.contains('fecha') ||
          lower.contains('achat');

      final iso = _dateIso.firstMatch(line);
      if (iso != null) {
        final y = iso.group(1)!;
        final m = iso.group(2)!;
        final d = iso.group(3)!;
        final candidate = '$d.$m.$y';
        if (isDateLine) return candidate;
        fallback ??= candidate;
        continue;
      }

      final m = _dateDmy.firstMatch(line);
      if (m != null) {
        final d = m.group(1)!.padLeft(2, '0');
        final mo = m.group(2)!.padLeft(2, '0');
        var y = m.group(3)!;
        if (y.length == 2) y = '20$y';
        final candidate = '$d.$mo.$y';
        if (isDateLine) return candidate;
        fallback ??= candidate;
      }
    }
    return fallback;
  }

  /// Sucht den Betrag. Bevorzugt Beträge mit Währungssymbol, sonst den
  /// größten Dezimalwert (üblicherweise die Endsumme auf Belegen).
  String? extractAmount(String text) {
    final withCurrency = <String>[];
    for (final m in _amountWithCurrency.allMatches(text)) {
      final v = (m.group(1) ?? m.group(2))!;
      withCurrency.add(v.replaceAll(',', '.'));
    }
    if (withCurrency.isNotEmpty) {
      return _largest(withCurrency);
    }

    final all = <String>[];
    for (final m in _amount.allMatches(text)) {
      all.add(m.group(1)!.replaceAll(',', '.'));
    }
    return all.isEmpty ? null : _largest(all);
  }

  static String _largest(List<String> values) {
    double best = -1;
    String bestStr = values.last;
    for (final p in values) {
      final v = double.tryParse(p) ?? -1;
      if (v >= best) {
        best = v;
        bestStr = p;
      }
    }
    return bestStr;
  }

  /// Erkennt den Händler. Nur die obersten Zeilen werden geprüft, da der
  /// Händlername auf Belegen immer im Kopf steht (verhindert Treffer aus
  /// dem Fließtext, z. B. „Total" in der Summenzeile).
  String? extractMerchant(String text) {
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .take(8)
        .join(' ')
        .toLowerCase();
    if (lines.isEmpty) return null;

    // Längste Variante zuerst prüfen (z. B. „media markt" vor „markt").
    final matches = <MapEntry<String, String>>[];
    for (final store in stores) {
      final name = store['name'] as String? ?? '';
      final variants = (store['variants'] as List?)?.cast<String>() ?? const [];
      for (final v in variants) {
        final variant = v.toLowerCase().trim();
        if (variant.isEmpty) continue;
        if (_containsWord(lines, variant)) {
          matches.add(MapEntry(name, variant));
        }
      }
    }
    if (matches.isEmpty) return null;
    matches.sort((a, b) => b.value.length.compareTo(a.value.length));
    return matches.first.key;
  }

  /// Erkennt einen bekannten Hersteller (Marke) im Text.
  String? extractManufacturer(String text) {
    for (final man in manufacturers) {
      final m = man.toLowerCase().trim();
      if (m.isEmpty) continue;
      // Sehr kurze Marken (z. B. „LG") nur in exakter Großschreibung suchen.
      final RegExp re;
      if (m.length <= 2) {
        re = RegExp(
            '(^|[^A-Za-z])(${RegExp.escape(man.toUpperCase())})([^A-Za-z]|\$)');
      } else {
        re = RegExp(
            '(^|[^a-z0-9äöüéèàçñ])(${RegExp.escape(m)})([^a-z0-9äöüéèàçñ]|\$)',
            caseSensitive: false);
      }
      final match = re.firstMatch(text);
      if (match != null) {
        // Originalschreibweise aus dem Text zurückgeben (z. B. „Samsung").
        return match.group(2);
      }
    }
    return null;
  }

  /// Wortgrenzen-Match ohne Lookbehind (web-kompatibel).
  static bool _containsWord(String haystack, String needle) {
    final pattern =
        RegExp('(^|[^a-z0-9äöüéèàçñ])${RegExp.escape(needle)}([^a-z0-9äöüéèàçñ]|\$)');
    return pattern.hasMatch(haystack);
  }
}
