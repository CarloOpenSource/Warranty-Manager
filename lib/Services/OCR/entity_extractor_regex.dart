/// Regelbasierte Entitätserkennung für OCR-Texte – vollständig offline,
/// ohne ML-Modelle oder Telemetrie.
///
/// Erkennt Datum, Betrag, Händler (gegen die lokale Händlerliste) und
/// Hersteller (gegen die lokale Markenliste). Typische OCR-Verwechslungen
/// (O statt 0, l statt 1 …) werden beim Vergleich toleriert.
class EntityExtractorRegex {
  final List<Map<String, dynamic>> stores;
  final List<String> manufacturers;

  const EntityExtractorRegex({
    this.stores = const [],
    this.manufacturers = const [],
  });

  static final RegExp _dateDmy = RegExp(r'(\d{1,2})[./-](\d{1,2})[./-](\d{2,4})');
  static final RegExp _dateIso = RegExp(r'(\d{4})-(\d{2})-(\d{2})');
  static final RegExp _dateLoose =
      RegExp(r'[0-9OolISBZG]{1,2}[./-][0-9OolISBZG]{1,2}[./-][0-9OolISBZG]{2,4}');
  static final RegExp _amount = RegExp(r'(\d{1,6}[.,]\d{2})');
  static final RegExp _amountWithCurrency =
      RegExp(r'(?:€|CHF|\$|EUR|USD)\s*(\d{1,6}[.,]\d{2})|(\d{1,6}[.,]\d{2})\s*(?:€|CHF|EUR|\$|USD)',
          caseSensitive: false);

  /// Zeichen, die OCR typischerweise verwechselt (Ziffer → Buchstabe).
  static const Map<String, String> _ocrConfusions = {
    '0': 'o',
    '1': 'l',
    '2': 'z',
    '3': 'e',
    '4': 'a',
    '5': 's',
    '6': 'g',
    '7': 't',
    '8': 'b',
    '9': 'g',
  };

  /// Normalisiert OCR-Verwechslungen nur für den Vergleich (nie für Anzeige).
  static String _normalizeOcr(String s) {
    final lower = s.toLowerCase();
    final sb = StringBuffer();
    for (final ch in lower.split('')) {
      sb.write(_ocrConfusions[ch] ?? ch);
    }
    return sb.toString();
  }

  /// Sucht ein Datum. Bevorzugt Zeilen mit explizitem Datums-/Kauf-Hinweis,
  /// sonst das erste gültige Datum (TT.MM.JJJJ oder JJJJ-MM-TT). OCR-Fehler
  /// wie „O5.l2.2026" werden korrigiert.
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

      final candidate = _findDateInLine(line);
      if (candidate != null) {
        if (isDateLine) return candidate;
        fallback ??= candidate;
      }
    }
    return fallback;
  }

  static String? _findDateInLine(String line) {
    final iso = _dateIso.firstMatch(line);
    if (iso != null) {
      return '${iso.group(3)}.${iso.group(2)}.${iso.group(1)}';
    }
    final m = _dateDmy.firstMatch(line);
    if (m != null) {
      return _formatDate(m.group(1)!, m.group(2)!, m.group(3)!);
    }
    // Zweiter Versuch mit OCR-Korrektur (O→0, l→1 …).
    final loose = _dateLoose.firstMatch(line);
    if (loose != null) {
      final fixed = loose
          .group(0)!
          .replaceAll(RegExp('[Oo]'), '0')
          .replaceAll(RegExp('[lI]'), '1')
          .replaceAll('S', '5')
          .replaceAll('B', '8')
          .replaceAll('Z', '2')
          .replaceAll('G', '6');
      final m2 = _dateDmy.firstMatch(fixed);
      if (m2 != null) {
        final d = int.tryParse(m2.group(1)!) ?? 0;
        final mo = int.tryParse(m2.group(2)!) ?? 0;
        if (d >= 1 && d <= 31 && mo >= 1 && mo <= 12) {
          return _formatDate(m2.group(1)!, m2.group(2)!, m2.group(3)!);
        }
      }
    }
    return null;
  }

  static String _formatDate(String d, String mo, String y) {
    final dd = d.padLeft(2, '0');
    final mm = mo.padLeft(2, '0');
    final yy = y.length == 2 ? '20$y' : y;
    return '$dd.$mm.$yy';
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
    final head = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .take(8)
        .join(' ')
        .toLowerCase();
    if (head.isEmpty) return null;

    // 1) Exakter/Wortgrenzen-Treffer, längste Variante zuerst.
    final exact = <MapEntry<String, String>>[];
    final fuzzy = <MapEntry<String, String>>[];
    for (final store in stores) {
      final name = store['name'] as String? ?? '';
      final variants = (store['variants'] as List?)?.cast<String>() ?? const [];
      for (final v in variants) {
        final variant = v.toLowerCase().trim();
        if (variant.isEmpty) continue;
        if (_containsWord(head, variant)) {
          exact.add(MapEntry(name, variant));
        } else if (variant.length >= 5 && _fuzzyContains(head, variant, 1)) {
          fuzzy.add(MapEntry(name, variant));
        }
      }
    }
    final matches = exact.isNotEmpty ? exact : fuzzy;
    if (matches.isEmpty) return null;
    matches.sort((a, b) => b.value.length.compareTo(a.value.length));
    return matches.first.key;
  }

  /// Erkennt einen bekannten Hersteller (Marke) im Text.
  String? extractManufacturer(String text) {
    final normalizedText = _normalizeOcr(text);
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
      // Toleranter Vergleich mit OCR-Verwechslungen (nur längere Marken).
      if (m.length >= 4 && _containsWord(normalizedText, _normalizeOcr(m))) {
        for (final line in text.split(RegExp(r'\r?\n'))) {
          final idx = _normalizeOcr(line).indexOf(_normalizeOcr(m));
          if (idx >= 0 && idx + m.length <= line.length) {
            return line.substring(idx, idx + m.length);
          }
        }
        return man[0].toUpperCase() + man.substring(1);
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

  /// Toleranter Wortvergleich: erlaubt bis zu [maxDistance] Zeichenfehler.
  /// Nur für kurze Kopfzeilen gedacht (Performance).
  static bool _fuzzyContains(String haystack, String needle, int maxDistance) {
    final words = haystack.split(RegExp(r'\s+'));
    for (final w in words) {
      if ((w.length - needle.length).abs() > maxDistance) continue;
      if (_boundedLevenshtein(w, needle, maxDistance) <= maxDistance) {
        return true;
      }
    }
    return false;
  }

  static int _boundedLevenshtein(String a, String b, int maxDistance) {
    if ((a.length - b.length).abs() > maxDistance) return maxDistance + 1;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 0; i < a.length; i++) {
      final curr = List<int>.filled(b.length + 1, 0);
      curr[0] = i + 1;
      var rowMin = curr[0];
      for (var j = 0; j < b.length; j++) {
        final cost = a[i] == b[j] ? 0 : 1;
        curr[j + 1] = [
          prev[j + 1] + 1,
          curr[j] + 1,
          prev[j] + cost
        ].reduce((x, y) => x < y ? x : y);
        if (curr[j + 1] < rowMin) rowMin = curr[j + 1];
      }
      if (rowMin > maxDistance) return maxDistance + 1;
      prev = curr;
    }
    return prev[b.length];
  }
}
