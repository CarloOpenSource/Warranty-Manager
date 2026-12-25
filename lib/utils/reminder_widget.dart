import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_template_helper.dart';

/// Configuration of a single widget (default or a specific instance):
/// building blocks, separator, color, opacity, and corner radius.
class WidgetInstanceConfig {
  List<Map<String, String>> template;
  String separatorMode;
  String customSeparator;
  bool useAppAccent;
  int? customColor;
  double opacity;
  double cornerRadius;

  /// Widget font family: 'sans', 'serif' or 'mono'.
  String fontFamily;

  /// Optional explicit title color (ARGB), null = derived from accent.
  int? titleColor;

  /// Optional explicit row text color (ARGB), null = derived from accent.
  int? itemColor;

  WidgetInstanceConfig({
    required this.template,
    required this.separatorMode,
    required this.customSeparator,
    required this.useAppAccent,
    this.customColor,
    this.opacity = 0.9,
    this.cornerRadius = 16,
    this.fontFamily = 'sans',
    this.titleColor,
    this.itemColor,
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

  static String _validFontFamily(String? v) =>
      (v == 'serif' || v == 'mono') ? v! : 'sans';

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
      fontFamily: _validFontFamily(json['fontFamily']?.toString()),
      titleColor: (json['titleColor'] as num?)?.toInt(),
      itemColor: (json['itemColor'] as num?)?.toInt(),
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
        'fontFamily': fontFamily,
        'titleColor': titleColor,
        'itemColor': itemColor,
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
        fontFamily: fontFamily,
        titleColor: titleColor,
        itemColor: itemColor,
      );

  WidgetRenderConfig toRenderConfig() => WidgetRenderConfig(
        template: template,
        separatorMode: separatorMode,
        customSeparator: customSeparator,
        useAppAccent: useAppAccent,
      );
}

/// Complete widget configuration: default value plus entries per widget
/// instance (Android widget ID). Stored in `widget_config.json` and
/// included in the backup.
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

/// Configuration of the home-screen widget (building blocks + separator),
/// similar to the notification template but stored separately.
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

/// Renders the widget rows from the device data and passes them to the
/// native Android widget (scrollable list in `reminder_widget.json`).
class ReminderWidget {
  ReminderWidget._();

  static const MethodChannel _channel =
      MethodChannel('com.warrantymanager.ch2026/widget');

  static const String templateKey = 'widget_template';
  static const String separatorModeKey = 'widget_separator_mode';
  static const String separatorCustomKey = 'widget_separator_custom';
  static const String useAppAccentKey = 'widget_use_app_accent';
  static const String configFileName = 'widget_config.json';

  /// Default: name + days left, separated by " – ".
  static List<Map<String, String>> defaultTemplate() =>
      WidgetInstanceConfig.standard().template;

  static Future<File> _supportFile(String name) async {
    final dir = await getApplicationSupportDirectory();
    return File(path.join(dir.path, name));
  }

  /// Loads the complete widget configuration. If the file is missing, the
  /// previous SharedPreferences values are taken over once (migration).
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
    await _writeAtomic(file, jsonEncode(config.toJson()));
  }

  /// Writes [contents] atomically: first to a temporary file, then
  /// renamed over the target. Both Dart and the native widget read and
  /// write these files concurrently – a plain truncate-and-write could
  /// leave a half-written (corrupt) file behind.
  static Future<void> _writeAtomic(File file, String contents) async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(contents, flush: true);
    try {
      await tmp.rename(file.path);
    } catch (_) {
      await file.writeAsString(contents, flush: true);
      try {
        await tmp.delete();
      } catch (_) {}
    }
  }

  /// Current widget IDs from the system (null = query failed).
  static Future<List<int>?> getWidgetIds() async {
    try {
      final ids = await _channel.invokeListMethod<int>('getWidgetIds');
      return ids ?? <int>[];
    } catch (_) {
      return null;
    }
  }

  /// Widget id from the launcher's widget configuration entry
  /// (long-press → widget settings, or widget placement), or null.
  /// Reading the value clears it – it is consumed exactly once.
  static Future<int?> consumePendingConfigId() async {
    try {
      return await _channel.invokeMethod<int>('getPendingWidgetConfig');
    } catch (_) {
      return null;
    }
  }

  /// Compatibility wrapper: render configuration of the default entry.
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

  /// Updates the widget data (no-op on other platforms).
  /// Writes the default file plus one file per widget instance with its
  /// own configuration.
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
        await _writeAtomic(
            file,
            jsonEncode({
              'accent': accentFor(c),
              'rows': rowsFor(c),
            }));
      }

      await writeData(null, configFile.defaultConfig);

      final ids = await getWidgetIds();
      // Only prune stale instances when the launcher actually reports
      // widgets. An empty result (launcher not ready yet, e.g. right
      // after a launcher restart) or a failed query (null) must never
      // delete configured instances – a pruned instance would silently
      // fall back to the default widget style.
      if (ids != null && ids.isNotEmpty) {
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
          // Instances without their own entry fall back to the default
          // config – their data file must still be rewritten, otherwise
          // it keeps serving stale rows/accent from an older config.
          final entry = configFile.instances[id] ?? configFile.defaultConfig;
          await writeData(id, entry);
        }
        if (changed) {
          await saveConfigFile(configFile);
        }
      } else {
        // No widget IDs available: keep every configured instance and
        // only refresh its data file (rows/accent) in place.
        for (final id in configFile.instances.keys) {
          await writeData(
              id, configFile.instances[id] ?? configFile.defaultConfig);
        }
      }
      await _channel.invokeMethod('updateWidgets');
    } catch (_) {
      // The widget is optional – errors must not break the app.
    }
  }

  /// Reloads the stored devices and updates the widget
  /// (e.g. after a change in the widget builder).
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

  /// All devices expiring from today on, ascending by expiry date.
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

  /// Renders one widget row per device from the template.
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
