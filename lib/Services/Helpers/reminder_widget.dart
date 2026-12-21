import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_template_helper.dart';

/// Konfiguration eines einzelnen Widgets (Standard oder konkrete Instanz):
/// Bausteine, Trennzeichen, Farbe, Deckkraft und Eckenradius.
class WidgetInstanceConfig {
  List<Map<String, String>> template;
  String separatorMode;
  String customSeparator;
  bool useAppAccent;
  int? customColor;
  double opacity;
  double cornerRadius;

  WidgetInstanceConfig({
    required this.template,
    required this.separatorMode,
    required this.customSeparator,
    required this.useAppAccent,
    this.customColor,
    this.opacity = 0.9,
    this.cornerRadius = 16,
  });

  factory WidgetInstanceConfig.standard() {
    final daysLeft = NotificationTemplateHelper.createPart(
        NotificationTemplateHelper.typeDaysLeft);
    daysLeft['format'] = NotificationTemplateHelper.formatDays;
    return WidgetInstanceConfig(
      template: [
        NotificationTemplateHelper.createPart(
            NotificationTemplateHelper.typeName),
        daysLeft,
      ],
      separatorMode: NotificationTemplateHelper.separatorCustom,
      customSeparator: ' – ',
      useAppAccent: true,
    );
  }

  factory WidgetInstanceConfig.fromJson(Map<String, dynamic> json) {
    final fallback = WidgetInstanceConfig.standard();
    List<Map<String, String>> template = fallback.template;
    final rawTemplate = json['template'];
    if (rawTemplate is List && rawTemplate.isNotEmpty) {
      final parsed = rawTemplate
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
    final mode = json['separatorMode']?.toString() ?? fallback.separatorMode;
    final validMode = mode == NotificationTemplateHelper.separatorDot ||
        mode == NotificationTemplateHelper.separatorComma ||
        mode == NotificationTemplateHelper.separatorCustom;
    final opacityRaw = (json['opacity'] as num?)?.toDouble();
    final radiusRaw = (json['cornerRadius'] as num?)?.toDouble();
    return WidgetInstanceConfig(
      template: template,
      separatorMode: validMode ? mode : fallback.separatorMode,
      customSeparator:
          json['separatorCustom']?.toString() ?? fallback.customSeparator,
      useAppAccent: json['useAppAccent'] != false,
      customColor: (json['customColor'] as num?)?.toInt(),
      opacity: opacityRaw == null
          ? fallback.opacity
          : opacityRaw.clamp(0.1, 1.0).toDouble(),
      cornerRadius: radiusRaw == null
          ? fallback.cornerRadius
          : radiusRaw.clamp(0, 48).toDouble(),
    );
  }

  Map<String, dynamic> toJson() => {
        'template': template,
        'separatorMode': separatorMode,
        'separatorCustom': customSeparator,
        'useAppAccent': useAppAccent,
        'customColor': customColor,
        'opacity': opacity,
        'cornerRadius': cornerRadius,
      };

  WidgetInstanceConfig copy() => WidgetInstanceConfig(
        template: template
            .map((p) => Map<String, String>.from(p))
            .toList(),
        separatorMode: separatorMode,
        customSeparator: customSeparator,
        useAppAccent: useAppAccent,
        customColor: customColor,
        opacity: opacity,
        cornerRadius: cornerRadius,
      );

  WidgetRenderConfig toRenderConfig() => WidgetRenderConfig(
        template: template,
        separatorMode: separatorMode,
        customSeparator: customSeparator,
        useAppAccent: useAppAccent,
      );
}

/// Gesamte Widget-Konfiguration: Standardwert plus Einträge pro
/// Widget-Instanz (Android-Widget-ID). Wird in `widget_config.json`
/// gespeichert und ist Teil des Backups.
class WidgetConfigFile {
  WidgetInstanceConfig defaultConfig;
  final Map<int, WidgetInstanceConfig> instances;

  WidgetConfigFile({
    required this.defaultConfig,
    Map<int, WidgetInstanceConfig>? instances,
  }) : instances = instances ?? <int, WidgetInstanceConfig>{};

  WidgetInstanceConfig entryFor(int? instanceId) {
    if (instanceId == null) return defaultConfig;
    return instances[instanceId] ?? defaultConfig;
  }

  void setEntry(int? instanceId, WidgetInstanceConfig config) {
    if (instanceId == null) {
      defaultConfig = config;
    } else {
      instances[instanceId] = config;
    }
  }

  Map<String, dynamic> toJson() => {
        'default': defaultConfig.toJson(),
        'instances': instances.map(
            (id, config) => MapEntry(id.toString(), config.toJson())),
      };

  factory WidgetConfigFile.fromJson(Map<String, dynamic> json) {
    final rawDefault = json['default'];
    final defaultConfig = rawDefault is Map
        ? WidgetInstanceConfig.fromJson(
            Map<String, dynamic>.from(rawDefault))
        : WidgetInstanceConfig.standard();
    final instances = <int, WidgetInstanceConfig>{};
    final rawInstances = json['instances'];
    if (rawInstances is Map) {
      rawInstances.forEach((key, value) {
        final id = int.tryParse(key.toString());
        if (id != null && value is Map) {
          instances[id] = WidgetInstanceConfig.fromJson(
              Map<String, dynamic>.from(value));
        }
      });
    }
    return WidgetConfigFile(
        defaultConfig: defaultConfig, instances: instances);
  }
}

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
  static const String configFileName = 'widget_config.json';

  /// Standard: Name + verbleibende Tage, getrennt mit „ – ".
  static List<Map<String, String>> defaultTemplate() =>
      WidgetInstanceConfig.standard().template;

  static Future<File> _supportFile(String name) async {
    final dir = await getApplicationSupportDirectory();
    return File(path.join(dir.path, name));
  }

  /// Lädt die komplette Widget-Konfiguration. Fehlt die Datei, werden die
  /// bisherigen SharedPreferences-Werte einmalig übernommen (Migration).
  static Future<WidgetConfigFile> loadConfigFile() async {
    try {
      final file = await _supportFile(configFileName);
      if (await file.exists()) {
        final raw = await file.readAsString();
        if (raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            return WidgetConfigFile.fromJson(
                Map<String, dynamic>.from(decoded));
          }
        }
      }
    } catch (_) {}
    final migrated = await _migrateLegacy();
    try {
      await saveConfigFile(migrated);
    } catch (_) {}
    return migrated;
  }

  static Future<WidgetConfigFile> _migrateLegacy() async {
    final config = WidgetInstanceConfig.standard();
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
          if (parsed.isNotEmpty) config.template = parsed;
        }
      }
      final mode = prefs.getString(separatorModeKey);
      if (mode == NotificationTemplateHelper.separatorDot ||
          mode == NotificationTemplateHelper.separatorComma ||
          mode == NotificationTemplateHelper.separatorCustom) {
        config.separatorMode = mode!;
      }
      config.customSeparator =
          prefs.getString(separatorCustomKey) ?? config.customSeparator;
      config.useAppAccent = prefs.getBool(useAppAccentKey) ?? true;
      config.customColor = prefs.getInt('widget_custom_color');
    } catch (_) {}
    return WidgetConfigFile(defaultConfig: config);
  }

  static Future<void> saveConfigFile(WidgetConfigFile config) async {
    final file = await _supportFile(configFileName);
    await file.writeAsString(jsonEncode(config.toJson()));
  }

  /// Aktuelle Widget-IDs vom System (null = Abfrage fehlgeschlagen).
  static Future<List<int>?> getWidgetIds() async {
    try {
      final ids = await _channel.invokeListMethod<int>('getWidgetIds');
      return ids ?? <int>[];
    } catch (_) {
      return null;
    }
  }

  /// Kompatibilitäts-Wrapper: Render-Konfiguration des Standards.
  static Future<WidgetRenderConfig> loadConfig() async {
    final file = await loadConfigFile();
    return file.defaultConfig.toRenderConfig();
  }

  static Future<void> saveConfig(WidgetRenderConfig config) async {
    final file = await loadConfigFile();
    final entry = file.defaultConfig;
    entry.template = config.template;
    entry.separatorMode = config.separatorMode;
    entry.customSeparator = config.customSeparator;
    entry.useAppAccent = config.useAppAccent;
    await saveConfigFile(file);
  }

  /// Aktualisiert die Widget-Daten (no-op auf anderen Plattformen).
  /// Schreibt die Standard-Datei plus eine Datei pro Widget-Instanz mit
  /// eigener Konfiguration.
  static Future<void> update(List<Map<String, String>> devices) async {
    if (!Platform.isAndroid) return;
    try {
      final configFile = await loadConfigFile();
      final prefs = await SharedPreferences.getInstance();
      final lang = prefs.getString('app_language') ??
          prefs.getString('language_code') ??
          'de';
      final currency = prefs.getString('currency_symbol') ?? '€';

      int? accentFor(WidgetInstanceConfig c) => c.useAppAccent
          ? prefs.getInt('accent_color')
          : c.customColor;

      List<String> rowsFor(WidgetInstanceConfig c) => renderRows(
            devices: devices,
            config: c.toRenderConfig(),
            langCode: lang,
            currencySymbol: currency,
          );

      Future<void> writeData(int? instanceId, WidgetInstanceConfig c) async {
        final name =
            instanceId == null ? 'reminder_widget.json' : 'reminder_widget_$instanceId.json';
        final file = await _supportFile(name);
        await file.writeAsString(jsonEncode({
          'accent': accentFor(c),
          'rows': rowsFor(c),
        }));
      }

      await writeData(null, configFile.defaultConfig);

      final ids = await getWidgetIds();
      if (ids != null) {
        var changed = false;
        final stale = configFile.instances.keys
            .where((id) => !ids.contains(id))
            .toList();
        for (final id in stale) {
          configFile.instances.remove(id);
          changed = true;
          try {
            final f = await _supportFile('reminder_widget_$id.json');
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
        for (final id in ids) {
          final entry = configFile.instances[id];
          if (entry != null) {
            await writeData(id, entry);
          }
        }
        if (changed) {
          await saveConfigFile(configFile);
        }
      }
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
