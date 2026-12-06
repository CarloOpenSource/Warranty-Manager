// Generiert synthetische OCR-Fixtures (keine echten Personendaten).
// Aufruf: dart run tool/generate_ocr_fixtures.dart
// Ergebnis: test/fixtures/receipts/<id>.txt + <id>.expected.json
import 'dart:convert';
import 'dart:io';

void main() {
  final receipts = <Map<String, dynamic>>[
    // ── DACH ──────────────────────────────────────────────────────────
    {
      'id': 'aldi_sued_de', 'merchant': 'Aldi', 'date': '05.12.2026',
      'total': '23.47', 'product': 'Milch',
      'header': ['ALDI SUED', 'Filiale 1234', 'Hauptstrasse 5, Muenchen'],
      'items': ['Milch 1,29', 'Brot 2,49', 'Kaffee 19,69'],
      'totalLine': 'SUMME 23,47',
    },
    {
      'id': 'aldi_nord_de', 'merchant': 'Aldi', 'date': '03.12.2026',
      'total': '8.98', 'product': 'Butter',
      'header': ['ALDI NORD', 'Kasse 4'],
      'items': ['Butter 2,29', 'Eier 3,69', 'Joghurt 3,00'],
      'totalLine': 'ZU ZAHLEN 8,98',
    },
    {
      'id': 'aldi_suisse_ch', 'merchant': 'Aldi', 'date': '01.12.2026',
      'total': '15.80', 'product': 'Schokolade',
      'header': ['ALDI SUISSE', 'Filiale Zuerich'],
      'items': ['Schokolade 3,20', 'Kaffee 12,60'],
      'totalLine': 'TOTAL CHF 15,80',
    },
    {
      'id': 'lidl_de', 'merchant': 'Lidl', 'date': '04.12.2026',
      'total': '12.34', 'product': 'Wasser',
      'header': ['Lidl Stiftung & Co. KG', 'Hauptstrasse 7'],
      'items': ['Wasser 0,99', 'Nudeln 2,35', 'Ketchup 8,99'],
      'totalLine': 'SUMME 12,34',
    },
    {
      'id': 'rewe_de', 'merchant': 'REWE', 'date': '02.12.2026',
      'total': '5.55', 'product': 'Apfel',
      'header': ['REWE Markt GmbH', 'Markt 42'],
      'items': ['Apfel 2,00', 'Birne 3,55'],
      'totalLine': 'Gesamt 5,55',
    },
    {
      'id': 'edeka_de', 'merchant': 'Edeka', 'date': '05.12.2026',
      'total': '17.90', 'product': 'Kaese',
      'header': ['EDEKA Markt', 'Filiale 88'],
      'items': ['Kaese 4,90', 'Wurst 13,00'],
      'totalLine': 'ENDSUMME 17,90',
    },
    {
      'id': 'migros_ch', 'merchant': 'Migros', 'date': '05.12.2026',
      'total': '42.10', 'product': 'Yogurt',
      'header': ['MIGROS', 'Supermarkt Bern'],
      'items': ['Yogurt 2,10', 'Poulet 40,00'],
      'totalLine': 'TOTAL CHF 42,10',
    },
    {
      'id': 'coop_ch', 'merchant': 'Coop', 'date': '04.12.2026',
      'total': '9.99', 'product': 'Ipad-Huelle',
      'header': ['COOP', 'Filiale Basel'],
      'items': ['Ipad-Huelle 9,99'],
      'totalLine': 'Total 9,99',
    },
    {
      'id': 'manor_ch', 'merchant': 'Manor', 'date': '03.12.2026',
      'total': '89.00', 'product': 'Pullover',
      'header': ['MANOR AG', 'Luzern'],
      'items': ['Pullover 89,00'],
      'totalLine': 'SUMME CHF 89,00',
    },
    {
      'id': 'fust_ch', 'merchant': 'Fust', 'date': '02.12.2026',
      'total': '299.00', 'product': 'Kaffeemaschine',
      'header': ['FUST', 'Filiale St. Gallen'],
      'items': ['Kaffeemaschine 299,00'],
      'totalLine': 'TOTAL 299,00',
    },
    {
      'id': 'interdiscount_ch', 'merchant': 'Interdiscount', 'date': '01.12.2026',
      'total': '149.90', 'product': 'Kopfhoerer',
      'header': ['INTERDISCOUNT', 'Zuerich'],
      'items': ['Kopfhoerer 149,90'],
      'totalLine': 'Total 149,90',
    },
    {
      'id': 'microspot_ch', 'merchant': 'Microspot', 'date': '30.11.2026',
      'total': '59.90', 'product': 'Maus',
      'header': ['MICROSPOT AG', 'Biel'],
      'items': ['Logitech Maus 59,90'],
      'totalLine': 'Total 59,90',
    },
    {
      'id': 'digitec_ch', 'merchant': 'Digitec', 'date': '05.12.2026',
      'total': '1209.00', 'product': 'Monitor',
      'header': ['digitec Galaxus AG', 'Zuerich'],
      'items': ['Samsung Monitor 1209,00'],
      'totalLine': 'Summe 1.209,00',
    },
    {
      'id': 'galaxus_ch', 'merchant': 'Galaxus', 'date': '04.12.2026',
      'total': '79.90', 'product': 'Tastatur',
      'header': ['galaxus.de', 'Bestellung 1234'],
      'items': ['Logitech Tastatur 79,90'],
      'totalLine': 'Total 79,90',
    },
    {
      'id': 'mediamarkt_de', 'merchant': 'MediaMarkt', 'date': '05.12.2026',
      'total': '899.00', 'product': 'Galaxy S24',
      'header': ['MediaMarkt Filiale 12', 'Kasse 3'],
      'items': ['Samsung Galaxy S24 899,00'],
      'totalLine': 'SUMME 899,00',
    },
    {
      'id': 'saturn_de', 'merchant': 'Saturn', 'date': '28.11.2026',
      'total': '399.00', 'product': 'Soundbar',
      'header': ['SATURN', 'Hamburg'],
      'items': ['Sony Soundbar 399,00'],
      'totalLine': 'Gesamt 399,00',
    },
    {
      'id': 'ikea_de', 'merchant': 'IKEA', 'date': '27.11.2026',
      'total': '249.00', 'product': 'BILLY Regal',
      'header': ['IKEA Deutschland', 'Filiale Muenchen'],
      'items': ['BILLY Regal 249,00'],
      'totalLine': 'SUMME 249,00',
    },
    {
      'id': 'hornbach_de', 'merchant': 'Hornbach', 'date': '26.11.2026',
      'total': '54.30', 'product': 'Akku-Schrauber',
      'header': ['HORNBACH Baumarkt', 'Filiale 77'],
      'items': ['Akku-Schrauber 54,30'],
      'totalLine': 'SUMME 54,30',
    },
    {
      'id': 'thalia_de', 'merchant': 'Thalia', 'date': '25.11.2026',
      'total': '19.90', 'product': 'Roman',
      'header': ['Thalia', 'Buchhandlung'],
      'items': ['Roman 19,90'],
      'totalLine': 'Gesamt 19,90',
    },
    {
      'id': 'dm_at', 'merchant': 'dm', 'date': '24.11.2026',
      'total': '7.45', 'product': 'Shampoo',
      'header': ['dm drogerie markt', 'Wien'],
      'items': ['Shampoo 3,45', 'Zahnpasta 4,00'],
      'totalLine': 'SUMME 7,45',
    },
    {
      'id': 'mediamarkt_at', 'merchant': 'MediaMarkt', 'date': '23.11.2026',
      'total': '129.00', 'product': 'Kopfhoerer',
      'header': ['Media Markt Wien', 'Filiale 3'],
      'items': ['Xiaomi Kopfhoerer 129,00'],
      'totalLine': 'SUMME 129,00',
    },
    // ── UK / IE / US ────────────────────────────────────────────────
    {
      'id': 'tesco_uk', 'merchant': 'Tesco', 'date': '05.12.2026',
      'total': '11.20', 'product': 'Milk',
      'header': ['TESCO Stores Ltd', 'London'],
      'items': ['Milk 1.20', 'Bread 2.00', 'Eggs 8.00'],
      'totalLine': 'TOTAL 11.20',
    },
    {
      'id': 'argos_uk', 'merchant': 'Argos', 'date': '04.12.2026',
      'total': '59.99', 'product': 'Headphones',
      'header': ['Argos', 'London'],
      'items': ['Sony Headphones 59.99'],
      'totalLine': 'Total GBP 59.99',
    },
    {
      'id': 'currys_uk', 'merchant': 'Currys', 'date': '03.12.2026',
      'total': '249.00', 'product': 'Laptop',
      'header': ['Currys UK', 'Store 45'],
      'items': ['Lenovo Laptop 249.00'],
      'totalLine': 'AMOUNT DUE 249.00',
    },
    {
      'id': 'best_buy_us', 'merchant': 'Best Buy', 'date': '01.12.2026',
      'total': '199.99', 'product': 'Chromebook',
      'header': ['Best Buy', 'Store 101'],
      'items': ['Acer Chromebook 199.99'],
      'totalLine': 'TOTAL \$199.99',
    },
    {
      'id': 'walmart_us', 'merchant': 'Walmart', 'date': '28.11.2026',
      'total': '54.32', 'product': 'TV',
      'header': ['Walmart Supercenter', 'Store 55'],
      'items': ['TCL TV 54.32'],
      'totalLine': 'TOTAL 54.32',
    },
    {
      'id': 'target_us', 'merchant': 'Target', 'date': '30.11.2026',
      'total': '89.99', 'product': 'Mixer',
      'header': ['Target', 'Store 12'],
      'items': ['KitchenAid Mixer 89.99'],
      'totalLine': 'Total 89.99',
    },
    {
      'id': 'apple_store_us', 'merchant': 'Apple', 'date': '25.11.2026',
      'total': '999.00', 'product': 'iPhone',
      'header': ['Apple Store', 'Online'],
      'items': ['iPhone 999.00'],
      'totalLine': 'Total \$999.00',
    },
    {
      'id': 'amazon_de', 'merchant': 'Amazon', 'date': '05.12.2026',
      'total': '129.99', 'product': 'Echo Dot',
      'header': ['Amazon.de', 'Bestellung 302-123456'],
      'items': ['Echo Dot 129,99'],
      'totalLine': 'Gesamtsumme 129,99',
    },
    // ── FR ─────────────────────────────────────────────────────────
    {
      'id': 'carrefour_fr', 'merchant': 'Carrefour', 'date': '05.12.2026',
      'total': '34.50', 'product': 'Pommes',
      'header': ['CARREFOUR', 'Paris'],
      'items': ['Pommes 2,50', 'Pain 4,00', 'Fromage 28,00'],
      'totalLine': 'TOTAL TTC 34,50',
    },
    {
      'id': 'fnac_fr', 'merchant': 'Fnac', 'date': '04.12.2026',
      'total': '199.90', 'product': 'Casque',
      'header': ['FNAC Paris'],
      'items': ['Casque Sony 199,90'],
      'totalLine': 'NET A PAYER 199,90',
    },
    {
      'id': 'darty_fr', 'merchant': 'Darty', 'date': '03.12.2026',
      'total': '499.00', 'product': 'Televiseur',
      'header': ['DARTY', 'Lyon'],
      'items': ['Televiseur 499,00'],
      'totalLine': 'TOTAL 499,00',
    },
    {
      'id': 'boulanger_fr', 'merchant': 'Boulanger', 'date': '02.12.2026',
      'total': '79.90', 'product': 'Enceinte',
      'header': ['Boulanger', 'Lille'],
      'items': ['Enceinte JBL 79,90'],
      'totalLine': 'Montant a payer 79,90',
    },
    {
      'id': 'leroy_merlin_fr', 'merchant': 'Leroy Merlin', 'date': '01.12.2026',
      'total': '145.00', 'product': 'Perceuse',
      'header': ['LEROY MERLIN', 'Nantes'],
      'items': ['Perceuse Bosch 145,00'],
      'totalLine': 'TOTAL 145,00',
    },
    // ── ES ─────────────────────────────────────────────────────────
    {
      'id': 'mercadona_es', 'merchant': 'Mercadona', 'date': '05.12.2026',
      'total': '18.70', 'product': 'Leche',
      'header': ['MERCADONA', 'Valencia'],
      'items': ['Leche 1,70', 'Pan 2,00', 'Queso 15,00'],
      'totalLine': 'TOTAL 18,70',
    },
    {
      'id': 'el_corte_ingles_es', 'merchant': 'El Corte Inglés', 'date': '04.12.2026',
      'total': '349.00', 'product': 'Aspiradora',
      'header': ['EL CORTE INGLES', 'Madrid'],
      'items': ['Aspiradora Dyson 349,00'],
      'totalLine': 'IMPORTE 349,00',
    },
    {
      'id': 'pccomponentes_es', 'merchant': 'PcComponentes', 'date': '03.12.2026',
      'total': '1099.00', 'product': 'Portatil',
      'header': ['PcComponentes', 'Murcia'],
      'items': ['Portatil MSI 1099,00'],
      'totalLine': 'TOTAL 1.099,00',
    },
    {
      'id': 'media_markt_es', 'merchant': 'MediaMarkt', 'date': '02.12.2026',
      'total': '59.99', 'product': 'Ratón',
      'header': ['Media Markt', 'Barcelona'],
      'items': ['Raton Logitech 59,99'],
      'totalLine': 'TOTAL 59,99',
    },
    // ── Screenshots / Bestellbestaetigungen ────────────────────────
    {
      'id': 'screenshot_amazon_order', 'merchant': 'Amazon', 'date': '01.12.2026',
      'total': '89.99', 'product': 'Kindle',
      'header': ['Amazon.de - Bestellbestaetigung', 'Bestellung 305-999111'],
      'items': ['Kindle Paperwhite 89,99'],
      'totalLine': 'Summe: 89,99 EUR',
      'screenshot': true,
    },
    {
      'id': 'screenshot_mediamarkt_order', 'merchant': 'MediaMarkt', 'date': '30.11.2026',
      'total': '1299.00', 'product': 'MacBook Air',
      'header': ['MediaMarkt.de Bestellbestaetigung', 'Bestellnummer 999'],
      'items': ['Apple MacBook Air 1299,00'],
      'totalLine': 'Gesamtsumme 1.299,00',
      'screenshot': true,
    },
    {
      'id': 'lidl_at', 'merchant': 'Lidl', 'date': '29.11.2026',
      'total': '6.66', 'product': 'Seife',
      'header': ['LIDL Oesterreich', 'Graz'],
      'items': ['Seife 1,66', 'Shampoo 5,00'],
      'totalLine': 'SUMME 6,66',
    },
    {
      'id': 'fnac_es', 'merchant': 'Fnac', 'date': '27.11.2026',
      'total': '39.95', 'product': 'Libro',
      'header': ['FNAC Espana', 'Madrid'],
      'items': ['Libro 39,95'],
      'totalLine': 'TOTAL 39,95',
    },
    {
      'id': 'decathlon_fr', 'merchant': 'Decathlon', 'date': '26.11.2026',
      'total': '24.90', 'product': 'T-Shirt',
      'header': ['DECATHLON', 'Bordeaux'],
      'items': ['T-Shirt 24,90'],
      'totalLine': 'TOTAL 24,90',
    },
    {
      'id': 'brack_ch', 'merchant': 'Brack', 'date': '25.11.2026',
      'total': '89.90', 'product': 'Router',
      'header': ['Brack.ch', 'Winterthur'],
      'items': ['AVM Router 89,90'],
      'totalLine': 'Total 89,90',
    },
    {
      'id': 'netto_de', 'merchant': 'Netto', 'date': '24.11.2026',
      'total': '9.10', 'product': 'Chips',
      'header': ['NETTO Marken-Discount', 'Berlin'],
      'items': ['Chips 1,10', 'Cola 8,00'],
      'totalLine': 'SUMME 9,10',
    },
  ];

  final outDir = Directory('test/fixtures/receipts');
  outDir.createSync(recursive: true);

  for (final r in receipts) {
    final id = r['id'] as String;
    final header = (r['header'] as List).cast<String>();
    final items = (r['items'] as List).cast<String>();
    final totalLine = r['totalLine'] as String;
    final date = r['date'] as String;
    final isScreenshot = r['screenshot'] == true;

    final lines = <String>[];
    lines.addAll(header);
    if (isScreenshot) {
      lines.add('Datum: $date');
    } else {
      lines.add('Datum: $date');
    }
    lines.addAll(items);
    lines.add(totalLine);

    File('${outDir.path}/$id.txt').writeAsStringSync('${lines.join('\n')}\n');
    File('${outDir.path}/$id.expected.json').writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'merchant': r['merchant'],
        'date': r['date'],
        'total': r['total'],
        'product': r['product'],
      }),
    );
  }
  // ignore: avoid_print
  print('${receipts.length} Fixtures nach ${outDir.path} geschrieben.');
}
