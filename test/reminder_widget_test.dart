import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/Helpers/reminder_widget.dart';

Map<String, String> _device(String name, String expiry) =>
    {'name': name, 'ablaufDatum': expiry};

String _date(DateTime date) => '${date.day.toString().padLeft(2, '0')}.'
    '${date.month.toString().padLeft(2, '0')}.${date.year}';

void main() {
  test('nur zukünftige Einträge, sortiert und begrenzt', () {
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

    expect(entries.length, ReminderWidget.maxEntries);
    expect(entries.map((e) => e['name']),
        ['Heute', 'Bald', 'Mittel', 'Spaet']);
    expect(entries.first['expiry'], _date(today));
  });

  test('leere Liste bleibt leer', () {
    expect(ReminderWidget.nextEntries([]), isEmpty);
  });
}
