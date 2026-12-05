import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Translations/translations_de.dart';
import 'package:garantiemanager/Translations/translations_en.dart';
import 'package:garantiemanager/Translations/translations_es.dart';
import 'package:garantiemanager/Translations/translations_fr.dart';

void main() {
  test('alle Übersetzungsdateien enthalten dieselben Keys', () {
    final de = translationsDe.keys.toSet();
    expect(translationsEn.keys.toSet(), equals(de), reason: 'EN weicht ab');
    expect(translationsFr.keys.toSet(), equals(de), reason: 'FR weicht ab');
    expect(translationsEs.keys.toSet(), equals(de), reason: 'ES weicht ab');
  });

  test('keine leeren Übersetzungswerte', () {
    final maps = {
      'de': translationsDe,
      'en': translationsEn,
      'fr': translationsFr,
      'es': translationsEs,
    };
    for (final entry in maps.entries) {
      // 'clock' und 'expired_suffix' sind je nach Sprache absichtlich leer.
      const intentionallyEmpty = {'clock', 'expired_suffix'};
      final empty = entry.value.entries
          .where((e) =>
              !intentionallyEmpty.contains(e.key) && e.value.trim().isEmpty)
          .map((e) => e.key)
          .toList();
      expect(empty, isEmpty, reason: '${entry.key}: leere Werte $empty');
    }
  });
}
