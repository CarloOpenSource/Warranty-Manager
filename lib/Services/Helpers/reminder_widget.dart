import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// Übergibt die nächsten Ablauf-Erinnerungen an das Android-Homescreen-Widget.
///
/// Geschrieben wird `reminder_widget.json` im App-Support-Verzeichnis; das
/// native Widget zeigt alle Einträge in einer scrollbaren Liste und rechnet
/// „in X Tagen" selbst aus.
class ReminderWidget {
  ReminderWidget._();

  static const MethodChannel _channel =
      MethodChannel('com.warrantymanager.ch2026/widget');

  /// Aktualisiert die Widget-Daten (no-op auf anderen Plattformen).
  static Future<void> update(List<Map<String, String>> devices) async {
    if (!Platform.isAndroid) return;
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File(path.join(dir.path, 'reminder_widget.json'));
      await file.writeAsString(jsonEncode(nextEntries(devices)));
      await _channel.invokeMethod('updateWidgets');
    } catch (_) {
      // Widget ist optional – Fehler dürfen die App nicht stören.
    }
  }

  /// Alle Ablaufdaten ab heute, aufsteigend (ohne Obergrenze – das Widget
  /// stellt sie in einer scrollbaren Liste dar).
  static List<Map<String, String>> nextEntries(
      List<Map<String, String>> devices) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final upcoming = <MapEntry<DateTime, Map<String, String>>>[];
    for (final device in devices) {
      final expiry = _parseDate(device['ablaufDatum']);
      if (expiry == null || expiry.isBefore(today)) continue;
      upcoming.add(MapEntry(expiry, device));
    }
    upcoming.sort((a, b) => a.key.compareTo(b.key));
    return upcoming.map((entry) {
      final date = entry.key;
      return {
        'name': (entry.value['name'] ?? '').trim(),
        'expiry': '${date.day.toString().padLeft(2, '0')}.'
            '${date.month.toString().padLeft(2, '0')}.${date.year}',
      };
    }).toList();
  }

  static DateTime? _parseDate(String? value) {
    if (value == null) return null;
    final parts = value.split('.');
    if (parts.length != 3) return null;
    final day = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final year = int.tryParse(parts[2]);
    if (day == null || month == null || year == null) return null;
    return DateTime(year, month, day);
  }
}
