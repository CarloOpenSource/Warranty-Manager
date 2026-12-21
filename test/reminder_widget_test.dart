import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/Helpers/reminder_widget.dart';

Map<String, String> _device(String name, String expiry) =>
    {'name': name, 'ablaufDatum': expiry};

String _date(DateTime date) => '${date.day.toString().padLeft(2, '0')}.'
    '${date.month.toString().padLeft(2, '0')}.${date.year}';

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

    final entries = ReminderWidget.nextEntries(devices);

    expect(entries.length, 6);
    expect(entries.map((e) => e['name']),
        ['Heute', 'Bald', 'Mittel', 'Spaet', 'Weiter', 'Noch weiter']);
    expect(entries.first['expiry'], _date(today));
  });

  test('viele Einträge bleiben vollständig erhalten', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final devices = [
      for (var i = 0; i < 25; i++)
        _device('Geraet $i', _date(today.add(Duration(days: i)))),
    ];

    expect(ReminderWidget.nextEntries(devices), hasLength(25));
  });

  test('leere Liste bleibt leer', () {
    expect(ReminderWidget.nextEntries([]), isEmpty);
  });
}
