/// Regelbasierte Entitätserkennung für OCR-Texte – vollständig offline,
/// ohne ML-Modelle oder Telemetrie.
///
/// Erkennt Händler, Datum, Summe/Preis, Produktkandidaten, Hersteller,
/// Garantiedauer und Seriennummern. Typische OCR-Verwechslungen
/// (O statt 0, l statt 1 …) und Trennzeichen-Varianten (1.234,56 / 1,234.56 /
/// 1'234.56) werden toleriert.
library;

import 'dart:math' as math;

class ProductCandidate {
  final String name;
  final String price;
  final String manufacturer;
  final double score;

  const ProductCandidate({
    required this.name,
    required this.price,
    this.manufacturer = '',
    this.score = 0,
  });
}

/// Gesamtergebnis einer Beleg-/Verpackungsanalyse.
class ReceiptExtraction {
  final String merchant;
  final String date;
  final String total;
  final List<ProductCandidate> products;
  final String manufacturer;
  final int? warrantyMonths;
  final String serial;
  final String quality; // good | medium | poor

  const ReceiptExtraction({
    this.merchant = '',
    this.date = '',
    this.total = '',
    this.products = const [],
    this.manufacturer = '',
    this.warrantyMonths,
    this.serial = '',
    this.quality = 'poor',
  });
}

class EntityExtractorRegex {
  final List<Map<String, dynamic>> stores;
  final List<String> manufacturers;

  const EntityExtractorRegex({
    this.stores = const [],
    this.manufacturers = const [],
  });

  // ── Muster ────────────────────────────────────────────────────────────

  static final RegExp _dateDmy = RegExp(r'(\d{1,2})[./-](\d{1,2})[./-](\d{2,4})');
  static final RegExp _dateIso = RegExp(r'(\d{4})-(\d{1,2})-(\d{1,2})');
  static final RegExp _dateCompact = RegExp(r'\b(\d{2})(\d{2})(\d{4})\b');
  static final RegExp _dateLoose =
      RegExp(r'[0-9OolISBZG]{1,2}[./-][0-9OolISBZG]{1,2}[./-][0-9OolISBZG]{2,4}');
  static final RegExp _amount = RegExp(
      r"\d{1,3}(?:[.,'\u2019\s]\d{3})*[.,]\d{2}|\d{1,6}[.,]\d{2}");
  static final RegExp _priceRegex =
      RegExp(r'(\d{1,6}[.,]\d{2})');
  static final RegExp _priceLoose =
      RegExp(r'[0-9OolISBZG]{1,6}[.,][0-9OolISBZG]{2}');

  /// Korrigiert OCR-Verwechslungen in einem Preis und normalisiert ihn.
  static String? _loosePriceToValue(String raw) {
    final fixed = raw
        .replaceAll(RegExp('[Oo]'), '0')
        .replaceAll(RegExp('[lI]'), '1')
        .replaceAll('S', '5')
        .replaceAll('B', '8')
        .replaceAll('Z', '2')
        .replaceAll('G', '6');
    if (!RegExp(r'^\d{1,6}[.,]\d{2}$').hasMatch(fixed)) return null;
    return normalizeAmount(fixed);
  }

  /// Zeichen, die OCR typischerweise verwechselt (Ziffer → Buchstabe).
  /// Erweiterte Matrix mit zusätzlichen häufigen OCR-Fehlern.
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
    // Zusätzliche häufige OCR-Verwechslungen
    '|': 'i',
    'I': 'l',
    '}': 'c',
    '{': 'c',
    ')': 'b',
    '(': 'b',
    '[': '(',
    ']': ')',
    '_': 'l',
    '-': '-',
  };

  /// Monatsnamen/-kürzel (de/en/fr/es) über die ersten 3 Buchstaben.
  static const Map<String, int> _monthPrefixes = {
    'jan': 1, 'fev': 2, 'feb': 2, 'mar': 3, 'apr': 4, 'abr': 4, 'avr': 4,
    'mai': 5, 'may': 5, 'jun': 6, 'jul': 7, 'jui': 7, 'aug': 8, 'ago': 8,
    'sep': 9, 'okt': 10, 'oct': 10, 'nov': 11, 'dez': 12, 'dec': 12,
    'dic': 12,
  };

  static const List<String> _dateKeywords = [
    'datum', 'date', 'kaufdatum', 'kauf', 'bought', 'purchase', 'fecha',
    'achat', 'bestelldatum', 'order date', 'rechnungsdatum', 'invoice date',
    'fecha de compra', 'lieferdatum',
    'datum:', 'date:', 'kaufdatum:', 'kauf:',
    'rechnungsdatum:', 'invoice date:',
    'zu zahlen', 'betrag zu zahlen',
  ];

  static const List<String> _totalKeywords = [
    'summe', 'gesamt', 'zu zahlen', 'endbetrag', 'total', 'total ttc',
    'net à payer', 'a payer', 'à payer', 'importe', 'total a pagar',
    'a pagar', 'amount due', 'grand total', 'balance', 'endtotal',
    'zwischensumme', 'subtotal', 'sous-total', 'endpreis', 'betrag',
    'sous-total', 'total tva', 'total taxe', 'total imposto',
    'total iva', 'imposto total', 'taxe totale', 'total a pagar',
    'costo total', 'costo final', 'precio final', 'precio total',
    'sum total', 'total sum', 'overall total',
  ];

  // ── Normalisierung ────────────────────────────────────────────────────

  /// Kleinschreibung, Akzente/Umlaute gefaltet, Whitespace vereinheitlicht.
  /// Nur für Vergleiche gedacht, nie für die Anzeige.
  static String fold(String s) {
    final lower = s.toLowerCase();
    final sb = StringBuffer();
    for (final ch in lower.split('')) {
      switch (ch) {
        case 'ä':
          sb.write('a');
          break;
        case 'ö':
          sb.write('o');
          break;
        case 'ü':
          sb.write('u');
          break;
        case 'é':
        case 'è':
        case 'ê':
        case 'ë':
          sb.write('e');
          break;
        case 'à':
        case 'â':
        case 'á':
          sb.write('a');
          break;
        case 'ç':
          sb.write('c');
          break;
        case 'ñ':
          sb.write('n');
          break;
        case 'í':
        case 'ì':
        case 'î':
          sb.write('i');
          break;
        case 'ó':
        case 'ò':
        case 'ô':
          sb.write('o');
          break;
        case 'ú':
        case 'ù':
        case 'û':
          sb.write('u');
          break;
        case 'ß':
          sb.write('ss');
          break;
        default:
          sb.write(ch);
      }
    }
    return sb.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Normalisiert OCR-Verwechslungen nur für den Vergleich (nie für Anzeige).
  static String _normalizeOcr(String s) {
    final folded = fold(s);
    final sb = StringBuffer();
    for (final ch in folded.split('')) {
      sb.write(_ocrConfusions[ch] ?? ch);
    }
    return sb.toString();
  }

  /// Normalisiert einen Betrag: 1.234,56 / 1,234.56 / 1'234.56 / 1 234,56
  /// → 1234.56 (Punkt als Dezimaltrenner).
  static String normalizeAmount(String raw) {
    var s = raw
        .replaceAll(RegExp(r"[\s'\u00A0\u2019]"), '')
        .replaceAll(RegExp(r'[^\d.,]'), '');
    if (s.isEmpty) return s;
    final lastDot = s.lastIndexOf('.');
    final lastComma = s.lastIndexOf(',');
    if (lastDot >= 0 && lastComma >= 0) {
      if (lastDot > lastComma) {
        s = s.replaceAll(',', ''); // 1,234.56
      } else {
        s = s.replaceAll('.', '').replaceAll(',', '.'); // 1.234,56
      }
    } else if (lastComma >= 0) {
      final frac = s.length - lastComma - 1;
      s = frac == 3 ? s.replaceAll(',', '') : s.replaceAll(',', '.');
    } else if (lastDot >= 0) {
      final frac = s.length - lastDot - 1;
      if (frac == 3) s = s.replaceAll('.', '');
    }
    return s;
  }

  // ── Gesamtanalyse ────────────────────────────────────────────────────

  ReceiptExtraction extract(String text, {bool documentMode = false}) {
    if (text.trim().isEmpty) return const ReceiptExtraction();

    final products = extractProducts(text);
    final merchant = extractMerchant(text, documentMode: documentMode) ?? '';
    final date = extractDate(text) ?? '';
    final total = extractAmount(text) ?? '';
    var manufacturer = extractManufacturer(text) ?? '';
    if (manufacturer.isEmpty && products.isNotEmpty) {
      final first = products.first.name.split(RegExp(r'\s+')).first;
      // Händlernamen nie als Hersteller übernehmen (z. B. "ALDI MOBILE …").
      final isStore = stores.any((s) {
        final name = fold(s['name'] as String? ?? '');
        if (name.isNotEmpty && name == fold(first)) return true;
        final variants = (s['variants'] as List?)?.cast<String>() ?? const [];
        return variants.any((v) => fold(v) == fold(first));
      });
      if (!isStore &&
          first.length >= 3 &&
          !_manufacturerStopWords.contains(fold(first)) &&
          RegExp(r'^[A-ZÄÖÜ]').hasMatch(first)) {
        manufacturer = first;
      }
    }
    final warranty = extractWarrantyMonths(text);
    final serial = extractSerial(text) ?? '';

    var found = 0;
    if (merchant.isNotEmpty) found++;
    if (date.isNotEmpty) found++;
    if (total.isNotEmpty) found++;
    if (products.isNotEmpty) found++;
    final quality = found >= 4
        ? 'good'
        : found >= 2
            ? 'medium'
            : 'poor';

    return ReceiptExtraction(
      merchant: merchant,
      date: date,
      total: total,
      products: products,
      manufacturer: manufacturer,
      warrantyMonths: warranty,
      serial: serial,
      quality: quality,
    );
  }

  // ── Händler ──────────────────────────────────────────────────────────

  String? extractMerchant(String text, {bool documentMode = false}) {
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return null;
    // Händlername steht auf Belegen im Kopf: die ersten 25 Zeilen prüfen.
    // Bewusst unabhängig von der Summenzone – ein frühes "Zwischensumme"
    // (z. B. Saldo oben) darf den Kopfbereich nicht abschneiden.
    final headLines = lines.take(25).toList();
    final head = headLines.join(' ').toLowerCase();

    // 1) Whitelist in den Kopfzeilen (längste Variante zuerst, bei
    //    Gleichstand die früheste im Text).
    final exact = <MapEntry<String, String>>[];
    final merged = <MapEntry<String, String>>[];
    final fuzzy = <MapEntry<String, String>>[];
    final foldedHead = fold(head);
    final normalizedHead = _normalizeOcr(head);
    final compactHead = normalizedHead.replaceAll(' ', '');
    for (final store in stores) {
      final name = store['name'] as String? ?? '';
      final variants = (store['variants'] as List?)?.cast<String>() ?? const [];
      for (final v in variants) {
        final variant = fold(v);
        if (variant.isEmpty) continue;
        final compactVariant = _normalizeOcr(variant).replaceAll(' ', '');
        if (_containsWord(foldedHead, variant) ||
            _containsWord(normalizedHead, _normalizeOcr(variant))) {
          exact.add(MapEntry(name, variant));
        } else if (compactVariant.length >= 4 &&
            compactHead.contains(compactVariant)) {
          // OCR hat ein Leerzeichen verschluckt ("ALDI SUISSE" -> "ALDISUISSE").
          merged.add(MapEntry(name, variant));
        } else if (compactVariant.length >= 5 &&
            _fuzzyContainsCompact(compactHead, compactVariant,
                variant.length >= 6 ? 2 : 1)) {
          fuzzy.add(MapEntry(name, variant));
        }
      }
    }
    final matches =
        exact.isNotEmpty ? exact : (merged.isNotEmpty ? merged : fuzzy);
    if (matches.isNotEmpty) {
      // Frühester Treffer im Kopf gewinnt (Händler steht oben), erst bei
      // Gleichstand die längere Variante.
      matches.sort((a, b) {
        final posA = foldedHead.indexOf(a.value);
        final posB = foldedHead.indexOf(b.value);
        if (posA != posB) return posA.compareTo(posB);
        return b.value.length.compareTo(a.value.length);
      });
      return matches.first.key;
    }

    // 2) Domain/URL-Zeilen (z. B. amazon.de, mediamarkt.ch).
    final domainPattern = RegExp(
        r'(?:www\.)?([a-z0-9\-]{3,})\.(?:de|ch|at|com|net|fr|es|co\.uk|it|nl|be)',
        caseSensitive: false);
    for (final line in headLines) {
      final dm = domainPattern.firstMatch(fold(line));
      if (dm == null) continue;
      final domain = dm.group(1)!;
      for (final store in stores) {
        final name = fold(store['name'] as String? ?? '');
        if (name.isEmpty) continue;
        if (domain.contains(name) || name.contains(domain)) return store['name'] as String;
      }
    }

    // 3) Rechtsform in den Kopfzeilen (Adresszeilen wie "9127 SL Peterzell"
    //    zählen nicht – sie beginnen mit einer Postleitzahl).
    //    Im Dokument-Modus wird der ganze Text geprüft (Firmenblock steht
    //    bei Rechnungen oft unten).
    final legalLines = documentMode ? lines : headLines;
    for (final line in legalLines) {
      if (RegExp(r'^\d').hasMatch(line.trim())) continue;
      if (_isDateLine(line)) continue;
      if (_hasLegalForm(fold(line))) {
        return _cleanMerchant(line);
      }
    }

    // 4) Erste sinnvolle Kopfzeile – nur im Kopfbereich (vor den Artikeln).
    final zones = _computeZones(lines);
    final headerLines = zones.itemStart > 0
        ? headLines.take(zones.itemStart).toList()
        : headLines;
    for (final line in headerLines) {
      final l = fold(line);
      if (l.length < 3) continue;
      if (RegExp(r'^\d').hasMatch(l)) continue;
      if (RegExp(r'\d{4,}').hasMatch(l) && !_hasLegalForm(l)) continue;
      if (RegExp(r'\d+[.,]\d{2}').hasMatch(l)) continue; // Preise/Summen
      if (_isSummaryLine(line)) continue;
      if (_headerJunk.any((j) => l.contains(j))) continue;
      if (RegExp(r'(strasse|str\.|weg|gasse|platz|allee)\s*\d').hasMatch(l)) continue;
      if (_dateDmy.hasMatch(l) || _dateIso.hasMatch(l)) continue;
      if (!RegExp(r'[a-z]{3,}').hasMatch(l)) continue;
      // Slogans/Sätze ("For mich und dich.") sind kein Händler.
      final words = line.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
      final lowerWords =
          words.where((w) => w == w.toLowerCase()).length;
      if (l.trim().endsWith('.') && !_hasLegalForm(l)) continue;
      if (words.length >= 3 && lowerWords >= words.length - 1) continue;
      // Firmennamen beginnen groß.
      if (!RegExp(r'^[A-ZÄÖÜÀ-Ý]').hasMatch(line.trim())) continue;
      // Nur firmenartige Zeilen: Rechtsform oder Domain – sonst lieber leer
      // lassen als einen Adress-/Grafik-Rest als Händler.
      final hasLegal = _hasLegalForm(l);
      final hasDomain =
          RegExp(r'\.(de|ch|at|com|fr|es|it|nl|be|net|co\.uk)\b').hasMatch(l);
      if (!hasLegal && !hasDomain) continue;
      return _cleanMerchant(line);
    }
    return null;
  }

  static const Set<String> _headerJunk = {
    'kassenbon', 'quittung', 'rechnung', 'beleg', 'filiale', 'willkommen',
    'welcome', 'bienvenue', 'bienvenido', 'receipt', 'invoice', 'ticket',
    'kunde', 'customer', 'client', 'cliente', 'tel', 'telefon', 'phone',
    'fax', 'adresse', 'address', 'direccion', 'ust-id', 'uid', 'mwst',
    'postfach', 'service', 'hotline', 'artikel', 'artículo', 'artikelnummer',
  };

  /// Häufige Wörter, die nie als Hersteller übernommen werden.
  static const Set<String> _manufacturerStopWords = {
    'sie', 'du', 'der', 'die', 'das', 'den', 'dem', 'ein', 'eine', 'ihr',
    'ihre', 'for', 'fur', 'für', 'you', 'your', 'the', 'and', 'und', 'pour',
    'vous', 'votre', 'para', 'usted', 'su', 'el', 'la', 'los', 'las', 'le',
    'les', 'merci', 'danke', 'thank', 'gracias', 'total', 'summe', 'preis',
    'aktion', 'menge', 'artikel', 'rabatt', 'sparen', 'save',
  };

  static bool _hasLegalForm(String lower) {
    // Rechtsformen nur als eigenständige Wörter, nicht als Teilstring
    // (sonst würde z. B. "Samsung" als "SA" erkannt).
    return RegExp(
            r'(^|[\s.,(])(gmbh|ag|kg|ohg|gbr|ltd|llc|inc|plc|corp|sa|sarl|sas|sl|s\.l\.|bv|nv|spa|srl|s\.a\.|ltda|e\.k\.|ek)([\s.,)]|$)')
        .hasMatch(lower);
  }

  static String _cleanMerchant(String s) {
    var v = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    final ci = v.indexOf(RegExp(r'[:：]'));
    if (ci != -1 && ci < v.length - 1) v = v.substring(ci + 1).trim();
    if (v.length > 30) v = v.substring(0, 30).trim();
    return v;
  }

  // ── Datum ────────────────────────────────────────────────────────────

  /// Toleranter Schlüsselwort-Treffer: erkennt auch OCR-fehlerhafte
  /// Schreibweisen wie „PRES" → „preis" oder „TOTAI" → „total".
  static bool _hasKeyword(List<String> keywords, String line) {
    final folded = fold(line);
    final tokens = folded
        .split(RegExp(r'[^a-zà-ÿ0-9]+'))
        .where((t) => t.length >= 3)
        .toList();
    for (final k in keywords) {
      final keyword = fold(k);
      if (keyword.isEmpty) continue;
      if (_containsWord(folded, keyword)) return true;
      if (keyword.contains(' ')) continue; // Phrasen nur exakt
      final maxDist = keyword.length >= 6 ? 2 : 1;
      for (final t in tokens) {
        if ((t.length - keyword.length).abs() > maxDist) continue;
        if (_boundedLevenshtein(t, keyword, maxDist) <= maxDist) return true;
      }
    }
    return false;
  }

  /// Zählt Wechsel zwischen Groß- und Kleinschreibung (Buchstaben).
  static int _caseTransitions(String s) {
    var count = 0;
    bool? lastUpper;
    for (final ch in s.split('')) {
      if (!RegExp(r'[A-Za-zÀ-ÿ]').hasMatch(ch)) continue;
      final upper = ch == ch.toUpperCase();
      if (lastUpper != null && upper != lastUpper) count++;
      lastUpper = upper;
    }
    return count;
  }

  /// Enthält der Text eine bekannte Marke?
  bool _hasBrand(String s) {
    final lower = fold(s);
    for (final b in manufacturers) {
      final fb = fold(b);
      if (fb.length <= 2
          ? s.contains(b.toUpperCase())
          : _containsWord(lower, fb)) {
        return true;
      }
    }
    return false;
  }

  String? extractDate(String text) {
    final lines = text.split(RegExp(r'\r?\n'));
    String? fallback;
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final hasKeyword = _hasKeyword(_dateKeywords, line);

      final candidate = _findDateInLine(line);
      if (candidate == null) continue;
      if (_isPlausibleDate(candidate)) {
        if (hasKeyword) return candidate;
        fallback ??= candidate;
      }
    }
    return fallback;
  }

  static String? _findDateInLine(String line) {
    // ISO: 2026-12-05 / 2026.12.05
    final iso = _dateIso.firstMatch(line);
    if (iso != null) {
      return _formatDate(iso.group(3)!, iso.group(2)!, iso.group(1)!);
    }

    // Monatsnamen: "5 de diciembre de 2026", "5 déc. 2026", "Dec 5, 2026"
    final named = _findNamedDate(line);
    if (named != null) return named;

    // TT.MM.JJJJ – auch innerhalb von Codes suchen ("...9253/23.09.2026/..."):
    // ungültige Treffer überspringen und ab der nächsten Position weitersuchen.
    var offset = 0;
    while (offset < line.length) {
      final m = _dateDmy.firstMatch(line.substring(offset));
      if (m == null) break;
      final d = int.tryParse(m.group(1)!);
      final mo = int.tryParse(m.group(2)!);
      if (d != null && mo != null && d >= 1 && d <= 31 && mo >= 1 && mo <= 12) {
        return _formatDate(m.group(1)!, m.group(2)!, m.group(3)!);
      }
      offset += m.start + 1;
    }

    // Kompakt: 05122026 (nur bei 8 Ziffern mit plausiblen Werten)
    final compact = _dateCompact.firstMatch(line);
    if (compact != null) {
      final d = int.tryParse(compact.group(1)!) ?? 0;
      final mo = int.tryParse(compact.group(2)!) ?? 0;
      final y = int.tryParse(compact.group(3)!) ?? 0;
      if (d >= 1 && d <= 31 && mo >= 1 && mo <= 12 && y >= 2000) {
        return _formatDate(compact.group(1)!, compact.group(2)!, compact.group(3)!);
      }
    }

    // OCR-korrigierter Versuch (O→0, l→1 …)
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

  static String? _findNamedDate(String line) {
    final folded = fold(line);
    // Tag Monat Jahr
    final dmy = RegExp(
            r'(\d{1,2})[.\s]*(?:de|del|of|er|\.)?\s*([a-z]{3,12})\.?,?\s*(?:de\s+|del\s+|of\s+)?(\d{2,4})')
        .allMatches(folded);
    for (final m in dmy) {
      final month = _monthPrefixes[m.group(2)!.substring(0, 3)];
      if (month != null) {
        return _formatDate(m.group(1)!, '$month', m.group(3)!);
      }
    }
    // Monat Tag Jahr (US)
    final mdy = RegExp(r'([a-z]{3,12})\.?\s+(\d{1,2}),?\s+(\d{4})')
        .allMatches(folded);
    for (final m in mdy) {
      final month = _monthPrefixes[m.group(1)!.substring(0, 3)];
      if (month != null) {
        return _formatDate(m.group(2)!, '$month', m.group(3)!);
      }
    }
    return null;
  }

  static bool _isPlausibleDate(String ddMMyyyy) {
    final parts = ddMMyyyy.split('.');
    if (parts.length != 3) return false;
    final d = int.tryParse(parts[0]) ?? 0;
    final m = int.tryParse(parts[1]) ?? 0;
    final y = int.tryParse(parts[2]) ?? 0;
    if (d < 1 || d > 31 || m < 1 || m > 12) return false;
    final now = DateTime.now();
    if (y > now.year) return false;
    if (y < now.year - 15) return false;
    return true;
  }

  static String _formatDate(String d, String mo, String y) {
    final dd = d.padLeft(2, '0');
    final mm = mo.padLeft(2, '0');
    final yy = y.length == 2 ? '20$y' : y.padLeft(4, '0');
    return '$dd.$mm.$yy';
  }

  // ── Betrag / Summe ───────────────────────────────────────────────────

  String? extractAmount(String text) {
    final lines = text.split(RegExp(r'\r?\n'));

    // 1) Summenzeilen über Schlüsselwörter (OCR-tolerant, z. B. PRES/TOTAI).
    final totalValues = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!_hasKeyword(_totalKeywords, line)) continue;
      var amounts = _amountsInLine(line);
      // Betrag steht in der Folgezeile ("TOTAL CHF" / "90.95").
      if (amounts.isEmpty && i + 1 < lines.length) {
        amounts = _amountsInLine(lines[i + 1]);
      }
      totalValues.addAll(amounts);
    }
    if (totalValues.isNotEmpty) {
      return _largest(totalValues);
    }

    // 2) Beträge mit Währungssymbol.
    final withCurrency = <String>[];
    for (final line in lines) {
      final lower = line.toLowerCase();
      final hasCurrency = lower.contains('€') ||
          lower.contains('chf') ||
          lower.contains('eur') ||
          lower.contains(r'$') ||
          lower.contains('£');
      if (!hasCurrency) continue;
      withCurrency.addAll(_amountsInLine(line));
    }
    if (withCurrency.isNotEmpty) return _largest(withCurrency);

    // 3) Größter Dezimalwert.
    final all = <String>[];
    for (final line in lines) {
      all.addAll(_amountsInLine(line));
    }
    return all.isEmpty ? null : _largest(all);
  }

  static final RegExp _amountLoose =
      RegExp(r'[0-9OolISBZG]{1,6}[.,][0-9OolISBZG]{2}');

  /// Alle Beträge einer Zeile – auch mit OCR-Verwechslungen
  /// (z. B. "23,4S" → 23.45). Datumsbestandteile (z. B. "05.12") werden
  /// vorher entfernt, damit ein Kaufdatum nie als Preis zählt.
  static List<String> _amountsInLine(String line) {
    final cleaned = line
        .replaceAll(_dateIso, ' ')
        .replaceAll(_dateDmy, ' ')
        .replaceAll(_dateCompact, ' ')
        .replaceAll(_dateLoose, ' ');
    final out = <String>[];
    for (final m in _amount.allMatches(cleaned)) {
      final v = normalizeAmount(m.group(0)!);
      if (v.isNotEmpty) out.add(v);
    }
    if (out.isEmpty) {
      for (final m in _amountLoose.allMatches(cleaned)) {
        final fixed = m
            .group(0)!
            .replaceAll(RegExp('[Oo]'), '0')
            .replaceAll(RegExp('[lI]'), '1')
            .replaceAll('S', '5')
            .replaceAll('B', '8')
            .replaceAll('Z', '2')
            .replaceAll('G', '6');
        if (RegExp(r'^\d{1,6}[.,]\d{2}$').hasMatch(fixed)) {
          out.add(normalizeAmount(fixed));
        }
      }
    }
    return out;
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

  // ── Hersteller ──────────────────────────────────────────────────────

  String? extractManufacturer(String text) {
    final normalizedText = _normalizeOcr(text);
    for (final man in manufacturers) {
      final m = man.toLowerCase().trim();
      if (m.isEmpty) continue;
      final String canonical =
          m.length <= 2 ? man.toUpperCase() : man[0].toUpperCase() + man.substring(1);

      // Wortgrenzen-Suche im Originaltext (erhält die Original-Schreibweise).
      final RegExp re;
      if (m.length <= 2) {
        re = RegExp(
            '(^|[^A-Za-z])(${RegExp.escape(canonical)})([^A-Za-z]|\$)');
      } else {
        re = RegExp(
            '(^|[^a-z0-9])(${RegExp.escape(m)})([^a-z0-9]|\$)',
            caseSensitive: false);
      }
      final match = re.firstMatch(text);
      if (match != null) {
        return match.group(2);
      }
      // Toleranter Vergleich mit OCR-Verwechslungen (nur längere Marken).
      if (m.length >= 4 && _containsWord(normalizedText, _normalizeOcr(m))) {
        return canonical;
      }
    }
    return null;
  }

  // ── Produkte ────────────────────────────────────────────────────────

  List<ProductCandidate> extractProducts(String text) {
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isEmpty) return const [];

    // ── Zonen: Kopf → Artikel → Fuß (Summe/Zahlung/Barcode) ────────────
    final zones = _computeZones(lines);
    final itemStart = zones.itemStart;
    final zoneEnd = zones.zoneEnd;

    final candidates = <ProductCandidate>[];
    final seen = <String>{};
    String? pendingName;

    void add(String rawName, String rawPrice) {
      var name = rawName
          .replaceFirst(
              RegExp(
                  r'^(name|produkt|product|artikel|item|bezeichnung|descripcion|description)\s*[:：]?\s*',
                  caseSensitive: false),
              '')
          .replaceAll(RegExp(r'\b\d+\s*[xX*]\s*\d+[.,]\d{2}\b'), '')
          .replaceAll(RegExp(r'\b\d+\s*[xX*]\b'), '')
          .replaceAll(RegExp(r'\b\d+\s*(stk|st\.|pcs|pièces|piezas|ud\.?)\b',
              caseSensitive: false), '')
          .replaceAll(RegExp(r'\b(EAN|SKU|Art\.?-?Nr\.?|GTIN)\s*[:#]?\s*\d+\b',
              caseSensitive: false), '')
          // EAN/GTIN/Artikelnummern (8–13 Ziffern) nie als Produktname.
          .replaceAll(RegExp(r'\b\d{8,13}\b'), '')
          .replaceAll(RegExp(r'^\d{5,}\s+'), '')
          .replaceAll(RegExp(r'^[\d.\-•*#|/\s]+'), '')
          .trim();
      if (name.length < 3) return;

      // Strikte sprachliche Plausibilität (echte Wörter, Vokal, Verhältnis).
      if (!_isValidProductName(name)) return;

      final lower = fold(name);
      if (_hasLegalForm(lower)) return;
      if (RegExp(r'(strasse|str\.|weg|gasse|platz|allee)\s*\d').hasMatch(lower)) {
        return;
      }
      // Ausschlusswörter als ganze Wörter prüfen ("bar" darf "Soundbar"
      // nicht ausschließen, "phone" nicht "iPhone").
      for (final w in _productExcludes) {
        final fw = fold(w);
        final hit = RegExp(r'^[a-z0-9]+$').hasMatch(fw)
            ? _containsWord(lower, fw)
            : lower.contains(fw);
        if (hit) return;
      }

      final price = normalizeAmount(rawPrice);
      // Abgeschnittene Fragmente ("Monate Garantio (") sind keine Namen.
      if (RegExp(r'[\(\-\u2013]$').hasMatch(name.trim())) return;
      // Zeichensalat aus Grafiken: unnatürlich viele Groß-/Klein-Wechsel
      // ("c81GaY0owb"), echte Produktnamen haben gleichmäßige Schreibung.
      final letterCount =
          RegExp(r'[A-Za-zÀ-ÿ]').allMatches(name).length;
      if (letterCount > 0 && _caseTransitions(name) / letterCount > 0.4) {
        return;
      }
      // Domains/URLs sind keine Produktnamen (z. B. "digitec.ch").
      if (RegExp(r'\.(ch|de|at|com|net|org|fr|es|it|nl|be)\b',
              caseSensitive: false)
          .hasMatch(name)) {
        return;
      }
      final key = '$lower|$price';
      if (seen.contains(key)) return;
      seen.add(key);

      String man = '';
      for (final brand in manufacturers) {
        final b = fold(brand);
        if (b.length <= 2
            ? name.contains(brand.toUpperCase())
            : _containsWord(lower, b)) {
          man = brand[0].toUpperCase() + brand.substring(1);
          break;
        }
      }

      // Ranking: Marke, Modell-Token, Preis, Länge.
      var score = 0.0;
      if (man.isNotEmpty) score += 0.8;
      if (RegExp(r'[A-Za-z]{2,}[\-]?\d{2,}[A-Za-z0-9]*').hasMatch(name)) {
        score += 0.2;
      }
      final priceVal = double.tryParse(price) ?? 0;
      score += (priceVal / 1000).clamp(0.0, 0.2);
      score += (name.length / 60).clamp(0.0, 0.2);

      candidates.add(ProductCandidate(
        name: name,
        price: price,
        manufacturer: man,
        score: score,
      ));
    }

    for (var i = itemStart; i < zoneEnd; i++) {
      final line = lines[i];
      if (_dateDmy.hasMatch(line) || _dateIso.hasMatch(line)) {
        pendingName = null;
        continue;
      }
      if (_isBarcodeLine(line)) {
        pendingName = null;
        continue;
      }
      final matches = _priceRegex.allMatches(line).toList();

      // OCR hat den Preis verfälscht (z. B. "l,29")? Tolerant nachbessern,
      // damit die Produktzeile nicht verloren geht.
      if (matches.isEmpty) {
        final loose = _priceLoose.allMatches(line).toList();
        if (loose.isNotEmpty) {
          final val = _loosePriceToValue(loose.last.group(0)!);
          final before = line.substring(0, loose.first.start).trim();
          if (val != null && before.length >= 3) {
            add(before, val.replaceAll('.', ','));
            pendingName = null;
            continue;
          }
        }
      }
      // Reine Preiszeile (z. B. "899,00"): Name aus der Vorzeile.
      if (matches.length == 1 && _isPurePriceLine(line)) {
        if (pendingName != null) {
          add(pendingName, matches.first.group(1)!);
          pendingName = null;
        }
        continue;
      }

      if (_isNonProductLine(line) || _isSummaryLine(line)) {
        pendingName = null;
        continue;
      }

      if (matches.isEmpty) {
        if (_looksLikeProductText(line)) {
          // Eine Zeile mit bekannter Marke nicht durch Müll ersetzen.
          final oldHasBrand = _hasBrand(pendingName ?? '');
          final newHasBrand = _hasBrand(line);
          if (!(oldHasBrand && !newHasBrand)) pendingName = line;
        }
        continue;
      }

      // Preis am Zeilenende ist der Zeilensumme am nächsten.
      final price = matches.last.group(1)!;
      final before = line.substring(0, matches.first.start).trim();
      if (before.isEmpty) {
        if (pendingName != null) {
          add(pendingName, price);
          pendingName = null;
        }
      } else if (_hasKeyword(_priceLabelKeywords, before)) {
        // Preis-Label (z. B. "PRES 9,50") ist kein Produkt.
        pendingName = null;
      } else {
        // Kurzer/Müll-Text vor dem Preis (z. B. "1m 3.50"): Produktname aus
        // der Vorzeile übernehmen ("Cantadou Knoblauch" + "3.50").
        final beforeLetters =
            RegExp(r'[A-Za-zÀ-ÿ]').allMatches(before).length;
        if (beforeLetters < 3 && pendingName != null) {
          add(pendingName, price);
        } else {
          add(before, price);
        }
        pendingName = null;
      }
    }

    candidates.sort((a, b) => b.score.compareTo(a.score));
    return candidates;
  }

  /// Berechnet Artikel-Zone (Start) und Fuß-Zone (Ende) eines Belegs.
  static ({int itemStart, int zoneEnd}) _computeZones(List<String> lines) {
    final dateIdx = lines.indexWhere(_isDateLine);
    // Erste echte Artikelzeile (Text + Preis, keine Summen-/Datumszeile).
    var firstPriced = -1;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (_isSummaryLine(line)) continue;
      // Datumszeilen sehen wie Preise aus ("23.09.2026") – überspringen.
      if (_isDateLine(line)) continue;
      // Reine Preiszeilen zählen als Artikelzeile (Name in der Zeile davor),
      // andere Nicht-Produkt-Zeilen (IDs, Metadaten) nicht.
      if (_isNonProductLine(line) && !_isPurePriceLine(line)) continue;
      if (_priceRegex.hasMatch(line)) {
        firstPriced = i;
        break;
      }
    }
    // Summen-Marker erst nach Kopf/Datum/erstem Artikel suchen – sonst
    // würden UID-Zeilen im Kopf den Artikelbereich abschneiden.
    final searchStarts = <int>[
      if (dateIdx >= 0) dateIdx,
      if (firstPriced >= 0) firstPriced,
    ];
    final searchFrom =
        searchStarts.isEmpty ? 0 : searchStarts.reduce(math.min);
    final summaryStart = _findSummaryStart(lines, from: searchFrom);
    final zoneEnd = summaryStart >= 0 ? summaryStart : lines.length;

    var itemStart = 0;
    if (firstPriced >= 0 && (dateIdx < 0 || firstPriced < dateIdx)) {
      // Produktzeile vor der Datumszeile: zwei Zeilen davor beginnen
      // (mehrzeilige Produktnamen).
      itemStart = math.max(0, firstPriced - 2);
    } else if (dateIdx >= 0 && dateIdx < zoneEnd) {
      // Artikel beginnen nach der Datumszeile im Kopf.
      itemStart = dateIdx + 1;
    }
    return (itemStart: itemStart, zoneEnd: zoneEnd);
  }

  /// Öffentlich: Index der ersten Fuß-Zeile im Roh-Text (oder -1).
  /// Wird genutzt, um z. B. die Rechtschreibprüfung nur auf Kopf-/Artikel-
  /// zeilen anzuwenden.
  static int findSummaryLineIndex(String text) {
    final raw = text.split('\n');
    final indexes = <int>[];
    final lines = <String>[];
    for (var i = 0; i < raw.length; i++) {
      final t = raw[i].trim();
      if (t.isEmpty) continue;
      indexes.add(i);
      lines.add(t);
    }
    if (lines.isEmpty) return -1;
    final zones = _computeZones(lines);
    if (zones.zoneEnd >= lines.length) return -1;
    return indexes[zones.zoneEnd];
  }

  /// Erste Zeile der Fuß-Zone (Summe/Zahlung/Steuer oder Barcode),
  /// gesucht ab [from]. Nur starke Marker beenden die Artikel-Zone –
  /// Metadaten wie UID/Tel/Filiale (die auch im Kopf stehen können) nicht.
  static int _findSummaryStart(List<String> lines, {required int from}) {
    for (var i = from; i < lines.length; i++) {
      final line = lines[i];
      // Datumszeilen sind kein Summen-Marker (01.12.2026 sieht wie ein Preis aus).
      if (_isDateLine(line)) continue;
      if (i > from + 2 && _isBarcodeLine(line)) return i;
      final lower = fold(line);
      final isMarker =
          _zoneEndWords.any((w) => _containsWord(lower, fold(w)));
      if (isMarker && _priceRegex.hasMatch(line)) return i;
    }
    return -1;
  }

  /// Starke Marker, ab denen die Artikel-Zone endet.
  static const List<String> _zoneEndWords = [
    'summe', 'total', 'zwischensumme', 'subtotal', 'sous-total', 'montant',
    'importe', 'gesamt', 'gesamtsumme', 'endsumme', 'endbetrag', 'endtotal',
    'zu zahlen', 'zu bezahlen', 'a payer', 'amount due', 'grand total',
    'balance', 'total ttc', 'total a pagar',
    'mwst', 'mehrwertsteuer', 'ust', 'vat', 'tax', 'tva', 'iva',
    'gegeben', 'bezahlt', 'paid', 'zahlung', 'payment',
    'bar', 'bargeld', 'cash', 'karte', 'card', 'ec-karte', 'maestro',
    'visa', 'mastercard', 'twint', 'apple pay', 'google pay',
    'ruckgeld', 'wechselgeld', 'change', 'monnaie', 'cambio', 'especes',
    'prix total', 'total price', 'total amount',
    'costo total', 'precio total', 'prezzo totale',
    'coût total', 'totaal bedrag', 'kokonaisuus',
    'custo total', 'total acumulado', '總額', '小計', '小計 subtotal',
  ];

  /// Datumszeile (strikt oder mit Datums-Schlüsselwort + toleranter Form).
  static bool _isDateLine(String line) {
    if (_dateDmy.hasMatch(line) || _dateIso.hasMatch(line)) return true;
    final lower = fold(line);
    final hasKeyword = ['datum', 'date', 'fecha', 'achat', 'uhrzeit', 'heure', 'hora']
        .any((k) => lower.contains(k));
    return hasKeyword && _dateLoose.hasMatch(line);
  }

  /// Sprachliche Plausibilität eines Produktnamens: echte Wörter mit
  /// mindestens einem Vokal, sinnvolles Buchstaben-/Ziffern-Verhältnis,
  /// kein Zeichensalat.
  static bool _isValidProductName(String name) {
    final l = fold(name);
    final letters = RegExp(r'[a-z]').allMatches(l).length;
    final digits = RegExp(r'\d').allMatches(l).length;
    final symbols = RegExp(r'[^\w\s]').allMatches(l).length;
    if (letters < 3) return false;
    if (letters / (letters + digits) < 0.5) return false;
    if (symbols > letters) return false;
    // Mindestens ein Vokal (gegen Konsonanten-Rauschen wie "XQZTR BNFG").
    if (!RegExp(r'[aeiouyàéèêëîïôûùüä]').hasMatch(l)) return false;
    return true;
  }

  /// Barcode-Balken, Trennlinien oder reine Nummernfolgen (EAN/GTIN/IDs).
  static bool _isBarcodeLine(String line) {
    final t = line.trim();
    if (RegExp(r'^[-=_*#~.\s]{4,}$').hasMatch(t)) return true;
    if (RegExp(r'^[|Il1\[\]{}<>/\\\s]{6,}$').hasMatch(t)) return true;
    if (RegExp(r'^\d{8,}$').hasMatch(t)) return true;
    return false;
  }

  /// Zeile, die überwiegend ein Code ist (EAN, SKU, Seriennummer).
  static bool _isCodeLine(String line) {
    if (RegExp(r'\b(EAN|SKU|GTIN|Art\.?-?Nr\.?|Seriennummer|Serial)\b',
            caseSensitive: false)
        .hasMatch(line)) {
      return true;
    }
    if (RegExp(r'\b\d{8,13}\b').hasMatch(line)) return true;
    return false;
  }

  static const List<String> _productExcludes = [
    // Summen / Rundung / Anpassungen
    'summe', 'total', 'subtotal', 'zwischensumme', 'gesamt', 'endbetrag',
    'endsumme', 'gesamtsumme', 'endtotal',
    'montant', 'importe', 'rundung', 'rappenrundung', 'rounding', 'arrondi',
    'redondeo', 'differenz', 'saldo', 'balance',
    // Steuern / Pfand
    'mwst', 'mehrwertsteuer', 'ust', 'tax', 'steuer', 'vat', 'tva', 'iva',
    'pfand', 'depot', 'leergut',
    // Zahlungsarten / Rückgeld
    'bar', 'bargeld', 'cash', 'karte', 'card', 'ec', 'maestro', 'visa',
    'mastercard', 'twint', 'apple pay', 'google pay', 'rückgeld',
    'wechselgeld', 'change', 'monnaie', 'cambio', 'gegeben', 'bezahlt',
    'especes', 'espèces', 'carte', 'zahlung', 'payment',
    // Rabatte / Loyalty
    'rabatt', 'discount', 'remise', 'descuento', 'cumulus', 'superpunkte',
    'payback', 'coupon', 'gutschein', 'aktion', 'garantie', 'monate',
    'monat', 'jahre', 'jahr', 'years', 'months',
    'sie sparen', 'you save', 'vous economisez', 'ahorra',
    // Metadaten / Footer
    'kassenbon', 'beleg', 'bon', 'quittung', 'receipt', 'ticket',
    'rechnung', 'invoice', 'factura', 'datum', 'date', 'fecha', 'uhrzeit',
    'heure', 'hora', 'filiale', 'kassier', 'tel', 'telefon', 'phone', 'fax',
    'iban', 'uid', 'che-', 'kasse', 'kassen',
    'trinkgeld', 'tip', 'danke', 'merci', 'gracias', 'thank you',
    'auf wiedersehen', 'a bientot', 'hasta luego',
    // Zusätzliche Ausschlusswörter
    'barcode', 'ean', 'gtin', 'seriennummer', 'serial', 'modell',
    'modellnummer', 'artikelnummer', 'articlenr', 'ean code',
    'pzn', 'mpn', 'upc', 'sku', 'skunummer',
    'postfach', 'postal', 'adresse', 'street', 'straße',
    'unternehmen', 'company', 'firma', 'business',
    'kontakt', 'contact', 'info', 'hotline', 'service',
];

  /// Zeile besteht (nahezu) nur aus einem Preis.
  static bool _isPurePriceLine(String line) {
    return RegExp(r'^[^\w]{0,3}\d{1,6}[.,]\d{2}\s*[€$]?\s*[A-Za-z*%]{0,3}$')
        .hasMatch(line.trim());
  }

  /// Typische Summen-/Zahlungszeilen, die nie ein Produkt sind.
  static bool _isSummaryLine(String line) {
    final lower = fold(line);
    const words = [
      'total', 'summe', 'zwischensumme', 'subtotal', 'sous-total', 'mwst',
      'ust', 'tax', 'tva', 'iva', 'gegeben', 'zahlung', 'payment', 'bezahlt',
      'paid', 'rückgeld', 'wechselgeld', 'change', 'monnaie', 'cambio',
      'bar', 'karte', 'card', 'visa', 'mastercard', 'maestro', 'ec-karte',
      'rabatt', 'discount', 'remise', 'descuento', 'gutschein', 'coupon',
      'pfand', 'deposit', 'netto', 'brutto', 'gratis', 'free', 'kassenbon',
      'beleg', 'rechnung', 'receipt', 'invoice', 'quittung', 'datum', 'date',
      'uhrzeit', 'time', 'kasse', 'kassen', 'uid', 'tse', 'signatur',
      'seriennummer', 'terminal', 'transaktion', 'transaction',
      'authorization', 'genehmigung', 'kartenzahlung', 'trinkgeld', 'tip',
      'kunde', 'customer', 'filiale', 'danke', 'merci', 'gracias',
      'thank you', 'auf wiedersehen', 'a bientot', 'hasta luego',
      // Rundung / Anpassungen
      'rundung', 'rappenrundung', 'rounding', 'arrondi', 'redondeo',
      'differenz', 'montant', 'importe', 'gesamt', 'endbetrag',
      'mehrwertsteuer', 'vat', 'depot', 'leergut', 'bargeld', 'twint',
      'apple pay', 'google pay', 'especes', 'cumulus', 'superpunkte',
      'payback', 'aktion', 'kassier', 'che-', 'zu zahlen', 'zu bezahlen',
      'a payer', 'amount due', 'grand total', 'balance', 'endsumme',
      'gesamtsumme', 'endtotal', 'importe total', 'total a pagar',
      'rechnungsbetrag', 'zahlbar', 'zahlbetrag', 'gesamtbetrag',
      'montant total', 'total factura', 'bezahlt', 'paid',
    ];
    return words.any((w) {
      final fw = fold(w);
      return lower == fw ||
          lower.startsWith('$fw ') ||
          lower.startsWith('$fw:') ||
          lower.startsWith('$fw.') ||
          lower.contains(' $fw ') ||
          lower.contains(' $fw:');
    });
  }

  /// Nicht-Produkt-Zeilen (Zahlung, Steuer, Metadaten).
  static bool _isNonProductLine(String line) {
    final l = fold(line);
    const junk = [
      'total', 'summe', 'zwischensumme', 'subtotal', 'mwst', 'ust', 'ust-id',
      'tax', 'bar', 'karte', 'card', 'cash', 'rückgeld', 'change', 'wechselgeld',
      'rabatt', 'discount', 'pfand', 'deposit', 'datum', 'date', 'uhrzeit',
      'time', 'kassen', 'kasse', 'bon', 'beleg', 'nr.', 'nr ', 'id:', 'uid',
      'tel', 'telefon', 'phone', 'fax', 'iban', 'bic', 'swift', 'kreditkarte',
      'credit-card', 'mastercard', 'visa', 'rest', 'difference',
      'geld-zurück', 'cashback', 'coupon', 'gutschein',
    ];
    for (final j in junk) {
      if (l == j ||
          l.startsWith('$j ') ||
          l.startsWith('$j:') ||
          l.startsWith('$j.') ||
          l.contains(' $j ') ||
          l.contains(' $j:')) {
        return true;
      }
    }
    if (RegExp(r'^[\d\s\-\.]+$').hasMatch(line.trim())) return true;
    if (RegExp(r'^\d{1,6}[.,]\d{2}\s*€?\$?$').hasMatch(line.trim())) return true;
    return false;
  }

  static bool isLabelLine(String s) {
    final l = fold(s);
    return l.contains('date') ||
        l.contains('datum') ||
        l.contains('price') ||
        l.contains('preis') ||
        l.contains('bought') ||
        l.contains('gekauft') ||
        l.contains('store') ||
        l.contains('kauf') ||
        l.contains('hersteller') ||
        l.contains('manufacturer') ||
        l.contains('fabricant') ||
        l.contains('fabricante') ||
        l.contains('total') ||
        l.contains('summe') ||
        l.contains('mwst') ||
        l.contains('tax') ||
        l.contains('receipt') ||
        l.contains('kassenbon') ||
        l.contains('subtotal') ||
        l.contains('tva') ||
        l.contains('iva') ||
        l.contains('recibo') ||
        l.contains('factura');
  }

  static const List<String> _priceLabelKeywords = [
    'preis', 'price', 'prix', 'precio', 'total', 'summe', 'betrag',
    'montant', 'importe', 'amount', 'gesamt',
    'subtotal', 'subtotal', 'zwischensumme', 'sous-total',
    'endbetrag', 'endprice', 'end total', 'betalningskrav',
    'pay now', 'to pay', 'belopp', 'sum', 'totalbelopp',
  ];

  /// Sieht wie eine Produktbezeichnung aus (kein Müll, kein Datum, kein Preis).
  static bool _looksLikeProductText(String line) {
    final l = line.trim();
    if (l.length < 3 || l.length > 60) return false;
    // Slogans/Sätze enden mit Punkt – keine Produktnamen.
    if (l.endsWith('.') && !RegExp(r'\d').hasMatch(l)) return false;
    if (_priceRegex.hasMatch(l)) return false;
    if (isLabelLine(l)) return false;
    if (_isBarcodeLine(l)) return false;
    if (_isCodeLine(l)) return false;
    if (_hasKeyword(_priceLabelKeywords, l)) return false;
    if (RegExp(r'^[\d\s\-\.*#/:]+$').hasMatch(l)) return false;
    if (_dateDmy.hasMatch(l) || _dateIso.hasMatch(l)) return false;
    if (!_isValidProductName(l)) return false;
    return true;
  }

  // ── Garantiedauer ───────────────────────────────────────────────────

  /// Erkennt „2 Jahre Garantie", „24 Monate", „2 years warranty",
  /// „garantie 2 ans", „garantía 2 años" → Monate. Nur bei eindeutigem
  /// Garantie-Kontext.
  int? extractWarrantyMonths(String text) {
    final lower = fold(text);
    final hasWarrantyWord = RegExp(
            r'garant|warrant|gewahrleistung|gwarantie|warranty')
        .hasMatch(lower);
    if (!hasWarrantyWord) return null;

    final months = RegExp(r'(\d{1,3})\s*(monat|monate|months?|mois|meses|mes)\b')
        .firstMatch(lower);
    if (months != null) {
      final v = int.tryParse(months.group(1)!);
      if (v != null && v > 0 && v <= 120) return v;
    }
    final years =
        RegExp(r'(\d{1,2})\s*(jahr|jahre|years?|ans?|años?|ano)\b')
            .firstMatch(lower);
    if (years != null) {
      final v = int.tryParse(years.group(1)!);
      if (v != null && v > 0 && v <= 10) return v * 12;
    }
    return null;
  }

  // ── Seriennummer / Modell ──────────────────────────────────────────

  String? extractSerial(String text) {
    final patterns = [
      RegExp(
          r'(?:S/?N|SN|Seriennummer|Serial(?: ?(?:No|Number|Nr))?|N[°º] de s[ée]rie|N[º°] de serie)\s*[:#]?\s*([A-Z0-9][A-Z0-9\-]{4,})',
          caseSensitive: false),
      RegExp(r'(?:Modell|Model|Mod[eè]le|Modelo)\s*[:#]?\s*([A-Z0-9][A-Z0-9\-]{2,})',
          caseSensitive: false),
      RegExp(r'(?:Art\.?-?Nr\.?|Artikelnummer)\s*[:#]?\s*([A-Z0-9][A-Z0-9\-]{2,})',
          caseSensitive: false),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(text);
      if (m != null) return m.group(1);
    }
    return null;
  }

  // ── Wort-Vergleich ─────────────────────────────────────────────────

  static bool _containsWord(String haystack, String needle) {
    final pattern = RegExp(
        '(^|[^a-z0-9])${RegExp.escape(needle)}([^a-z0-9]|\$)');
    return pattern.hasMatch(haystack);
  }

  /// Fuzzy-Suche im zusammengezogenen Text (ohne Leerzeichen), robust gegen
  /// verschluckte Leerzeichen und abgeschnittene Zeilen.
  static bool _fuzzyContainsCompact(
      String compactHaystack, String compactNeedle, int maxDistance) {
    if (compactNeedle.length < 5) return false;
    final prefix = compactNeedle.substring(0, 4);
    var idx = compactHaystack.indexOf(prefix);
    while (idx >= 0) {
      final end = (idx + compactNeedle.length).clamp(0, compactHaystack.length);
      final window = compactHaystack.substring(idx, end);
      if (_boundedLevenshtein(window, compactNeedle, maxDistance) <=
          maxDistance) {
        return true;
      }
      idx = compactHaystack.indexOf(prefix, idx + 1);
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
          prev[j] + cost,
        ].reduce((x, y) => x < y ? x : y);
        if (curr[j + 1] < rowMin) rowMin = curr[j + 1];
      }
      if (rowMin > maxDistance) return maxDistance + 1;
      prev = curr;
    }
    return prev[b.length];
  }
}
