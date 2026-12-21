import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/Helpers/notification_template_helper.dart';
import 'package:garantiemanager/Services/Helpers/reminder_widget.dart';

Map<String, String> _device(String name, String expiry) => {
      'name': name,
      'ablaufDatum': expiry,
      'kaufDatum': expiry,
      'woGekauft': 'Store',
      'preis': '10',
      'waehrung': '€',
      'kategorie': 'electronics',
      'bemerkung': '',
    };

String _date(DateTime date) => '${date.day.toString().padLeft(2, '0')}.'
    '${date.month.toString().padLeft(2, '0')}.${date.year}';

WidgetRenderConfig _config(List<Map<String, String>> template) =>
    WidgetRenderConfig(
      template: template,
      separatorMode: NotificationTemplateHelper.separatorCustom,
      customSeparator: ' – ',
    );

void main() {
  test('alle zukünftigen Einträge, sortiert, ohne Obergrenze', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final devices = [
      _device('Spaet', _date(today.add(const Duration(days: 30)))),
      _device('Abgelaufen', _date(today.subtract(const Duration(days: 2)))),
      _device('Bald', _date(today.add(const Duration(days: 3)))),
      _device('Heute', _date(today)),
      _device('Ungültig', 'kaputt'),
      _device('Ohne Datum', ''),
      _device('Mittel', _date(today.add(const Duration(days: 10)))),
      _device('Weiter', _date(today.add(const Duration(days: 40)))),
      _device('Noch weiter', _date(today.add(const Duration(days: 50)))),
    ];

    final sorted = ReminderWidget.sortedUpcoming(devices);

    expect(sorted.map((e) => e['name']),
        ['Heute', 'Bald', 'Mittel', 'Spaet', 'Weiter', 'Noch weiter']);
  });

  test('viele Einträge bleiben vollständig erhalten', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final devices = [
      for (var i = 0; i < 25; i++)
        _device('Geraet $i', _date(today.add(Duration(days: i)))),
    ];

    expect(ReminderWidget.sortedUpcoming(devices), hasLength(25));
  });

  test('Standard-Vorlage: Name + verbleibende Tage mit „ – "', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final rows = ReminderWidget.renderRows(
      devices: [
        _device('Testgeraet', _date(today.add(const Duration(days: 12)))),
      ],
      config: _config(ReminderWidget.defaultTemplate()),
      langCode: 'de',
      currencySymbol: '€',
    );

    expect(rows, hasLength(1));
    expect(rows.single, contains('Testgeraet'));
    expect(rows.single, contains('12 Tage'));
    expect(rows.single, contains(' – '));
  });

  test('eigene Bausteine und Trennzeichen werden übernommen', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final template = [
      NotificationTemplateHelper.createPart(
          NotificationTemplateHelper.typeName),
      NotificationTemplateHelper.createPart(
          NotificationTemplateHelper.typePrice),
      NotificationTemplateHelper.createPart(
          NotificationTemplateHelper.typeCustom,
          customText: 'Wichtig'),
    ];
    final rows = ReminderWidget.renderRows(
      devices: [
        _device('Testgeraet', _date(today.add(const Duration(days: 3)))),
      ],
      config: _config(template),
      langCode: 'de',
      currencySymbol: '€',
    );

    expect(rows.single, contains('Testgeraet'));
    expect(rows.single, contains('10 €'));
    expect(rows.single, contains('Wichtig'));
  });

  test('leere Liste bleibt leer', () {
    expect(ReminderWidget.sortedUpcoming([]), isEmpty);
    expect(
        ReminderWidget.renderRows(
          devices: const [],
          config: _config(ReminderWidget.defaultTemplate()),
          langCode: 'en',
          currencySymbol: '€',
        ),
        isEmpty);
  });
}
