import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_template_helper.dart';

/// Konfiguration des Homescreen-Widgets (Bausteine + Trennzeichen),
/// analog zur Benachrichtigungs-Vorlage, aber getrennt gespeichert.
class WidgetRenderConfig {
  final List<Map<String, String>> template;
  final String separatorMode;
  final String customSeparator;
  final bool useAppAccent;

  const WidgetRenderConfig({
    required this.template,
    required this.separatorMode,
    required this.customSeparator,
    this.useAppAccent = true,
  });

  String get separator =>
      NotificationTemplateHelper.resolveSeparator(separatorMode, customSeparator);
}

/// Rendert die Widget-Zeilen aus den Geräte-Daten und übergibt sie an das
/// native Android-Widget (scrollbare Liste in `reminder_widget.json`).
class ReminderWidget {
  ReminderWidget._();

  static const MethodChannel _channel =
      MethodChannel('com.warrantymanager.ch2026/widget');

  static const String templateKey = 'widget_template';
  static const String separatorModeKey = 'widget_separator_mode';
  static const String separatorCustomKey = 'widget_separator_custom';
  static const String useAppAccentKey = 'widget_use_app_accent';

  /// Standard: Name + verbleibende Tage, getrennt mit „ – ".
  static List<Map<String, String>> defaultTemplate() {
    final daysLeft = NotificationTemplateHelper.createPart(
        NotificationTemplateHelper.typeDaysLeft);
    daysLeft['format'] = NotificationTemplateHelper.formatDays;
    return [
      NotificationTemplateHelper.createPart(NotificationTemplateHelper.typeName),
      daysLeft,
    ];
  }

  static Future<WidgetRenderConfig> loadConfig() async {
    List<Map<String, String>> template = defaultTemplate();
    var separatorMode = NotificationTemplateHelper.separatorCustom;
    var customSeparator = ' – ';
    var useAppAccent = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(templateKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final parsed = decoded
              .whereType<Map>()
              .map((m) => m.map(
                  (k, v) => MapEntry(k.toString(), v?.toString() ?? '')))
              .where((p) =>
                  p['type'] != 'detailLink' &&
                  p['type'] != 'screenshot' &&
                  p['type'] != 'photoCount')
              .map((p) => Map<String, String>.from(p)..remove('color'))
              .toList();
          if (parsed.isNotEmpty) template = parsed;
        }
      }
      final mode = prefs.getString(separatorModeKey);
      if (mode == NotificationTemplateHelper.separatorDot ||
          mode == NotificationTemplateHelper.separatorComma ||
          mode == NotificationTemplateHelper.separatorCustom) {
        separatorMode = mode!;
      }
      customSeparator = prefs.getString(separatorCustomKey) ?? customSeparator;
      useAppAccent = prefs.getBool(useAppAccentKey) ?? true;
    } catch (_) {}
    return WidgetRenderConfig(
      template: template,
      separatorMode: separatorMode,
      customSeparator: customSeparator,
      useAppAccent: useAppAccent,
    );
  }

  static Future<void> saveConfig(WidgetRenderConfig config) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(templateKey, jsonEncode(config.template));
      await prefs.setString(separatorModeKey, config.separatorMode);
      await prefs.setString(separatorCustomKey, config.customSeparator);
      await prefs.setBool(useAppAccentKey, config.useAppAccent);
    } catch (_) {}
  }

  /// Aktualisiert die Widget-Daten (no-op auf anderen Plattformen).
  static Future<void> update(List<Map<String, String>> devices) async {
    if (!Platform.isAndroid) return;
    try {
      final config = await loadConfig();
      final prefs = await SharedPreferences.getInstance();
      final lang = prefs.getString('app_language') ??
          prefs.getString('language_code') ??
          'de';
      final currency = prefs.getString('currency_symbol') ?? '€';
      final rows = renderRows(
        devices: devices,
        config: config,
        langCode: lang,
        currencySymbol: currency,
      );
      // Farbe: App-Akzentfarbe, wenn der Regler aktiv ist – sonst die
      // eigene Widget-Farbe (falls gewählt).
      final accent = config.useAppAccent
          ? prefs.getInt('accent_color')
          : prefs.getInt('widget_custom_color');
      final payload = <String, dynamic>{
        'accent': accent,
        'rows': rows,
      };
      final dir = await getApplicationSupportDirectory();
      final file = File(path.join(dir.path, 'reminder_widget.json'));
      await file.writeAsString(jsonEncode(payload));
      await _channel.invokeMethod('updateWidgets');
    } catch (_) {
      // Widget ist optional – Fehler dürfen die App nicht stören.
    }
  }

  /// Lädt die gespeicherten Geräte neu und aktualisiert das Widget
  /// (z. B. nach einer Änderung im Widget-Baukasten).
  static Future<void> refreshFromStorage() async {
    if (!Platform.isAndroid) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('gerate_liste');
      final devices = <Map<String, String>>[];
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          devices.addAll(decoded.whereType<Map>().map((m) =>
              m.map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''))));
        }
      }
      await update(devices);
    } catch (_) {}
  }

  /// Alle Geräte mit Ablauf ab heute, aufsteigend nach Ablaufdatum.
  static List<Map<String, String>> sortedUpcoming(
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
    return upcoming.map((e) => e.value).toList();
  }

  /// Rendert für jedes Gerät eine Widget-Zeile aus der Vorlage.
  static List<String> renderRows({
    required List<Map<String, String>> devices,
    required WidgetRenderConfig config,
    required String langCode,
    required String currencySymbol,
  }) {
    final rows = <String>[];
    for (final device in sortedUpcoming(devices)) {
      final row = NotificationTemplateHelper.buildBody(
        langCode: langCode,
        template: config.template,
        produktName: device['name'] ?? '',
        ablaufDatumStr: device['ablaufDatum'] ?? '',
        gerat: device,
        currencySymbol: currencySymbol,
        referenceDate: DateTime.now(),
        separator: config.separator,
      );
      if (row.trim().isNotEmpty) rows.add(row.trim());
    }
    return rows;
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
