import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// Ergebnis einer Token-Korrektur (auch für Tests/Diagnose).
class SpellcheckCorrection {
  final String original;
  final String corrected;
  final String reason; // unchanged | visual | edit1 | ambiguous

  const SpellcheckCorrection(this.original, this.corrected, this.reason);

  bool get changed => original != corrected;
}

/// 100 % offline OCR-Rechtschreibprüfung mit konservativer Auto-Korrektur.
///
/// Korrigiert nur eindeutige Zeichenerkennungsfehler (z. B. „Garant1e" →
/// „Garantie"). Bei mehreren möglichen Kandidaten bleibt das Wort unverändert.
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

  // ── Domänenbegriffe (Belege/Garantie) mit hoher Gewichtung ───────────
  static const List<String> domainTerms = [
    // Deutsch
    'garantie', 'rechnung', 'quittung', 'kasse', 'kassenbon', 'beleg',
    'summe', 'zwischensumme', 'mwst', 'ust', 'pfand', 'rabatt', 'gutschein',
    'filiale', 'kaufdatum', 'gesamt', 'endsumme', 'rückgeld', 'karte',
    'hersteller', 'händler', 'betrag', 'stück',
    // Englisch
    'warranty', 'receipt', 'invoice', 'subtotal', 'total', 'tax', 'vat',
    'cash', 'card', 'change', 'discount', 'store', 'purchase', 'date',
    'refund', 'deposit', 'amount',
    // Französisch
    'facture', 'ticket', 'caisse', 'sous-total', 'tva', 'remise',
    'monnaie', 'espèces', 'magasin', 'achat', 'montant', 'pièce',
    // Spanisch
    'garantía', 'factura', 'recibo', 'iva', 'descuento', 'tarjeta',
    'efectivo', 'cambio', 'tienda', 'compra', 'fecha', 'depósito', 'importe',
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

    // 2) Edit-Distanz 1 – nur eindeutig oder mit klarem Frequenzvorsprung.
    final candidates = _lookup(_edit1Variants(lower));
    if (candidates.isEmpty) return unchanged;
    final sorted = candidates.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = sorted.first;
    if (sorted.length > 1 && top.value < 10 * sorted[1].value) {
      return SpellcheckCorrection(token, token, 'ambiguous');
    }
    return SpellcheckCorrection(token, _applyCase(token, top.key), 'edit1');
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

  // ── Edit-Distanz-1-Varianten ─────────────────────────────────────────

  static const String _alphabet =
      'abcdefghijklmnopqrstuvwxyzäöüßéèêàçñîïôûù';

  Set<String> _edit1Variants(String lower) {
    final variants = <String>{};
    // Löschen
    for (var i = 0; i < lower.length; i++) {
      variants.add(lower.substring(0, i) + lower.substring(i + 1));
    }
    // Vertauschen
    for (var i = 0; i < lower.length - 1; i++) {
      if (lower[i] == lower[i + 1]) continue;
      variants.add(lower.substring(0, i) +
          lower[i + 1] +
          lower[i] +
          lower.substring(i + 2));
    }
    // Ersetzen
    for (var i = 0; i < lower.length; i++) {
      for (final c in _alphabet.split('')) {
        if (c == lower[i]) continue;
        variants.add(lower.substring(0, i) + c + lower.substring(i + 1));
      }
    }
    // Einfügen
    for (var i = 0; i <= lower.length; i++) {
      for (final c in _alphabet.split('')) {
        variants.add(lower.substring(0, i) + c + lower.substring(i));
      }
    }
    variants.remove(lower);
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
