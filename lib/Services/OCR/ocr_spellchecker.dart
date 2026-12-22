import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart' show rootBundle;

/// Result of a token correction (also used for tests/diagnostics).
class SpellcheckCorrection {
  final String original;
  final String corrected;
  final String reason; // unchanged | visual | fuzzy | ambiguous | compound

  const SpellcheckCorrection(this.original, this.corrected, this.reason);

  bool get changed => original != corrected;
}

/// Text segment after correction – [original] is set when the word
/// was changed (for the yellow highlighting in the review dialog).
class SpellcheckSegment {
  final String text;
  final String? original;
  final String reason;

  const SpellcheckSegment(this.text, {this.original, this.reason = ''});

  bool get corrected => original != null;
}

class _Hit {
  final String word;
  final double score;
  final double cost;
  final double frequency;
  const _Hit(this.word, this.score, this.cost, this.frequency);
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

/// 100 % offline OCR spellchecking with conservative auto-correction.
///
/// - Weighted OCR costs (frequent confusions are "cheaper")
/// - Distance-weighted ranking instead of pure frequency
/// - Language prior (app language counts more)
/// - Compound-word detection (Kühl + Schrank)
/// - Confidence mode: confidently read lines are hardly touched
class OcrSpellchecker {
  OcrSpellchecker({
    required this.dictionaries,
    this.protectedWords = const {},
    this.primaryLanguage,
  });

  /// languageCode ('de'|'en'|'fr'|'es') → (word → frequency).
  final Map<String, Map<String, int>> dictionaries;

  /// Words that are never changed (e.g. brand/dealer names).
  final Set<String> protectedWords;

  /// Preferred language (app/OCR language). Other languages count half.
  final String? primaryLanguage;

  static const List<String> supportedLanguages = ['de', 'en', 'fr', 'es'];

  static final Map<String, Map<String, int>> _cache = {};

  List<_LanguageIndex>? _indexCache;
  List<_LanguageIndex> get _indexes => _indexCache ??=
      dictionaries.entries.map((e) => _LanguageIndex(e.key, e.value)).toList();

  /// Language prior: 1.0 for the primary language, otherwise 0.5.
  double _priorFor(String lang) =>
      (primaryLang == null || lang == primaryLang) ? 1.0 : 0.5;

  String? get primaryLang =>
      primaryLanguage != null && dictionaries.containsKey(primaryLanguage)
          ? primaryLanguage
          : null;

  /// Typical product terms (electronics, furniture, household) in DE/EN/FR/ES.
  /// Added with a high weight to all dictionaries so that OCR errors
  /// in product names are corrected reliably.
  static const List<String> productTerms = [
    'fernseher', 'television', 'televiseur', 'televisor', 'bildschirm',
    'kopfhörer', 'kopfhorer', 'headphones', 'earphones', 'earbuds', 'casque',
    'auriculares', 'lautsprecher', 'speaker', 'enceinte', 'altavoz',
    'soundbar', 'subwoofer', 'verstärker', 'amplifier', 'amplificateur',
    'amplificador', 'receiver', 'radio', 'stereoanlage', 'laptop', 'notebook',
    'ordinateur', 'portable', 'portatil', 'computer', 'ordenador',
    'monitor', 'écran', 'ecran', 'pantalla', 'tastatur', 'keyboard',
    'clavier', 'teclado', 'maus', 'mouse', 'souris', 'raton', 'drucker',
    'printer', 'imprimante', 'impresora', 'scanner', 'kamera', 'camera',
    'camara', 'smartphone', 'handy', 'telephone', 'telefono', 'tablet',
    'tablette', 'tableta', 'smartwatch', 'konsole', 'console', 'controller',
    'manette', 'mando', 'router', 'modem', 'festplatte', 'ssd', 'prozessor',
    'processor', 'processeur', 'procesador', 'grafikkarte', 'mainboard',
    'netzteil', 'gehäuse', 'lüfter', 'ventilator', 'beamer', 'projektor',
    'videoprojektor', 'akku', 'batterie', 'bateria', 'ladegerät',
    'ladegeraet', 'charger', 'chargeur', 'cargador', 'powerbank', 'kabel',
    'cable', 'adapter', 'adaptateur', 'adaptador', 'mikrofon', 'microphone',
    'micro', 'webcam', 'uhr', 'watch', 'montre', 'reloj', 'ring', 'huelle',
    'hülle', 'etui', 'coque', 'funda', 'stativ', 'trépied', 'tripode',
    'speicherkarte', 'datenträger', 'stick', 'hub', 'dockingstation',
    'fernbedienung', 'remote', 'télécommande', 'mando',
    'grafikkarte', 'videokarte', 'gpu', 'prozessor', 'cpu',
    'mutterplatine', 'mainboard', 'netzteil', 'nahrungsgeraet',
    'kühlflüssigkeit', 'thermalpaste', 'lautsprecherbox', 'aktivbox',
    'dreher', 'plattenspieler', 'tonabnehmer', 'cd-speler', 'dvd-speler',
    'blu-ray', 'usb-stick', 'speicherkarte', 'hauptplatine',
    'sofa', 'couch', 'sessel', 'fauteuil', 'sillón', 'sillon', 'stuhl',
    'chair', 'chaise', 'silla', 'tisch', 'table', 'mesa', 'schreibtisch',
    'bürotisch', 'bureau', 'escritorio', 'regal', 'shelf', 'étagère',
    'etagere', 'estante', 'schrank', 'cabinet', 'armoire', 'armario',
    'bett', 'bed', 'lit', 'cama', 'matratze', 'matratzen', 'matress',
    'matelas', 'colchón', 'colchon', 'lattenrost', 'kommode', 'commode',
    'cómoda', 'comoda', 'sideboard', 'buffet', 'aparador', 'lampe', 'lamp',
    'lampara', 'leuchte', 'teppich', 'carpet', 'tapis', 'alfombra',
    'vorhang', 'curtain', 'rideau', 'cortina', 'spiegel', 'mirror',
    'miroir', 'espejo', 'bettdecke', 'kissen', 'oreiller', 'almohada',
    'garderobe', 'esstisch', 'küchenzeile', 'kuechenzeile', 'hocker',
    'tabouret', 'banco', 'bank', 'truhe', 'boxspringbett', 'hochbett',
    'wickelkommode', 'nachttisch', 'chevet', 'mesita', 'kleiderschrank',
    'vitrine', 'vitrina', 'regalunit', 'drehmoebel', 'eckregal',
    'staubsauger', 'vacuum', 'aspirateur', 'aspiradora', 'waschmaschine',
    'washing', 'lave-linge', 'lavadora', 'trockner', 'tumbler',
    'sèche-linge', 'secadora', 'kühlschrank', 'kuehlschrank', 'fridge',
    'réfrigérateur', 'refrigerateur', 'refrigerador', 'gefrierschrank',
    'freezer', 'congélateur', 'congelador', 'herd', 'stove', 'cuisinière',
    'cuisiniere', 'cocina', 'backofen', 'oven', 'four', 'horno',
    'mikrowelle', 'microwave', 'micro-ondes', 'microondas',
    'geschirrspüler', 'geschirrspueler', 'dishwasher', 'lave-vaisselle',
    'lavavajillas', 'kaffeemaschine', 'kaffeemaschiene', 'coffee',
    'machine à café', 'cafetera', 'wasserkocher', 'kettle', 'bouilloire',
    'hervidor', 'toaster', 'grille-pain', 'tostadora', 'mixer', 'mixeur',
    'batidora', 'pürierstab', 'puerierstab', 'fritteuse', 'fryer',
    'friteuse', 'freidora', 'bügeleisen', 'buegeleisen', 'iron', 'fer à repasser',
    'plancha', 'dampfbügeleisen', 'luftreiniger', 'purifier',
    'purificador', 'heizung', 'heater', 'chauffage', 'calefacción',
    'calefaccion', 'klimaanlage', 'klimagerät', 'air conditioner',
    'climatiseur', 'aire acondicionado', 'entfeuchter', 'dehumidifier',
    'déshumidificateur', 'deshumidificador', 'staubsaugerbeutel', 'filter',
    'filtre', 'filtro', 'wischmopp', 'mopp', 'balai', 'fregona', 'besen',
    'broom', 'eimer', 'bucket', 'seau', 'cubo', 'geschirr', 'dishes',
    'vaisselle', 'vajilla', 'töpfe', 'toepfe', 'pots', 'casseroles', 'ollas',
    'pfanne', 'pan', 'poêle', 'sartén', 'sarten', 'messer', 'knife',
    'couteau', 'cuchillo', 'gabel', 'fork', 'fourchette', 'tenedor',
    'löffel', 'loeffel', 'spoon', 'cuillère', 'cuchara', 'teller', 'plate',
    'assiette', 'plato', 'tasse', 'cup', 'taza', 'wasserkocher',
    'kaffeemaschine', 'espresso', 'cappuccino', 'melkapparaat',
    'koffeemaschine', 'frenchpress', 'stempelkanne', 'waterkoker',
    'kettle', 'bouilloire', 'handfilter', 'pour-over', 'caffettiera',
    'stöv', 'kaffeebereiter', 'brygger', 'cafetera italiana',
    'bohrmaschine', 'schraubendreher', 'hammer', 'säge', 'beitelsatz',
    'zangen', 'schraubenschlüssel', 'schrauber', 'werkzeugkasten',
    'werkzeugsatz', 'bohrer', 'fräse', 'trockner', 'bügelfläche',
    'fahrrad', 'rad', 'e-bike', 'mountainbike', 'crossbike',
    'fußball', 'ball', 'tor', 'trikot', 'schuhe', 'sneakers',
    'laufschuhe', 'radschuhe', 'handschuhe', 'tormittel',
    'gewichtheben', 'hantel', 'bankdrücken', 'kettlebell',
    'puzzle', 'bausteine', 'legostein', 'puppen', 'puppenspiel',
    'spielzeugauto', 'auto', 'zug', 'zugset', 'spiel figures',
  ];

  static const List<String> domainTerms = [
    // German
    'garantie', 'garantieschein', 'rechnung', 'quittung', 'kasse', 'kassenbon',
    'beleg', 'belegnummer', 'summe', 'zwischensumme', 'mwst', 'ust', 'pfand',
    'leergut', 'rabatt', 'gutschein', 'filiale', 'kaufdatum', 'gesamt',
    'endsumme', 'rückgeld', 'karte', 'hersteller', 'händler', 'betrag',
    'preis', 'stück', 'retoure', 'umtausch', 'kundendienst', 'seriennummer',
    'modellnummer', 'artikelnummer', 'transaktion', 'kartenzahlung',
    // English
    'warranty', 'receipt', 'invoice', 'subtotal', 'total', 'tax', 'vat',
    'cash', 'card', 'change', 'discount', 'store', 'purchase', 'date',
    'refund', 'deposit', 'amount', 'return', 'exchange', 'customer service',
    'serial number', 'model number', 'item number', 'transaction',
    // French
    'facture', 'ticket', 'caisse', 'sous-total', 'tva', 'remise', 'monnaie',
    'espèces', 'magasin', 'achat', 'montant', 'pièce', 'prix', 'retour',
    'échange', 'service client', 'numéro de série', 'référence',
    // Spanish
    'garantía', 'factura', 'recibo', 'iva', 'descuento', 'tarjeta',
    'efectivo', 'cambio', 'tienda', 'compra', 'fecha', 'depósito',
    'importe', 'devolución', 'precio', 'atención al cliente',
    'número de serie', 'referencia',
  ];

  static final Set<String> _boostedTerms = {
    ...domainTerms.map((t) => t.toLowerCase()),
    ...productTerms.map((t) => t.toLowerCase()),
  };

  /// Loads the bundled dictionaries (cached).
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
      // Without a dictionary, correction is simply skipped.
    }
    for (final term in [...domainTerms, ...productTerms]) {
      final key = term.toLowerCase();
      if ((map[key] ?? 0) < 5000000) map[key] = 5000000;
    }
    return map;
  }

  /// Corrects a complete OCR text and preserves whitespace/line breaks
  /// exactly.
  ///
  /// [confidenceOf] returns the OCR confidence (0..100) per line: from 95
  /// onwards only exact visual corrections are applied.
  String correctText(String text,
          {double? Function(String line)? confidenceOf}) =>
      correctTextSegments(text, confidenceOf: confidenceOf)
          .map((s) => s.text)
          .join();

  /// Like [correctText], but returns segments: corrected words are marked
  /// with [SpellcheckSegment.original] (for yellow highlighting).
  List<SpellcheckSegment> correctTextSegments(String text,
      {double? Function(String line)? confidenceOf}) {
    final segments = <SpellcheckSegment>[];
    var last = 0;
    for (final lineMatch in RegExp(r'[^\n]+').allMatches(text)) {
      final line = lineMatch.group(0)!;
      if (lineMatch.start > last) {
        segments.add(SpellcheckSegment(text.substring(last, lineMatch.start)));
      }
      final conf = confidenceOf?.call(line);
      // Skip speculative corrections only at perfect confidence (100) –
      // PaddleOCR often returns 99.x for clean lines.
      final conservative = conf != null && conf >= 100;

      var lineLast = 0;
      for (final m in RegExp(r'\S+').allMatches(line)) {
        if (m.start > lineLast) {
          segments.add(SpellcheckSegment(line.substring(lineLast, m.start)));
        }
        segments.addAll(
            _correctChunkSegments(m.group(0)!, conservative: conservative));
        lineLast = m.end;
      }
      if (lineLast < line.length) {
        segments.add(SpellcheckSegment(line.substring(lineLast)));
      }
      last = lineMatch.end;
    }
    if (last < text.length) {
      segments.add(SpellcheckSegment(text.substring(last)));
    }
    return segments;
  }

  List<SpellcheckSegment> _correctChunkSegments(String chunk,
      {required bool conservative}) {
    var start = 0;
    var end = chunk.length;
    while (start < end && _isPunct(chunk.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _isPunct(chunk.codeUnitAt(end - 1))) {
      end--;
    }
    if (end - start < 1) return [SpellcheckSegment(chunk)];
    final prefix = chunk.substring(0, start);
    final core = chunk.substring(start, end);
    final suffix = chunk.substring(end);
    final corr = correctToken(core, conservative: conservative);
    return [
      if (prefix.isNotEmpty) SpellcheckSegment(prefix),
      if (corr.changed)
        SpellcheckSegment(corr.corrected, original: core, reason: corr.reason)
      else
        SpellcheckSegment(core),
      if (suffix.isNotEmpty) SpellcheckSegment(suffix),
    ];
  }

  static bool _isPunct(int codeUnit) {
    const keep = {45, 39, 8217};
    if (keep.contains(codeUnit)) return false;
    final ch = String.fromCharCode(codeUnit);
    return !RegExp(r'[A-Za-z0-9À-ÿ]').hasMatch(ch);
  }

  /// Corrects a single word – only when the result is unambiguous.
  SpellcheckCorrection correctToken(String token,
      {bool conservative = false}) {
    final unchanged = SpellcheckCorrection(token, token, 'unchanged');
    if (token.length < 4) return unchanged;

    // Never modify URLs, e-mails, paths.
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
    if (protectedWords.contains(lower)) return unchanged;
    if (isKnownWord(lower)) return unchanged;

    final isDomainKeyword = domainTerms.any((t) => t.toLowerCase() == lower);
    final isAllCaps = token == token.toUpperCase() && letters >= 3;
    // Protect camelCase/brands like "iPhone", "MacBook" – pure uppercase
    // (SAMSUNG, RECHNUNQ) is not camelCase.
    if (RegExp(r'[a-z][A-Z]').hasMatch(token)) return unchanged;

    // Compound of known words (Kühl + Schrank) → leave unchanged –
    // unless a product term is clearly closer (grafixkarte →
    // grafikkarte).
    if (_isCompoundWord(lower)) {
      final hits = _search(lower, _maxErrorsFor(lower.length));
      hits.sort((a, b) => b.score.compareTo(a.score));
      if (hits.isNotEmpty &&
          _boostedTerms.contains(hits.first.word) &&
          hits.first.cost <= 1.0) {
        return SpellcheckCorrection(
            token, _applyCase(token, hits.first.word), 'fuzzy');
      }
      return SpellcheckCorrection(token, token, 'compound');
    }

    // 1) Visual OCR confusions – unambiguous or clearly the most frequent,
    //    and only for not completely exotic words.
    final visual = _lookupVisual(_visualVariants(lower));
    if (visual.isNotEmpty) {
      final entries = visual.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final uniqueEnough =
          entries.length == 1 || entries.first.value >= 10 * entries[1].value;
      if (uniqueEnough && entries.first.value >= 20) {
        return SpellcheckCorrection(
            token, _applyCase(token, entries.first.key), 'visual');
      }
    }

    // Pure uppercase: visual corrections are allowed, fuzzy only
    // for known receipt/product terms (e.g. PRES → PREIS).
    final allCapsNeedsBoost = isAllCaps && !isDomainKeyword;

    // 2) Fuzzy search with weighted costs.
    final maxErrors = _maxErrorsFor(lower.length);
    final hits = _search(lower, maxErrors);
    if (hits.isEmpty) return unchanged;
    // Nearest candidate first, then frequency.
    hits.sort((a, b) {
      final byCost = a.cost.compareTo(b.cost);
      if (byCost != 0) return byCost;
      return b.score.compareTo(a.score);
    });
    final top = hits.first;
    final sameCost =
        hits.where((h) => (h.cost - top.cost).abs() < 0.001).toList()
          ..sort((a, b) => b.frequency.compareTo(a.frequency));

    if (sameCost.length == 1) {
      // Exactly one candidate with the smallest distance → unambiguous,
      // unless it is rated clearly worse than the best
      // frequency candidate.
      final bestScoreHit = hits.reduce((a, b) => a.score >= b.score ? a : b);
      final acceptable = top.frequency >= 20 &&
          top.score >= bestScoreHit.score - 1.0;
      if (!acceptable) {
        return SpellcheckCorrection(token, token, 'ambiguous');
      }
    } else {
      final best = sameCost.first;
      final second = sameCost[1];
      final isBoosted = _boostedTerms.contains(best.word) && best.cost <= 1.5;
      final margin = isBoosted ? 0.3 : 0.7;
      final dominant = (best.score - second.score) >= margin ||
          best.frequency >= 10 * second.frequency;
      if (!dominant) {
        return SpellcheckCorrection(token, token, 'ambiguous');
      }
    }
    // Distance must match the word length.
    if (top.cost > math.max(1.0, lower.length / 3)) {
      return SpellcheckCorrection(token, token, 'ambiguous');
    }
    // Uppercase: only correct to known receipt/product terms.
    if (allCapsNeedsBoost && !_boostedTerms.contains(top.word)) {
      return unchanged;
    }
    return SpellcheckCorrection(token, _applyCase(token, top.word), 'fuzzy');
  }

  /// Allowed (weighted) error count per word length: 4–7 → 1 … 20+ → 5.
  static int _maxErrorsFor(int length) => (length ~/ 4).clamp(1, 5);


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
              found[w] = _Hit(w, score, cost, freq);
            }
          }
        }
      }
    }
    return found.values.toList();
  }

  /// Checks whether a word appears in one of the enabled dictionaries.
  bool isKnownWord(String lower) {
    for (final dict in dictionaries.values) {
      if (dict.containsKey(lower)) return true;
    }
    return false;
  }

  /// Decomposability into 2–3 known subwords (German compounds).
  bool _isCompoundWord(String lower) {
    if (lower.length < 6) return false;
    final n = lower.length;
    // dp[i] = true if lower[0..i) can be decomposed.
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


  /// Substitution costs: frequent OCR confusions are cheap.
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

  /// Weighted Levenshtein distance, band-limited to [maxCost].
  static double _weightedDistance(String a, String b, double maxCost) {
    if ((a.length - b.length).abs() > maxCost) return maxCost + 1;
    final n = b.length;
    // Band width in characters: every edit costs at least 0.2.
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
    // Multi-character confusions (rn <-> m, cl <-> d, vv <-> w, ii <-> u)
    const multi = {'rn': 'm', 'cl': 'd', 'vv': 'w', 'ii': 'u'};
    for (final entry in multi.entries) {
      if (lower.contains(entry.key)) {
        variants.add(lower.replaceFirst(entry.key, entry.value));
      }
      if (lower.contains(entry.value)) {
        variants.add(lower.replaceFirst(entry.value, entry.key));
      }
    }
    return variants;
  }


  static String _applyCase(String original, String corrected) {
    if (original.isEmpty) return corrected;
    if (original == original.toUpperCase()) return corrected.toUpperCase();
    if (original[0] == original[0].toUpperCase()) {
      return corrected[0].toUpperCase() + corrected.substring(1);
    }
    return corrected;
  }
}
