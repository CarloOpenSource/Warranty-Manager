import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;

/// Ergebnis einer Token-Korrektur (auch für Tests/Diagnose).
class SpellcheckCorrection {
  final String original;
  final String corrected;
  final String reason; // unchanged | visual | fuzzy | ambiguous | compound

  const SpellcheckCorrection(this.original, this.corrected, this.reason);

  bool get changed => original != corrected;
}

class _Hit {
  final String word;
  final double score;
  final double cost;
  const _Hit(this.word, this.score, this.cost);
}

class _LanguageIndex {
  final String language;
  final Map<String, int> words;
  final Map<int, List<String>> byLength = {};

  _LanguageIndex(this.language, this.words) {
    for (final w in words.keys) {
      (byLength[w.length] ??= <String>[]).add(w);
    }
  }
}

/// 100 % offline OCR-Rechtschreibprüfung mit konservativer Auto-Korrektur.
///
/// - Gewichtete OCR-Kosten (häufige Verwechslungen sind „billiger")
/// - Distanz-gewichtetes Ranking statt reiner Häufigkeit
/// - Sprach-Prior (App-Sprache zählt mehr)
/// - Komposita-Erkennung (Kühl + Schrank)
/// - Konfidenz-Modus: sicher gelesene Zeilen werden kaum angetastet
class OcrSpellchecker {
  OcrSpellchecker({
    required this.dictionaries,
    this.protectedWords = const {},
    this.primaryLanguage,
  });

  /// languageCode ('de'|'en'|'fr'|'es') → (Wort → Häufigkeit).
  final Map<String, Map<String, int>> dictionaries;

  /// Wörter, die nie verändert werden (z. B. Marken/Händlernamen).
  final Set<String> protectedWords;

  /// Bevorzugte Sprache (App-/OCR-Sprache). Andere Sprachen zählen halb.
  final String? primaryLanguage;

  static const List<String> supportedLanguages = ['de', 'en', 'fr', 'es'];

  static final Map<String, Map<String, int>> _cache = {};

  List<_LanguageIndex>? _indexCache;
  List<_LanguageIndex> get _indexes => _indexCache ??=
      dictionaries.entries.map((e) => _LanguageIndex(e.key, e.value)).toList();

  /// Sprach-Prior: 1.0 für die Primärsprache, sonst 0.5.
  double _priorFor(String lang) =>
      (primaryLang == null || lang == primaryLang) ? 1.0 : 0.5;

  String? get primaryLang =>
      primaryLanguage != null && dictionaries.containsKey(primaryLanguage)
          ? primaryLanguage
          : null;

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
  ///
  /// [confidenceOf] liefert die OCR-Konfidenz (0..100) je Zeile: ab 95 werden
  /// nur noch exakte visuelle Korrekturen angewendet.
  String correctText(String text,
      {double? Function(String line)? confidenceOf}) {
    final buffer = StringBuffer();
    var last = 0;
    for (final m in RegExp(r'[^\n]+').allMatches(text)) {
      final line = m.group(0)!;
      buffer.write(text.substring(last, m.start));
      final conf = confidenceOf?.call(line);
      final conservative = conf != null && conf >= 95;
      buffer.write(_correctLine(line, conservative: conservative));
      last = m.end;
    }
    buffer.write(text.substring(last));
    return buffer.toString();
  }

  String _correctLine(String line, {required bool conservative}) {
    final buffer = StringBuffer();
    var last = 0;
    for (final m in RegExp(r'\S+').allMatches(line)) {
      buffer.write(line.substring(last, m.start));
      buffer.write(_correctChunk(m.group(0)!, conservative: conservative));
      last = m.end;
    }
    buffer.write(line.substring(last));
    return buffer.toString();
  }

  /// Korrigiert ein einzelnes Token inkl. umgebender Satzzeichen.
  String _correctChunk(String chunk, {required bool conservative}) {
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
    final corrected =
        correctToken(core, conservative: conservative).corrected;
    return '$prefix$corrected$suffix';
  }

  static bool _isPunct(int codeUnit) {
    const keep = {45, 39, 8217};
    if (keep.contains(codeUnit)) return false;
    final ch = String.fromCharCode(codeUnit);
    return !RegExp(r'[A-Za-z0-9À-ÿ]').hasMatch(ch);
  }

  /// Korrigiert ein einzelnes Wort – nur bei eindeutigem Ergebnis.
  SpellcheckCorrection correctToken(String token,
      {bool conservative = false}) {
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
    if (digits > 0 && digits >= letters) return unchanged;

    final lower = token.toLowerCase();
    final isDomainKeyword = domainTerms.any((t) => t.toLowerCase() == lower);
    final isAllCaps = token == token.toUpperCase() && letters >= 3;
    if (isAllCaps && !isDomainKeyword) return unchanged;
    if (RegExp(r'.[A-Z]').hasMatch(token)) return unchanged;
    if (protectedWords.contains(lower)) return unchanged;
    if (isKnownWord(lower)) return unchanged;

    // Kompositum aus bekannten Wörtern (Kühl + Schrank) → nicht ändern.
    if (_isCompoundWord(lower)) {
      return SpellcheckCorrection(token, token, 'compound');
    }

    // 1) Visuelle OCR-Verwechslungen – nur bei genau einem gültigen Wort.
    final visual = _lookupVisual(_visualVariants(lower));
    if (visual.length == 1) {
      return SpellcheckCorrection(
          token, _applyCase(token, visual.keys.first), 'visual');
    }

    // Bei sehr hoher OCR-Konfidenz keine spekulative Fuzzy-Korrektur.
    if (conservative) return unchanged;

    // 2) Tolerante Suche mit gewichteten Kosten.
    final maxErrors = _maxErrorsFor(lower.length);
    final hits = _search(lower, maxErrors);
    if (hits.isEmpty) return unchanged;
    hits.sort((a, b) => b.score.compareTo(a.score));
    final top = hits.first;
    // Eindeutig? Nur bei klarem Score-Vorsprung korrigieren.
    if (hits.length > 1 && top.score - hits[1].score < 0.7) {
      return SpellcheckCorrection(token, token, 'ambiguous');
    }
    // Distanz muss zur Wortlänge passen.
    if (top.cost > math.max(1.0, lower.length / 3)) {
      return SpellcheckCorrection(token, token, 'ambiguous');
    }
    return SpellcheckCorrection(token, _applyCase(token, top.word), 'fuzzy');
  }

  /// Erlaubte (gewichtete) Fehlerzahl je Wortlänge: 4–7 → 1 … 20+ → 5.
  static int _maxErrorsFor(int length) => (length ~/ 4).clamp(1, 5);

  // ── Kandidatensuche ─────────────────────────────────────────────────

  List<_Hit> _search(String lower, int maxErrors) {
    final found = <String, _Hit>{};
    for (final index in _indexes) {
      final prior = _priorFor(index.language);
      for (var len = math.max(1, lower.length - maxErrors);
          len <= lower.length + maxErrors;
          len++) {
        final words = index.byLength[len];
        if (words == null) continue;
        for (final w in words) {
          final existing = found[w];
          final limit = existing != null
              ? math.min(maxErrors.toDouble(), existing.cost)
              : maxErrors.toDouble();
          final cost = _weightedDistance(lower, w, limit);
          if (cost <= maxErrors) {
            final freq = (index.words[w] ?? 1) * prior;
            final score = math.log(1 + freq) - 1.5 * cost;
            if (existing == null || score > existing.score) {
              found[w] = _Hit(w, score, cost);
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

  /// Zerlegbarkeit in 2–3 bekannte Teilwörter (deutsche Komposita).
  bool _isCompoundWord(String lower) {
    if (lower.length < 6) return false;
    final n = lower.length;
    // dp[i] = true, wenn lower[0..i) zerlegbar ist.
    final dp = List<bool>.filled(n + 1, false);
    final parts = List<int>.filled(n + 1, 0);
    dp[0] = true;
    for (var i = 1; i <= n; i++) {
      for (var j = math.max(0, i - 24); j <= i - 3; j++) {
        if (!dp[j]) continue;
        if (isKnownWord(lower.substring(j, i))) {
          dp[i] = true;
          parts[i] = parts[j] + 1;
          break;
        }
      }
    }
    return dp[n] && parts[n] >= 2;
  }

  Map<String, int> _lookupVisual(Set<String> variants) {
    final found = <String, int>{};
    for (final v in variants) {
      for (final entry in dictionaries.entries) {
        final freq = entry.value[v];
        if (freq == null) continue;
        final weighted = (freq * _priorFor(entry.key)).round();
        if (weighted > (found[v] ?? 0)) found[v] = weighted;
      }
    }
    return found;
  }

  // ── Gewichtete Damerau-Levenshtein (banded, Early Exit) ─────────────

  /// Substitutionskosten: häufige OCR-Verwechslungen sind billig.
  static double _substitutionCost(String a, String b) {
    if (a == b) return 0;
    final pair = a + b;
    const cheap = {
      '0o': 0.2, 'o0': 0.2,
      '1l': 0.25, 'l1': 0.25, '1i': 0.3, 'i1': 0.3,
      '5s': 0.3, 's5': 0.3,
      '8b': 0.3, 'b8': 0.3,
      '2z': 0.3, 'z2': 0.3,
      '6g': 0.35, 'g6': 0.35,
      'qg': 0.3, 'gq': 0.3,
      'li': 0.6, 'il': 0.6,
      'lt': 0.6, 'tl': 0.6,
      'it': 0.6, 'ti': 0.6,
      '4a': 0.4, 'a4': 0.4,
      '3e': 0.4, 'e3': 0.4,
      '7t': 0.4, 't7': 0.4,
      '9g': 0.4, 'g9': 0.4,
      'uv': 0.7, 'vu': 0.7,
      'eo': 0.8, 'oe': 0.8,
    };
    return cheap[pair] ?? 1.0;
  }

  /// Gewichtete Levenshtein-Distanz, bandbreitenbeschränkt auf [maxCost].
  static double _weightedDistance(String a, String b, double maxCost) {
    if ((a.length - b.length).abs() > maxCost) return maxCost + 1;
    final n = b.length;
    // Bandbreite in Zeichen: jeder Edit kostet mindestens 0.2.
    final band = math.max(1, (maxCost / 0.2).ceil());
    var prev = List<double>.generate(n + 1, (i) => i.toDouble());
    for (var i = 0; i < a.length; i++) {
      final curr = List<double>.filled(n + 1, maxCost + 1);
      curr[0] = (i + 1).toDouble();
      var rowMin = curr[0];
      final jStart = math.max(0, i - band);
      final jEnd = math.min(n, i + band);
      for (var j = jStart; j < jEnd; j++) {
        final sub = prev[j] + _substitutionCost(a[i], b[j]);
        final del = prev[j + 1] + 1;
        final ins = curr[j] + 1;
        final v = math.min(math.min(sub, del), ins);
        curr[j + 1] = v;
        if (v < rowMin) rowMin = v;
      }
      if (rowMin > maxCost) return maxCost + 1;
      prev = curr;
    }
    return prev[n];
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
      final replacements = _confusions[lower[i]];
      if (replacements == null) continue;
      for (final r in replacements) {
        variants.add(lower.substring(0, i) + r + lower.substring(i + 1));
      }
    }
    if (lower.contains('rn')) {
      variants.add(lower.replaceFirst('rn', 'm'));
    }
    return variants;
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
