import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:flutter_timezone/flutter_timezone.dart';
import 'settings_provider.dart';
import 'package:garantiemanager/utils/app_log.dart';
import 'package:garantiemanager/utils/notification_template_helper.dart';
import 'package:garantiemanager/screens/detail_screen.dart';

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  /// Global navigator key so we can open the detail screen
  /// directly from a notification.
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  /// If the app is not ready yet, we store the payload and the
  /// HomeScreen consumes it on startup.
  static String? _pendingPayload;

  /// Called by the HomeScreen once the app has loaded.
  static String? consumePendingPayload() {
    final p = _pendingPayload;
    _pendingPayload = null;
    return p;
  }

  Future<void> init() async {
    tz.initializeTimeZones();
    try {
      final String timeZoneName = await FlutterTimezone.getLocalTimezone()
          .then((info) => info.identifier);
      tz.setLocalLocation(tz.getLocation(timeZoneName));
    } catch (_) {
      tz.setLocalLocation(tz.getLocation('UTC'));
    }

    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const DarwinInitializationSettings iosSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    const InitializationSettings settings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _notificationsPlugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: _handleNotificationResponse,
      onDidReceiveBackgroundNotificationResponse: _handleNotificationBackground,
    );

    final androidPlugin = _notificationsPlugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    if (androidPlugin != null) {
      await androidPlugin.requestNotificationsPermission();

      final (channelName, channelDesc) = await _localizedChannelTexts();
      final channel = AndroidNotificationChannel(
        'garantie_channel_v2',
        channelName,
        description: channelDesc,
        importance: Importance.max,
        playSound: true,
        enableVibration: true,
      );
      await androidPlugin.createNotificationChannel(channel);
    }

    try {
      final launch =
          await _notificationsPlugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        final payload = launch?.notificationResponse?.payload;
        if (payload != null && payload.isNotEmpty) {
          _pendingPayload = payload;
        }
      }
    } catch (e) {
      appLogError('NotificationService.init launch details', e);
    }
  }

  /// Localized notification channel name/description for the current
  /// app language.
  Future<(String, String)> _localizedChannelTexts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final lang = prefs.getString('app_language') ??
          prefs.getString('language_code') ??
          'de';
      return (
        getText(lang, 'notif_channel_name'),
        getText(lang, 'notif_channel_desc')
      );
    } catch (_) {
      return (
        getText('de', 'notif_channel_name'),
        getText('de', 'notif_channel_desc')
      );
    }
  }

  /// Called when the user taps the notification
  /// (app in foreground or background).
  @pragma('vm:entry-point')
  static void _handleNotificationResponse(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;

    final nav = navigatorKey.currentState;
    if (nav != null) {
      _navigateToDetail(nav, payload);
    } else {
      _pendingPayload = payload;
    }
  }

  /// Called in the background isolate – we only cache the payload here;
  /// the actual navigation is performed by _handleNotificationResponse
  /// once the app is in the foreground.
  @pragma('vm:entry-point')
  static void _handleNotificationBackground(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;
    _pendingPayload = payload;
  }

  /// Opens the detail screen for the device matching the payload.
  static Future<void> _navigateToDetail(
    NavigatorState nav,
    String payload,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('gerate_liste');
      if (raw == null || raw.isEmpty) return;

      final decoded = jsonDecode(raw);
      if (decoded is! List) return;

      final list = decoded
          .whereType<Map>()
          .map((m) => Map<String, String>.from(
              m.map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''))))
          .toList();

      final device = list.firstWhere(
        (d) => d['notificationId'] == payload,
        orElse: () => <String, String>{},
      );

      if (device.isEmpty) return;

      await nav.push(
        MaterialPageRoute(
          builder: (context) => DetailScreen(
            gerat: device,
            onEdit: () {},
          ),
        ),
      );
    } catch (_) {}
  }

  Future<void> planErinnerung({
    required int id,
    required String titel,
    required String text,
    required DateTime datum,
    String? payload,
    Color? accentColor,
  }) async {
    final scheduledDate = tz.TZDateTime.from(datum, tz.local);
    final (channelName, channelDesc) = await _localizedChannelTexts();

    // Exact alarms only when Android allows them (permission granted);
    // otherwise schedule inexact so the reminder is not lost.
    bool exactAllowed = true;
    try {
      final androidPlugin = _notificationsPlugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlugin != null) {
        exactAllowed = await androidPlugin.canScheduleExactNotifications() ?? false;
        // Only request the permission when a reminder is actually being
        // scheduled – not on every app start – and only once: after a
        // denial, schedule inexactly without nagging on every reminder.
        if (!exactAllowed) {
          final prefs = await SharedPreferences.getInstance();
          final askedBefore = prefs.getBool('exact_alarm_asked') ?? false;
          if (!askedBefore) {
            await prefs.setBool('exact_alarm_asked', true);
            await androidPlugin.requestExactAlarmsPermission();
            exactAllowed =
                await androidPlugin.canScheduleExactNotifications() ?? false;
          }
        }
      }
    } catch (_) {
      exactAllowed = false;
    }

    final scheduleMode = exactAllowed
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;

    try {
      await _notificationsPlugin.zonedSchedule(
        id: id,
        title: titel,
        body: text,
        scheduledDate: scheduledDate,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            'garantie_channel_v2',
            channelName,
            channelDescription: channelDesc,
            importance: Importance.max,
            priority: Priority.high,
            visibility: NotificationVisibility.private,
            color: accentColor,
            // Without BigTextStyle Android shows the text on a single line and
            // truncates it with "…". BigTextStyle lets the user expand the
            // notification to see the full text.
            styleInformation: BigTextStyleInformation(text),
          ),
          iOS: const DarwinNotificationDetails(),
        ),
        androidScheduleMode: scheduleMode,
        payload: payload,
      );
    } catch (e) {
      appLogError('NotificationService.schedule exact failed', e);
      // Exact alarms not allowed (permission denied) → inexact alarm.
      try {
        await _notificationsPlugin.zonedSchedule(
          id: id,
          title: titel,
          body: text,
          scheduledDate: scheduledDate,
          notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(
              'garantie_channel_v2',
              'Garantie Erinnerungen',
              channelDescription:
                  'Benachrichtigungen für ablaufende Garantien',
              importance: Importance.max,
              priority: Priority.high,
              visibility: NotificationVisibility.private,
              color: accentColor,
              styleInformation: BigTextStyleInformation(text),
            ),
            iOS: const DarwinNotificationDetails(),
          ),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: payload,
        );
      } catch (e) {
        appLogError('NotificationService.schedule fallback failed', e);
      }
    }
  }

  /// Cancels all scheduled notifications (used by "delete all data").
  Future<void> cancelAllNotifications() async {
    try {
      await _notificationsPlugin.cancelAll();
    } catch (e) {
      appLogError('NotificationService.cancelAll', e);
    }
  }

  Future<void> cancelNotification(int id) async {
    await _notificationsPlugin.cancel(id: id);
  }

  /// Loads the user template from SharedPreferences (empty = legacy format).
  Future<List<Map<String, String>>> _loadTemplate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('notif_template');
      if (raw == null || raw.isEmpty) return <Map<String, String>>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <Map<String, String>>[];
      return decoded
          .whereType<Map>()
          .map((m) => m.map(
              (k, v) => MapEntry(k.toString(), v?.toString() ?? '')))
          // Filter out old detailLink blocks
          .where((p) => p['type'] != 'detailLink' &&
              p['type'] != 'screenshot' &&
              p['type'] != 'photoCount')
          .toList();
    } catch (_) {
      return <Map<String, String>>[];
    }
  }

  Future<void> scheduleNotification({
    required int id,
    required String produktName,
    required String ablaufDatumStr,
    required DateTime benachrichtigungsDatum,
    required String langCode,
    /// Optional: complete device record so that all template blocks
    /// (purchase date, price, retailer, duration, photo count) can be filled in.
    Map<String, String>? gerat,
  }) async {
    try {
      if (!benachrichtigungsDatum.isAfter(DateTime.now())) return;

      final prefs = await SharedPreferences.getInstance();
      final currencySymbol = prefs.getString('currency_symbol') ?? '€';
      final template = await _loadTemplate();
      final separator = NotificationTemplateHelper.resolveSeparator(
        prefs.getString(NotificationTemplateHelper.prefSeparatorMode),
        prefs.getString(NotificationTemplateHelper.prefSeparatorCustom),
      );

      final String titel =
          '${getText(langCode, 'notif_title')}$produktName';

      final String text = NotificationTemplateHelper.buildBody(
        langCode: langCode,
        template: template,
        produktName: produktName,
        ablaufDatumStr: ablaufDatumStr,
        gerat: gerat,
        currencySymbol: currencySymbol,
        referenceDate: benachrichtigungsDatum,
        separator: separator,
      );

      // Payload = notification ID → allows the unique mapping to the
      // device when the notification is tapped.
      // Color: app accent color if the toggle is on – otherwise the
      // custom notification color (if chosen).
      final useAccent = prefs.getBool('notif_use_app_accent') ?? true;
      final accentValue = useAccent
          ? prefs.getInt('accent_color')
          : prefs.getInt('notif_custom_color');
      await planErinnerung(
        id: id,
        titel: titel,
        text: text,
        datum: benachrichtigungsDatum,
        payload: id.toString(),
        accentColor: accentValue == null ? null : Color(accentValue),
      );
    } catch (e) {
      // ignore: empty_catches
    }
  }

  /// Reschedules all stored reminders (e.g. after a color change).
  /// Identical IDs replace the existing notifications.
  Future<void> rescheduleAllFromStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('gerate_liste');
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final lang = prefs.getString('app_language') ??
          prefs.getString('language_code') ??
          'de';
      for (final item in decoded.whereType<Map>()) {
        final device = item.map(
            (k, v) => MapEntry(k.toString(), v?.toString() ?? ''));
        final id = int.tryParse(device['notificationId'] ?? '');
        final reminderRaw = device['erinnerung'] ?? '';
        if (id == null || reminderRaw.isEmpty || reminderRaw == 'Nie') {
          continue;
        }
        final reminder = jsonDecode(reminderRaw);
        if (reminder is! Map) continue;
        final whenRaw = (reminder['ausloeseZeit'] ?? '').toString();
        final when = DateTime.tryParse(whenRaw);
        if (when == null) continue;
        await scheduleNotification(
          id: id,
          produktName: device['name'] ?? '',
          ablaufDatumStr: device['ablaufDatum'] ?? '',
          benachrichtigungsDatum: when,
          langCode: lang,
          gerat: device,
        );
      }
    } catch (_) {
      // ignore: empty_catches
    }
  }
}
