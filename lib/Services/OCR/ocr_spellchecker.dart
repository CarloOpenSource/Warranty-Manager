import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;

/// Ergebnis einer Token-Korrektur (auch für Tests/Diagnose).
class SpellcheckCorrection {
  final String original;
  final String corrected;
  final String reason; // unchanged | visual | fuzzy | ambiguous

  const SpellcheckCorrection(this.original, this.corrected, this.reason);

  bool get changed => original != corrected;
}

class _Hit {
  final String word;
  final int frequency;
  final int distance;
  const _Hit(this.word, this.frequency, this.distance);
}

class _LanguageIndex {
  final Map<String, int> words;
  final Map<int, List<String>> byLength = {};

  _LanguageIndex(this.words) {
    for (final w in words.keys) {
      (byLength[w.length] ??= <String>[]).add(w);
    }
  }
}

/// 100 % offline OCR-Rechtschreibprüfung mit konservativer Auto-Korrektur.
///
/// Toleriert bis zu 5 Zeichenerkennungsfehler – abhängig von der Wortlänge
/// (`len ~/ 4`, max. 5). Eine Korrektur wird nur übernommen, wenn sie
/// eindeutig ist (genau ein Kandidat oder klarer Häufigkeitsvorsprung) und
/// die Distanz zur Wortlänge passt.
class OcrSpellchecker {
  OcrSpellchecker({
    required this.dictionaries,
    this.protectedWords = const {},
  });

  /// languageCode ('de'|'en'|'fr'|'es') → (Wort → Häufigkeit).
  final Map<String, Map<String, int>> dictionaries;

  /// Wörter, die nie verändert werden (z. B. Marken/Händlernamen).
  final Set<String> protectedWords;

  static const List<String> supportedLanguages = ['de', 'en', 'fr', 'es'];

  static final Map<String, Map<String, int>> _cache = {};

  List<_LanguageIndex>? _indexCache;
  List<_LanguageIndex> get _indexes =>
      _indexCache ??= dictionaries.values.map(_LanguageIndex.new).toList();

  // ── Domänenbegriffe (Belege/Garantie) mit hoher Gewichtung ───────────
  static const List<String> domainTerms = [
    // Deutsch
    'garantie', 'garantieschein', 'rechnung', 'quittung', 'kasse', 'kassenbon',
    'beleg', 'belegnummer', 'summe', 'zwischensumme', 'mwst', 'ust', 'pfand',
    'leergut', 'rabatt', 'gutschein', 'filiale', 'kaufdatum', 'gesamt',
    'endsumme', 'rückgeld', 'karte', 'hersteller', 'händler', 'betrag',
    'stück', 'retoure', 'umtausch', 'kundendienst', 'seriennummer',
    'modellnummer', 'artikelnummer', 'transaktion', 'kartenzahlung',
    // Englisch
    'warranty', 'receipt', 'invoice', 'subtotal', 'total', 'tax', 'vat',
    'cash', 'card', 'change', 'discount', 'store', 'purchase', 'date',
    'refund', 'deposit', 'amount', 'return', 'exchange', 'customer service',
    'serial number', 'model number', 'item number', 'transaction',
    // Französisch
    'facture', 'ticket', 'caisse', 'sous-total', 'tva', 'remise', 'monnaie',
    'espèces', 'magasin', 'achat', 'montant', 'pièce', 'retour', 'échange',
    'service client', 'numéro de série', 'référence',
    // Spanisch
    'garantía', 'factura', 'recibo', 'iva', 'descuento', 'tarjeta',
    'efectivo', 'cambio', 'tienda', 'compra', 'fecha', 'depósito',
    'importe', 'devolución', 'cambio', 'atención al cliente',
    'número de serie', 'referencia',
  ];

  /// Lädt die gebündelten Wörterbücher (gecacht).
  static Future<Map<String, Map<String, int>>> loadDictionaries(
      List<String> languages) async {
    final result = <String, Map<String, int>>{};
    for (final lang in languages) {
      final code = supportedLanguages.contains(lang) ? lang : 'en';
      result[code] = _cache[code] ??= await _loadLanguage(code);
    }
    return result;
  }

  static Future<Map<String, int>> _loadLanguage(String lang) async {
    final map = <String, int>{};
    try {
      final raw = await rootBundle.loadString('assets/spellcheck/$lang.txt');
      for (final line in const LineSplitter().convert(raw)) {
        final tab = line.indexOf('\t');
        if (tab <= 0) continue;
        final word = line.substring(0, tab);
        final freq = int.tryParse(line.substring(tab + 1)) ?? 1;
        map[word] = freq;
      }
    } catch (_) {
      // Ohne Wörterbuch bleibt die Korrektur einfach aus.
    }
    for (final term in domainTerms) {
      final key = term.toLowerCase();
      if ((map[key] ?? 0) < 5000000) map[key] = 5000000;
    }
    return map;
  }

  /// Korrigiert einen kompletten OCR-Text und behält Leerraum/Zeilenumbrüche
  /// exakt bei.
  String correctText(String text) {
    final buffer = StringBuffer();
    var last = 0;
    for (final m in RegExp(r'\S+').allMatches(text)) {
      buffer.write(text.substring(last, m.start));
      buffer.write(_correctChunk(m.group(0)!));
      last = m.end;
    }
    buffer.write(text.substring(last));
    return buffer.toString();
  }

  /// Korrigiert ein einzelnes Token inkl. umgebender Satzzeichen.
  String _correctChunk(String chunk) {
    var start = 0;
    var end = chunk.length;
    while (start < end && _isPunct(chunk.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _isPunct(chunk.codeUnitAt(end - 1))) {
      end--;
    }
    if (end - start < 1) return chunk;
    final prefix = chunk.substring(0, start);
    final core = chunk.substring(start, end);
    final suffix = chunk.substring(end);
    final corrected = correctToken(core).corrected;
    return '$prefix$corrected$suffix';
  }

  static bool _isPunct(int codeUnit) {
    const keep = {
      45, // -
      39, // '
      8217, // ’
    };
    if (keep.contains(codeUnit)) return false;
    final ch = String.fromCharCode(codeUnit);
    return !RegExp(r'[A-Za-z0-9À-ÿ]').hasMatch(ch);
  }

  /// Korrigiert ein einzelnes Wort – nur bei eindeutigem Ergebnis.
  SpellcheckCorrection correctToken(String token) {
    final unchanged = SpellcheckCorrection(token, token, 'unchanged');
    if (token.length < 4) return unchanged;

    // URLs, E-Mails, Pfade nie verändern.
    if (token.contains('://') ||
        token.contains('@') ||
        token.contains('www.') ||
        token.contains('/') ||
        token.contains('\\')) {
      return unchanged;
    }

    final letters = RegExp(r'[A-Za-zÀ-ÿ]').allMatches(token).length;
    final digits = RegExp(r'\d').allMatches(token).length;
    if (letters == 0) return unchanged;
    // Zahlen, Preise, Daten, Seriennummern: Ziffern überwiegen.
    if (digits > 0 && digits >= letters) return unchanged;

    final lower = token.toLowerCase();
    final isDomainKeyword = domainTerms.any((t) => t.toLowerCase() == lower);
    final isAllCaps = token == token.toUpperCase() && letters >= 3;
    if (isAllCaps && !isDomainKeyword) return unchanged;

    // camelCase / Marken wie "iPhone", "MacBook" schützen.
    if (RegExp(r'.[A-Z]').hasMatch(token)) return unchanged;

    if (protectedWords.contains(lower)) return unchanged;
    if (isKnownWord(lower)) return unchanged;

    // 1) Visuelle OCR-Verwechslungen – nur bei genau einem gültigen Wort.
    final visual = _lookup(_visualVariants(lower));
    if (visual.length == 1) {
      return SpellcheckCorrection(
          token, _applyCase(token, visual.keys.first), 'visual');
    }

    // 2) Tolerante Suche mit adaptiver Fehlerzahl.
    final maxErrors = _maxErrorsFor(lower.length);
    final hits = _search(lower, maxErrors);
    if (hits.isEmpty) return unchanged;
    hits.sort((a, b) => b.frequency.compareTo(a.frequency));
    final top = hits.first;
    if (hits.length > 1 && top.frequency < 10 * hits[1].frequency) {
      return SpellcheckCorrection(token, token, 'ambiguous');
    }
    // Nur übernehmen, wenn die Distanz im Verhältnis zur Wortlänge steht.
    if (top.distance > math.max(1, lower.length ~/ 3)) {
      return SpellcheckCorrection(token, token, 'ambiguous');
    }
    return SpellcheckCorrection(token, _applyCase(token, top.word), 'fuzzy');
  }

  /// Erlaubte Fehlerzahl je Wortlänge: 4–7 → 1, 8–11 → 2, 12–15 → 3,
  /// 16–19 → 4, 20+ → 5.
  static int _maxErrorsFor(int length) => (length ~/ 4).clamp(1, 5);

  /// Sucht Kandidaten in allen aktivierten Sprachen per banded
  /// Levenshtein (Early Exit).
  List<_Hit> _search(String lower, int maxErrors) {
    final found = <String, _Hit>{};
    for (final index in _indexes) {
      for (var len = math.max(1, lower.length - maxErrors);
          len <= lower.length + maxErrors;
          len++) {
        final words = index.byLength[len];
        if (words == null) continue;
        for (final w in words) {
          final existing = found[w];
          final limit = existing != null
              ? math.min(maxErrors, existing.distance)
              : maxErrors;
          final d = _boundedDistance(lower, w, limit);
          if (d <= maxErrors) {
            final freq = index.words[w] ?? 1;
            if (existing == null ||
                freq > existing.frequency ||
                d < existing.distance) {
              found[w] = _Hit(w, freq, d);
            }
          }
        }
      }
    }
    return found.values.toList();
  }

  /// Prüft, ob ein Wort in einem der aktivierten Wörterbücher vorkommt.
  bool isKnownWord(String lower) {
    for (final dict in dictionaries.values) {
      if (dict.containsKey(lower)) return true;
    }
    return false;
  }

  /// Wort → beste Häufigkeit über alle aktivierten Wörterbücher.
  Map<String, int> _lookup(Set<String> variants) {
    final found = <String, int>{};
    for (final v in variants) {
      for (final dict in dictionaries.values) {
        final freq = dict[v];
        if (freq != null && freq > (found[v] ?? 0)) found[v] = freq;
      }
    }
    return found;
  }

  // ── Visuelle OCR-Verwechslungen ─────────────────────────────────────

  static const Map<String, List<String>> _confusions = {
    '0': ['o'],
    'o': ['0'],
    '1': ['l', 'i', 't'],
    'l': ['1', 'i', 't'],
    'i': ['1', 'l'],
    't': ['l', '7'],
    '5': ['s'],
    's': ['5'],
    '8': ['b'],
    'b': ['8'],
    'q': ['g'],
    'g': ['q'],
    '2': ['z'],
    'z': ['2'],
    '6': ['g'],
    '9': ['g'],
    '4': ['a'],
    'a': ['4'],
    '7': ['t'],
    '3': ['e'],
    'e': ['3'],
    'm': ['rn'],
    'n': ['ii'],
    'd': ['cl'],
    'w': ['vv'],
  };

  Set<String> _visualVariants(String lower) {
    final variants = <String>{};
    for (var i = 0; i < lower.length; i++) {
      final ch = lower[i];
      final replacements = _confusions[ch];
      if (replacements == null) continue;
      for (final r in replacements) {
        variants.add(lower.substring(0, i) + r + lower.substring(i + 1));
      }
    }
    // Mehrzeichen-Verwechslungen (rn <-> m)
    if (lower.contains('rn')) {
      variants.add(lower.replaceFirst('rn', 'm'));
    }
    return variants;
  }

  // ── Banded Levenshtein mit Early Exit ───────────────────────────────

  static int _boundedDistance(String a, String b, int maxDistance) {
    if ((a.length - b.length).abs() > maxDistance) return maxDistance + 1;
    final n = b.length;
    var prev = List<int>.generate(n + 1, (i) => i);
    for (var i = 0; i < a.length; i++) {
      final curr = List<int>.filled(n + 1, maxDistance + 1);
      curr[0] = i + 1;
      var rowMin = curr[0];
      final jStart = math.max(0, i - maxDistance);
      final jEnd = math.min(n, i + maxDistance);
      for (var j = jStart; j < jEnd; j++) {
        final cost = a[i] == b[j] ? 0 : 1;
        final v = math.min(
            math.min(prev[j + 1] + 1, curr[j] + 1), prev[j] + cost);
        curr[j + 1] = v;
        if (v < rowMin) rowMin = v;
      }
      if (rowMin > maxDistance) return maxDistance + 1;
      prev = curr;
    }
    return prev[n];
  }

  // ── Groß-/Kleinschreibung erhalten ───────────────────────────────────

  static String _applyCase(String original, String corrected) {
    if (original.isEmpty) return corrected;
    if (original == original.toUpperCase()) return corrected.toUpperCase();
    if (original[0] == original[0].toUpperCase()) {
      return corrected[0].toUpperCase() + corrected.substring(1);
    }
    return corrected;
  }
}
