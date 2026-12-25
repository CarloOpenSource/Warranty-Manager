import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:device_preview/device_preview.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:garantiemanager/screens/add_screen.dart';
import 'package:garantiemanager/screens/detail_screen.dart';
import 'package:garantiemanager/screens/expiry_screen.dart';
import 'package:garantiemanager/screens/setting_screen.dart';
import 'package:garantiemanager/screens/settings/update_settings_screen.dart';
import 'package:garantiemanager/screens/settings/widget_settings_screen.dart';
import 'package:garantiemanager/screens/settings/ocr_model_setup.dart';
import 'package:garantiemanager/services/ocr/ocr_model_manager.dart';
import 'package:garantiemanager/services/startup_maintenance.dart';
import 'package:garantiemanager/services/update_service.dart';
import 'package:garantiemanager/screens/splash_screen.dart';
import 'package:garantiemanager/services/notification_service.dart';
import 'package:garantiemanager/services/settings_provider.dart';
import 'package:garantiemanager/services/startup_check.dart';
import 'package:garantiemanager/ui/smooth_animations.dart';
import 'package:garantiemanager/utils/abi_helper.dart';
import 'package:garantiemanager/utils/reminder_widget.dart';
import 'package:garantiemanager/utils/app_log.dart';
import 'package:garantiemanager/ui/app_messenger.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';
import 'package:garantiemanager/services/calendar_service.dart';

import 'package:garantiemanager/screens/tutorial/tutorial.dart';

@pragma('vm:entry-point')
void notificationTapBackground(NotificationResponse notificationResponse) {
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Central error reporting: log instead of failing silently. Errors
  // with a user-facing meaning are handled at their call sites; these
  // handlers are the safety net for everything else.
  FlutterError.onError = (details) {
    appLogError('FlutterError', details.exception, details.stack);
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stackTrace) {
    appLogError('PlatformDispatcher', error, stackTrace);
    return true;
  };
  await NotificationService().init();

  await detectProcessAbi();

  // Clean up update APKs downloaded in earlier sessions.
  await UpdateService.cleanupDownloadedApks();

  // Move photos that still live in the cache directory into the
  // permanent documents folder before any screen reads the device
  // list – the background cache cleanup would otherwise delete them.
  await StartupMaintenance.recoverCachePhotos();

  final List<String> missingFiles = await StartupCheck.findMissingFiles();

  // Allowed:
  //   • portraitUp      → phone upright (default)
  //   • landscapeLeft   → phone rotated left (90°)
  //   • landscapeRight  → phone rotated right (90°, other side)
  //
  // NOT allowed:
  //   • portraitDown    → phone upside down (180°)
  //
  // Reason: portraitDown causes problems with the system navigation bar
  // on many devices (Samsung OneUI, MIUI/HyperOS, Pixel) – the nav bar
  // becomes unreachable, the status bar disappears, and touch gestures
  // are misinterpreted as rotation gestures. Both landscape directions
  // are fine because the system bars stay at their respective screen
  // edge.
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  // edgeToEdge: the app draws behind the status and nav bars; the OS
  // overlays them with transparency. SafeArea ensures that content does
  // not sit underneath them. Prevents the system bars from permanently
  // disappearing after a rotation (immersion mode getting stuck).
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  runApp(
    DevicePreview(
      enabled: kIsWeb,
      builder: (context) => MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ],
        child: MyApp(missingFiles: missingFiles),
      ),
    ),
  );
}

class MyApp extends StatelessWidget {
  final List<String> missingFiles;

  // The user's system setting (Accessibility → font size) is respected
  // throughout the app, but clamped to the range
  // [kMinTextScaleFactor, kMaxTextScaleFactor].
  //
  // kMinTextScaleFactor: prevents text from becoming unreadable due to
  //                      very small system settings.
  // kMaxTextScaleFactor: the "upper maximum". Even if the user sets
  //                      200% in the system, scaling in the app stays
  //                      limited to this factor.
  //
  // To change the maximum, simply adjust kMaxTextScaleFactor
  // (e.g. 1.5 for better accessibility).
  static const double kMinTextScaleFactor = 0.3;
  static const double kMaxTextScaleFactor = 1.5;

  const MyApp({super.key, this.missingFiles = const []});

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);

    return MaterialApp(
      // Global messenger for error messages, usable without a local context.
      scaffoldMessengerKey: appMessengerKey,
      // Navigator key so a notification tap can open the detail screen
      navigatorKey: NotificationService.navigatorKey,
      onGenerateTitle: (context) => getText(settings.languageCode, 'app_title'),
      debugShowCheckedModeBanner: false,
      themeMode: settings.themeMode,
      useInheritedMediaQuery: true,
      locale: DevicePreview.locale(context) ?? Locale(settings.languageCode),
      supportedLocales: const [
        Locale('de', ''),
        Locale('en', ''),
        Locale('fr', ''),
        Locale('es', ''),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],

      builder: (context, child) {
        final MediaQueryData data = MediaQuery.of(context);

        const Size portraitDesignSize = Size(392, 851);
        const Size landscapeDesignSize = Size(851, 392);

        final bool isLandscape = data.orientation == Orientation.landscape;
        final Size designSize =
            isLandscape ? landscapeDesignSize : portraitDesignSize;

        final double scaleX = data.size.width / designSize.width;
        final double scaleY = data.size.height / designSize.height;

        // The system TextScaler is hard-clamped to the allowed range.
        // Because we wrap the entire `child` (incl. the Navigator) in this
        // MediaQuery, the clamp applies app-wide: to all screens, dialogs,
        // bottom sheets and snack bars alike.
        final TextScaler clampedTextScaler = data.textScaler.clamp(
          minScaleFactor: kMinTextScaleFactor,
          maxScaleFactor: kMaxTextScaleFactor,
        );

        final MediaQueryData scaledData = data.copyWith(
          size: designSize,
          textScaler: clampedTextScaler,
          padding: EdgeInsets.fromLTRB(
            data.padding.left / scaleX,
            data.padding.top / scaleY,
            data.padding.right / scaleX,
            data.padding.bottom / scaleY,
          ),
          viewPadding: EdgeInsets.fromLTRB(
            data.viewPadding.left / scaleX,
            data.viewPadding.top / scaleY,
            data.viewPadding.right / scaleX,
            data.viewPadding.bottom / scaleY,
          ),
          viewInsets: EdgeInsets.fromLTRB(
            data.viewInsets.left / scaleX,
            data.viewInsets.top / scaleY,
            data.viewInsets.right / scaleX,
            data.viewInsets.bottom / scaleY,
          ),
        );

        final scaledWidget = MediaQuery(
          data: scaledData,
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: designSize.width,
            maxWidth: designSize.width,
            minHeight: designSize.height,
            maxHeight: designSize.height,
            child: Transform(
              alignment: Alignment.topLeft,
              transform: Matrix4.diagonal3Values(scaleX, scaleY, 1),
              child: SizedBox(
                width: designSize.width,
                height: designSize.height,
                child: child!,
              ),
            ),
          ),
        );
        return DevicePreview.appBuilder(context, scaledWidget);
      },

      theme: settings.applyCustomColors(
        ThemeData(
          brightness: Brightness.light,
          primarySwatch: Colors.blue,
          scaffoldBackgroundColor: const Color(0xFFF4F6F9),
          cardColor: Colors.white,
          // ── Ripple effect: subtle, theme-friendly (no white flash in
          // dark mode) ────────────────────────────────────────────────────
          splashColor: Colors.grey.withValues(alpha: 0.18),
          highlightColor: Colors.grey.withValues(alpha: 0.10),
          // InkSparkle is the modern ripple (Material 3), which adapts to
          // the clipBehavior of the surrounding Card/Container.
          // Falls back to InkRipple on older Android versions.
          splashFactory: InkSparkle.splashFactory,
          cardTheme: CardThemeData(
            clipBehavior: Clip.antiAlias,
            elevation: 2,
            shadowColor: Colors.black.withValues(alpha: 0.2),
            shape: RoundedRectangleBorder(
              borderRadius: const BorderRadius.all(Radius.circular(14)),
              side: BorderSide(color: Colors.grey.withValues(alpha: 0.2)),
            ),
          ),
          listTileTheme: const ListTileThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(14)),
            ),
          ),
          elevatedButtonTheme: ElevatedButtonThemeData(
            style: ElevatedButton.styleFrom(
              elevation: 2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
      ),

      darkTheme: settings.applyCustomColors(
        ThemeData(
          brightness: Brightness.dark,
          primarySwatch: Colors.blue,
          scaffoldBackgroundColor: const Color(0xFF121212),
          cardColor: const Color(0xFF1E1E1E),
          splashColor: Colors.grey.withValues(alpha: 0.18),
          highlightColor: Colors.grey.withValues(alpha: 0.10),
          splashFactory: InkSparkle.splashFactory,
          cardTheme: CardThemeData(
            clipBehavior: Clip.antiAlias,
            elevation: 2,
            shadowColor: Colors.black.withValues(alpha: 0.35),
            shape: RoundedRectangleBorder(
              borderRadius: const BorderRadius.all(Radius.circular(14)),
              side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
            ),
          ),
          listTileTheme: const ListTileThemeData(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(14)),
            ),
          ),
          elevatedButtonTheme: ElevatedButtonThemeData(
            style: ElevatedButton.styleFrom(
              elevation: 2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
      ),
      home: missingFiles.isNotEmpty
          ? StartupErrorScreen(
              missingFiles: missingFiles,
              nextScreenBuilder: () => const SplashScreen(),
            )
          : const SplashScreen(),
    );
  }
}

class GarantieApp extends StatelessWidget {
  const GarantieApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: HomeScreen(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  final List<Map<String, String>>? preloadedListe;
  final String? preloadedDocPath;

  const HomeScreen({
    super.key,
    this.preloadedListe,
    this.preloadedDocPath,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  List<Map<String, String>> _gerateListe = [];
  bool _isLoading = true;

  /// Backup copy of the last non-empty device list (separate prefs key),
  /// used to recover when the stored list cannot be read anymore.
  static const String _listeBackupKey = 'gerate_liste_backup';

  /// True when the stored device list could not be read at all. While
  /// set, saving is blocked so a failed read cannot clobber the stored
  /// string with the empty in-memory list.
  bool _listeSpeicherDefekt = false;
  String _appDocPath = '';

  bool _isTutorialActive = false;

  final GlobalKey _addKey = GlobalKey();
  final GlobalKey _settingsKey = GlobalKey();
  final GlobalKey _notificationsKey = GlobalKey();
  final GlobalKey _demoDeviceKey = GlobalKey();
  final GlobalKey _editButtonKey = GlobalKey();
  final GlobalKey _deleteButtonKey = GlobalKey();
  final GlobalKey _filterKey = GlobalKey();

  final Set<String> _ausgewaehlteKategorien = {};

  final TextEditingController _suchController = TextEditingController();
  String _suchText = '';

  final List<String> _filterKategorieKeys = [
    'electronics', 'furniture', 'household', 'others', 'expired_cat'
  ];

  @override
  void initState() {
    super.initState();

    if (widget.preloadedListe != null && widget.preloadedDocPath != null) {
      _gerateListe = widget.preloadedListe!;
      _appDocPath = widget.preloadedDocPath!;
      _isLoading = false;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _startApp();
      await _processPendingNotificationTap();
    });

    WidgetsBinding.instance.addObserver(this);

    WidgetsBinding.instance.addPostFrameCallback((_) => _checkForUpdates());

    _suchController.addListener(() {
      if (mounted && _suchText != _suchController.text) {
        setState(() {
          _suchText = _suchController.text;
        });
      }
    });
  }

  /// Checks for updates on startup (only if enabled and online).
  DateTime? _lastUpdateCheck;

  Future<void> _checkForUpdates() async {
    final now = DateTime.now();
    if (_lastUpdateCheck != null &&
        now.difference(_lastUpdateCheck!) < const Duration(seconds: 60)) {
      return;
    }
    _lastUpdateCheck = now;
    try {
      final settings = Provider.of<SettingsProvider>(context, listen: false);
      if (settings.updateCheckMode == 'off') return;
      // Update scope "OCR models only": skip the app update check.
      if (settings.updateScope == 'ocr') return;
      final result = await UpdateService.check(
          includeBeta: settings.updateChannel == 'beta');
      if (result != null && mounted) setState(() {});
    } catch (_) {}
  }

  /// Opens the detail screen if needed when the app was started by a
  /// notification tap.
  Future<void> _processPendingNotificationTap() async {
    if (!mounted) return;
    final payload = NotificationService.consumePendingPayload();
    if (payload == null || payload.isEmpty) return;

    final gerat = _gerateListe.firstWhere(
      (g) => g['notificationId'] == payload,
      orElse: () => <String, String>{},
    );
    if (gerat.isEmpty) return;

    await Future.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;

    await Navigator.push(
      context,
      smoothRoute(DetailScreen(
        gerat: gerat,
        onEdit: () => _geratBearbeiten(gerat),
      )),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _suchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkForUpdates();
      // The app may have been brought forward by the launcher's widget
      // settings entry (warm start) – open the settings of that widget.
      _openPendingWidgetConfig();
    }
  }

  /// Opens the widget settings when the app was started or foregrounded
  /// via the launcher's widget configuration entry (trampoline activity).
  Future<void> _openPendingWidgetConfig() async {
    final id = await ReminderWidget.consumePendingConfigId();
    if (id == null || !mounted) return;
    // Give startup dialogs/routes a moment to settle first.
    await Future.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;
    await Navigator.push(
      context,
      smoothRoute(WidgetSettingsScreen(initialWidgetId: id)),
    );
  }

  Future<void> _startApp() async {
    if (widget.preloadedListe == null || widget.preloadedDocPath == null) {
      await _initDocPath();
      await _ladeListe();
    }

    // Keep widget data up to date even after updates/imports.
    await ReminderWidget.update(_gerateListe);

    // Background maintenance: clear stale temporary files, validate the
    // widget data files and compress photos. Runs once per app start
    // and never blocks the UI.
    StartupMaintenance.runBackground();

    // Started via the launcher's widget settings entry → open it directly.
    await _openPendingWidgetConfig();

    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final settings = Provider.of<SettingsProvider>(context, listen: false);

    // One-time migration: move models that the old APK version unpacked
    // from the assets into the new model folder – this keeps OCR working
    // for existing users without a re-download.
    if (!settings.ocrSetupDone) {
      final migrated = await OcrModelManager.migrateLegacyModels();
      if (migrated) {
        await settings.setOcrSetupDone(true);
      }
    }

    final bool isFirstStart = prefs.getBool('is_first_start') ?? true;

    if (isFirstStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _fordereBenachrichtigungDirektAn();
        if (!mounted) return;

        final String osLang = Platform.localeName.split('_')[0].toLowerCase();

        if (['de', 'en', 'fr', 'es'].contains(osLang)) {
          await settings.setLanguage(osLang);
        } else {
          await _zeigeSprachAuswahl();
        }

        if (!mounted) return;
        await _zeigeOcrEinrichtung();
        if (!mounted) return;
        await _zeigeWaehrungsAuswahlStart();
        if (!mounted) return;
        await _zeigeWaehrungsAuswahlMultiStart();

        await prefs.setBool('is_first_start', false);
        _starteTutorialKomplett();
      });
    } else if (!settings.ocrSetupDone && !kIsWeb) {
      // "Later" on first launch: ask again until a deliberate
      // decision (yes/no) has been made.
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _zeigeOcrEinrichtung();
      });
    }
  }

  /// One-time OCR prompt on first start (yes/no, package selection, download).
  Future<void> _zeigeOcrEinrichtung() async {
    if (!mounted || kIsWeb) return;
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    if (settings.ocrSetupDone) return;
    await showOcrFirstStartPrompt(context, settings);
  }

  Future<void> _fordereBenachrichtigungDirektAn() async {
    if (Platform.isAndroid) {
      final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
          FlutterLocalNotificationsPlugin();
      await flutterLocalNotificationsPlugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    }
  }

  Future<void> _zeigeSprachAuswahl() async {
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final lang = settings.languageCode;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(getText(lang, 'select_language'),
              textAlign: TextAlign.center),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                  title: const Text('Deutsch',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 18)),
                  onTap: () {
                    settings.setLanguage('de');
                    Navigator.of(dialogContext).pop();
                  }),
              ListTile(
                  title: const Text('English',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 18)),
                  onTap: () {
                    settings.setLanguage('en');
                    Navigator.of(dialogContext).pop();
                  }),
              ListTile(
                  title: const Text('Français',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 18)),
                  onTap: () {
                    settings.setLanguage('fr');
                    Navigator.of(dialogContext).pop();
                  }),
              ListTile(
                  title: const Text('Español',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 18)),
                  onTap: () {
                    settings.setLanguage('es');
                    Navigator.of(dialogContext).pop();
                  }),
            ],
          ),
        );
      },
    );
  }

  Future<void> _zeigeWaehrungsAuswahlStart() async {
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final lang = settings.languageCode;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(getText(lang, 'currency'), textAlign: TextAlign.center),
          content: SizedBox(
            width: double.maxFinite,
            height: 300,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: appCurrencies.length,
              itemBuilder: (context, index) {
                final item = appCurrencies[index];
                return ListTile(
                  title: Text(
                      '${getText(lang, item['label_key']!)} (${item['symbol']})'),
                  trailing: Text(item['symbol']!,
                      style: const TextStyle(color: Colors.grey)),
                  onTap: () {
                    settings.setCurrency(item['symbol']!);
                    Navigator.of(dialogContext).pop();
                  },
                );
              },
            ),
          ),
        );
      },
    );
  }

  Future<void> _zeigeWaehrungsAuswahlMultiStart() async {
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final lang = settings.languageCode;
    final selected = <String>[settings.currencySymbol];

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setState) {
            return AlertDialog(
              title: Text(getText(lang, 'selected_currencies'),
                  textAlign: TextAlign.center),
              content: SizedBox(
                width: double.maxFinite,
                height: 300,
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: appCurrencies.length,
                  itemBuilder: (context, index) {
                    final item = appCurrencies[index];
                    final symbol = item['symbol']!;
                    final isStandard = symbol == settings.currencySymbol;
                    final isSelected = selected.contains(symbol);
                    return CheckboxListTile(
                      title: Text(
                          '${getText(lang, item['label_key']!)} ($symbol)'),
                      value: isSelected || isStandard,
                      onChanged: isStandard
                          ? null
                          : (val) {
                              setState(() {
                                if (val == true) {
                                  if (selected.length < 10) {
                                    selected.add(symbol);
                                  }
                                } else {
                                  selected.remove(symbol);
                                }
                              });
                            },
                    );
                  },
                ),
              ),
              actions: [
                ElevatedButton(
                  onPressed: () async {
                    if (!selected.contains(settings.currencySymbol)) {
                      selected.add(settings.currencySymbol);
                    }
                    await settings.setSelectedCurrencies(selected);
                    if (dialogContext.mounted) {
                      Navigator.of(dialogContext).pop();
                    }
                  },
                  child: Text(getText(lang, 'ok')),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _starteTutorialKomplett() {
    FocusManager.instance.primaryFocus?.unfocus();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() {
          _isTutorialActive = true;
        });
      }
    });

    TutorialHelper.onTutorialAbbruch = () {
      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _gerateListe.removeWhere((g) => g['isDemo'] == 'true');
              _isTutorialActive = false;
            });
            _speichereListe();
          }
        });
      }
    };

    TutorialHelper.zeigeHauptTutorial(
      context: context,
      filterKey: _filterKey,
      addKey: _addKey,
      onDemoGeraetErstellt: (demoGerat) async {
        final Map<String, String> angepasstesDemoGerat = Map.from(demoGerat);
        angepasstesDemoGerat['bildPfade'] = '';
        angepasstesDemoGerat['isDemo'] = 'true';

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _gerateListe.insert(0, angepasstesDemoGerat);
            });
          }
        });

        await Future.delayed(const Duration(milliseconds: 300));
        if (!mounted) return;

        TutorialHelper.zeigeHomeKlickDetailTutorial(
          context: context,
          demoDeviceKey: _demoDeviceKey,
          onKlickDetail: () async {
            if (!mounted) return;

            await Navigator.push(
              context,
              smoothRoute(DetailScreen(
                gerat: angepasstesDemoGerat,
                isFromTutorial: true,
                onEdit: () {},
              )),
            );

            await Future.delayed(const Duration(milliseconds: 300));
            if (!mounted) return;

            TutorialHelper.zeigeHomeBearbeitenLoeschenGlockeTutorial(
              context: context,
              editButtonKey: _editButtonKey,
              deleteButtonKey: _deleteButtonKey,
              notificationsKey: _notificationsKey,
              onOpenExpiry: () async {
                if (!mounted) return;

                await Navigator.push(
                  context,
                  smoothRoute(ExpiryScreen(
                    gerateListe: _gerateListe,
                    isFromTutorial: true,
                  )),
                );

                await Future.delayed(const Duration(milliseconds: 300));
                if (!mounted) return;

                TutorialHelper.zeigeHomeSettingsUndEndeTutorial(
                  context: context,
                  settingsKey: _settingsKey,
                  hauptBildschirmKey: _filterKey,
                  onTutorialFinished: () {
                    if (mounted) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) {
                          setState(() {
                            if (_gerateListe.isNotEmpty) {
                              _gerateListe
                                  .removeWhere((g) => g['isDemo'] == 'true');
                            }
                            _isTutorialActive = false;
                          });
                          _speichereListe();
                        }
                      });
                    }
                  },
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _initDocPath() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      if (mounted) {
        setState(() {
          _appDocPath = directory.path;
        });
      }
    } catch (e) {
      // ignore
    }
  }

  /// Decodes a stored device list, or null when missing/unreadable.
  List<Map<String, String>>? _decodeGerateListe(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      return decoded
          .whereType<Map>()
          .map((item) => Map<String, String>.from(item
              .map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''))))
          .toList();
    } catch (_) {
      return null;
    }
  }

  Future<void> _ladeListe() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();

      final String? gespeicherterString = prefs.getString('gerate_liste');
      final geladen = _decodeGerateListe(gespeicherterString);
      if (geladen != null) {
        _listeSpeicherDefekt = false;
        // Keep a backup copy of every non-empty list so a later
        // corrupt read can be recovered instead of losing everything.
        if (geladen.isNotEmpty && gespeicherterString != null) {
          await prefs.setString(_listeBackupKey, gespeicherterString);
        }
        if (mounted) {
          setState(() {
            _gerateListe = geladen;
            _isLoading = false;
          });
        }
        return;
      }

      // Stored list missing/corrupt: fall back to the backup copy.
      final backupRaw = prefs.getString(_listeBackupKey);
      final backupListe = _decodeGerateListe(backupRaw);
      if (backupListe != null && backupListe.isNotEmpty) {
        appLogError(
            'Main._ladeListe', 'gerate_liste unreadable, restored from backup');
        _listeSpeicherDefekt = false;
        await prefs.setString('gerate_liste', backupRaw!);
        if (mounted) {
          setState(() {
            _gerateListe = backupListe;
            _isLoading = false;
          });
        }
        return;
      }

      // Nothing readable. When a stored string exists but is broken,
      // block saving so it is not overwritten with an empty list.
      _listeSpeicherDefekt =
          gespeicherterString != null && gespeicherterString.isNotEmpty;
      if (_listeSpeicherDefekt) {
        appLogError('Main._ladeListe', 'stored gerate_liste unreadable');
      }
      if (mounted) {
        setState(() {
          _gerateListe = [];
          _isLoading = false;
        });
      }
    } catch (e, stackTrace) {
      appLogError('Main._ladeListe', e, stackTrace);
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _speichereListe() async {
    // Never overwrite an unreadable stored list with the (empty)
    // in-memory one – that would turn a recoverable read problem
    // into permanent data loss.
    if (_listeSpeicherDefekt) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final String jsonString = jsonEncode(_gerateListe);
      await prefs.setString('gerate_liste', jsonString);
      if (_gerateListe.isNotEmpty) {
        await prefs.setString(_listeBackupKey, jsonString);
      }
      // Supply the home screen widget with the upcoming expiry dates.
      await ReminderWidget.update(_gerateListe);
    } catch (e, stackTrace) {
      appLogError('Main._speichereListe', e, stackTrace);
    }
  }

  DateTime? _parseDatum(String? d) {
    if (d == null) return null;
    final p = d.split('.');
    if (p.length == 3) {
      return DateTime(int.parse(p[2]), int.parse(p[1]), int.parse(p[0]));
    }
    return null;
  }

  String formatiereDatumStr(String? d) {
    if (d == null || d.isEmpty) return '-';
    final p = d.split('.');
    if (p.length == 3) {
      return '${p[0].padLeft(2, '0')}.${p[1].padLeft(2, '0')}.${p[2]}';
    }
    return d;
  }

  List<Map<String, String>> get _gefilterteGerate {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final settings = Provider.of<SettingsProvider>(context, listen: false);

    List<Map<String, String>> gefiltert = _gerateListe.where((gerat) {
      if (_isTutorialActive) return true;

      final ad = _parseDatum(gerat['ablaufDatum']);
      final isExpired = ad != null && ad.isBefore(today);

      final query = _suchText.toLowerCase().trim();
      final name = gerat['name']?.toLowerCase() ?? '';
      final woGekauft = gerat['woGekauft']?.toLowerCase() ?? '';
      final kauf = gerat['kaufDatum']?.toLowerCase() ?? '';
      final ablauf = gerat['ablaufDatum']?.toLowerCase() ?? '';

      final matchesSearch = query.isEmpty ||
          name.contains(query) ||
          woGekauft.contains(query) ||
          kauf.contains(query) ||
          ablauf.contains(query);

      if (!matchesSearch) return false;

      if (_ausgewaehlteKategorien.isEmpty) {
        if (isExpired) return false;
      } else {
        bool isExpiredSelected =
            _ausgewaehlteKategorien.contains('expired_cat');
        bool catMatch = _ausgewaehlteKategorien.contains(gerat['kategorie']);

        if (isExpiredSelected) {
          if (_ausgewaehlteKategorien.length == 1) {
            if (!isExpired) return false;
          } else {
            if (!isExpired && !catMatch) return false;
          }
        } else {
          if (isExpired) return false;
          if (!catMatch) return false;
        }
      }

      return true;
    }).toList();

    switch (settings.sortOrder) {
      case 'z_a':
        gefiltert.sort((a, b) => (b['name'] ?? '')
            .toLowerCase()
            .compareTo((a['name'] ?? '').toLowerCase()));
        break;
      case 'newest':
        gefiltert.sort((a, b) {
          final da = _parseDatum(a['kaufDatum']) ?? DateTime(1900);
          final db = _parseDatum(b['kaufDatum']) ?? DateTime(1900);
          return db.compareTo(da);
        });
        break;
      case 'oldest':
        gefiltert.sort((a, b) {
          final da = _parseDatum(a['kaufDatum']) ?? DateTime(1900);
          final db = _parseDatum(b['kaufDatum']) ?? DateTime(1900);
          return da.compareTo(db);
        });
        break;
      case 'expiry_asc':
        gefiltert.sort((a, b) {
          final da = _parseDatum(a['ablaufDatum']) ?? DateTime(2099);
          final db = _parseDatum(b['ablaufDatum']) ?? DateTime(2099);
          return da.compareTo(db);
        });
        break;
      case 'a_z':
      default:
        gefiltert.sort((a, b) => (a['name'] ?? '')
            .toLowerCase()
            .compareTo((b['name'] ?? '').toLowerCase()));
        break;
    }

    if (_isTutorialActive) {
      final demoIndex = gefiltert.indexWhere((g) => g['isDemo'] == 'true');
      if (demoIndex != -1) {
        final demoDevice = gefiltert.removeAt(demoIndex);
        gefiltert.insert(0, demoDevice);
      }
    }

    return gefiltert;
  }

  Future<void> _geratLoeschen(Map<String, String> gerat) async {
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final lang = settings.languageCode;

    final bool? loeschenBestaetigt = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(getText(lang, 'delete_device_title')),
          content: Text(getText(lang, 'delete_device_desc')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(getText(lang, 'cancel')),
            ),
            ElevatedButton(
              style:
                  ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(getText(lang, 'delete'),
                  style: const TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );

    if (loeschenBestaetigt == true) {
      try {
        if (gerat['notificationId'] != null) {
          final int? id = int.tryParse(gerat['notificationId']!);
          if (id != null) {
            await NotificationService().cancelNotification(id);
          }
        }
      } catch (e) {
        // ignore
      }

      try {
        final calendarEventId = gerat['calendarEventId'];
        if (calendarEventId != null &&
            calendarEventId.isNotEmpty &&
            settings.preferredCalendarApp != 'ics') {
          await CalendarService().deleteEvent(
            eventId: calendarEventId,
            providerId: settings.preferredCalendarApp,
          );
        }
      } catch (_) {}

      if (mounted) {
        setState(() {
          _gerateListe.remove(gerat);
          _gerateListe.removeWhere((g) =>
              g['name'] == gerat['name'] &&
              g['kaufDatum'] == gerat['kaufDatum'] &&
              g['ablaufDatum'] == gerat['ablaufDatum'] &&
              g['woGekauft'] == gerat['woGekauft']);
        });
        await _speichereListe();
      }
    }
  }

  Future<void> _geratBearbeiten(Map<String, String> gerat) async {
    final originalGeratStr = jsonEncode(gerat);

    final aktualisiertesGerat = await Navigator.push(
      context,
      smoothRoute(AddScreen(
        bearbeitenGerat: gerat,
        existingDevices: _gerateListe,
      )),
    );

    if (aktualisiertesGerat != null &&
        aktualisiertesGerat is Map<String, String>) {
      int index = _gerateListe.indexOf(gerat);
      if (index == -1) {
        index =
            _gerateListe.indexWhere((g) => jsonEncode(g) == originalGeratStr);
      }

      if (index != -1 && mounted) {
        setState(() {
          _gerateListe[index] = aktualisiertesGerat;
        });
        await _speichereListe();
      }
    }
  }

  Widget _buildCardContent(
    BuildContext context,
    Map<String, String> gerat,
    List<String> pfade,
    bool isExpired,
    String ladenUndPreis,
    int index, {
    bool forSwipe = false,
  }) {
    final settings = Provider.of<SettingsProvider>(context);
    final lang = settings.languageCode;
    final useAmPm = settings.useAmPm;

    final showSwipeGestures = settings.useSwipeActions && !_isTutorialActive;

    return Card(
      key: (index == 0 && _isTutorialActive) ? _demoDeviceKey : null,
      elevation: 2,
      margin: forSwipe
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(vertical: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: Theme.of(context).dividerColor.withValues(alpha: 0.15),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: _isTutorialActive
            ? () {}
            : () async {
                await Navigator.push(
                  context,
                  smoothRoute(DetailScreen(
                    gerat: gerat,
                    onEdit: () => _geratBearbeiten(gerat),
                  )),
                );
                if (mounted) setState(() {});
              },
        child: Padding(
          padding: const EdgeInsets.all(12.0),
          child: Row(
            children: [
              SizedBox(
                width: 75,
                height: 75,
                child: Builder(
                  builder: (context) {
                    // Prefer tile images (preview), otherwise receipt photos
                    final kachelPfadeText = gerat['kachelPfade'];
                    final kachelListe =
                        (kachelPfadeText != null && kachelPfadeText.isNotEmpty)
                            ? kachelPfadeText
                                .split(',')
                                .where((p) => p.trim().isNotEmpty)
                                .toList()
                            : <String>[];
                    final anzeigePfade =
                        kachelListe.isNotEmpty ? kachelListe : pfade;

                    if (anzeigePfade.isEmpty) {
                      return Container(
                        decoration: BoxDecoration(
                          color: settings.appButtonColor
                              .withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(Icons.receipt_long,
                            color: settings.appButtonColor, size: 28),
                      );
                    }

                    final anzahl = anzeigePfade.length;
                    return GridView.builder(
                      physics: const NeverScrollableScrollPhysics(),
                      padding: EdgeInsets.zero,
                      gridDelegate:
                          SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: anzahl == 1 ? 1 : 2,
                        crossAxisSpacing: 3,
                        mainAxisSpacing: 3,
                        childAspectRatio: anzahl == 2 ? 0.5 : 1.0,
                      ),
                      itemCount: anzeigePfade.take(4).length,
                      itemBuilder: (context, imgIndex) {
                        final reinerName = anzeigePfade[imgIndex].trim();
                        final String vollstaendigerPfad = (reinerName
                                    .contains('/') ||
                                reinerName.contains('\\'))
                            ? reinerName
                            : '$_appDocPath/$reinerName';

                        final File imageFile = File(vollstaendigerPfad);
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Image.file(
                            imageFile,
                            fit: BoxFit.cover,
                            cacheWidth: 200,
                            errorBuilder: (context, error, stackTrace) {
                              return Container(
                                color: settings.appButtonColor
                                    .withValues(alpha: 0.1),
                                child: Icon(Icons.receipt_long,
                                    size: 16,
                                    color: settings.appButtonColor),
                              );
                            },
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              const SizedBox(width: 14),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      gerat['name'] ?? getText(lang, 'unknown'),
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 16),
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),

                    Row(
                      children: [
                        const Icon(Icons.store, size: 14, color: Colors.grey),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            ladenUndPreis,
                            style: const TextStyle(
                                color: Colors.grey, fontSize: 13),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),

                    Row(
                      children: [
                        Icon(
                            isExpired
                                ? Icons.event_busy
                                : Icons.date_range,
                            size: 14,
                            color: isExpired ? Colors.redAccent : Colors.grey),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            '${formatiereDatumStr(gerat['kaufDatum'])}  —  ${formatiereDatumStr(gerat['ablaufDatum'])}',
                            style: TextStyle(
                              color: isExpired
                                  ? Colors.redAccent
                                  : Colors.grey[700],
                              fontWeight: isExpired
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              fontSize: 13,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),

                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.notifications_active,
                            size: 14, color: Colors.orangeAccent),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Builder(
                            builder: (context) {
                              String display =
                                  '${getText(lang, 'reminder')}: ${getText(lang, 'unknown')}';
                              final raw = gerat['erinnerung'];

                              if (raw == null || raw == 'Nie') {
                                display =
                                    '${getText(lang, 'reminder')}: ${getText(lang, 'never')}';
                              } else {
                                try {
                                  final decoded = jsonDecode(raw);
                                  if (decoded['ausloeseZeit'] != null) {
                                    final dt = DateTime.parse(
                                        decoded['ausloeseZeit']);
                                    display =
                                        '${getText(lang, 'reminder')}: ${localizeReminderDate(dt, lang, useAmPm)}';
                                  }
                                } catch (_) {
                                  display =
                                      '${getText(lang, 'reminder')}: $raw';
                                }
                              }
                              return Text(
                                display,
                                style: const TextStyle(
                                    color: Colors.orangeAccent,
                                    fontSize: 12),
                                overflow: TextOverflow.visible,
                                softWrap: true,
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              if (!showSwipeGestures)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: (index == 0 && _isTutorialActive)
                          ? _editButtonKey
                          : null,
                      icon: Icon(Icons.edit_outlined,
                          color: settings.appButtonColor, size: 22),
                      onPressed: _isTutorialActive
                          ? () {}
                          : () => _geratBearbeiten(gerat),
                    ),
                    IconButton(
                      key: (index == 0 && _isTutorialActive)
                          ? _deleteButtonKey
                          : null,
                      icon: const Icon(Icons.delete_outline,
                          color: Colors.redAccent, size: 22),
                      onPressed: _isTutorialActive
                          ? () {}
                          : () => _geratLoeschen(gerat),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final gefilterteListe = _gefilterteGerate;

    final settings = Provider.of<SettingsProvider>(context);
    final lang = settings.languageCode;

    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final showSwipeGestures = settings.useSwipeActions && !_isTutorialActive;

    return PopScope(
      canPop: !_isTutorialActive,
      onPopInvokedWithResult: (didPop, result) {},
      child: Scaffold(
        appBar: AppBar(
          title: Text(getText(lang, 'app_title')),
          toolbarHeight: isLandscape ? 40.0 : 56.0,
        ),
        // AbsorbPointer blocks all interaction during the tutorial.
        // SafeArea(top: false) keeps the content from disappearing
        // behind the system navigation bar.
        body: AbsorbPointer(
          absorbing: _isTutorialActive,
          child: SafeArea(
            top: false,
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 800),
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Column(
                          children: [
                            if (UpdateService.hasUpdate)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: _isTutorialActive
                                      ? null
                                      : () {
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) =>
                                                  const UpdateSettingsScreen(),
                                            ),
                                          );
                                        },
                                  child: Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: Colors.orange
                                          .withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                          color: Colors.orange
                                              .withValues(alpha: 0.4)),
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.system_update,
                                            size: 16, color: Colors.orange),
                                        const SizedBox(width: 8),
                                        Text(
                                          getText(lang, 'update_available'),
                                          style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            SizedBox(
                              key: _filterKey,
                              width: double.infinity,
                              child: Column(
                                children: [
                                  TextField(
                                    controller: _suchController,
                                    readOnly: _isTutorialActive,
                                    inputFormatters: [
                                      LengthLimitingTextInputFormatter(30),
                                    ],
                                    onChanged: (wert) {
                                      setState(() {
                                        _suchText = wert;
                                      });
                                    },
                                    decoration: InputDecoration(
                                      hintText: getText(lang, 'search_hint'),
                                      prefixIcon: Icon(Icons.search,
                                          color: settings.appButtonColor,
                                          size: 20),
                                      suffixIcon: _suchText.isNotEmpty
                                          ? IconButton(
                                              icon: const Icon(Icons.clear,
                                                  size: 18),
                                              onPressed: _isTutorialActive
                                                  ? () {}
                                                  : () {
                                                      _suchController.clear();
                                                      setState(() =>
                                                          _suchText = '');
                                                    },
                                            )
                                          : null,
                                      filled: true,
                                      fillColor:
                                          Theme.of(context).cardColor,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              vertical: 0, horizontal: 8),
                                      border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(10)),
                                    ),
                                  ),

                                  const SizedBox(height: 10),

                                  SizedBox(
                                    height: 45,
                                    child: ListView.builder(
                                      scrollDirection: Axis.horizontal,
                                      itemCount: _filterKategorieKeys.length,
                                      itemBuilder: (context, index) {
                                        final katKey =
                                            _filterKategorieKeys[index];
                                        final istAusgewaehlt =
                                            _ausgewaehlteKategorien
                                                .contains(katKey);

                                        return Padding(
                                          padding: const EdgeInsets.only(
                                              right: 6),
                                          child: FilterChip(
                                            label: Text(
                                                getText(lang, katKey)),
                                            selected: istAusgewaehlt,
                                            selectedColor:
                                                settings.appButtonColor,
                                            checkmarkColor: settings
                                                .onAppButtonColor,
                                            labelStyle: TextStyle(
                                              color: istAusgewaehlt
                                                  ? settings
                                                      .onAppButtonColor
                                                  : Theme.of(context)
                                                      .textTheme
                                                      .bodyMedium
                                                      ?.color,
                                              fontWeight: istAusgewaehlt
                                                  ? FontWeight.bold
                                                  : FontWeight.normal,
                                            ),
                                            backgroundColor:
                                                Theme.of(context)
                                                    .cardColor,
                                            onSelected: _isTutorialActive
                                                ? (selected) {}
                                                : (selected) {
                                                    setState(() {
                                                      if (selected) {
                                                        _ausgewaehlteKategorien
                                                            .add(katKey);
                                                      } else {
                                                        _ausgewaehlteKategorien
                                                            .remove(katKey);
                                                      }
                                                    });
                                                  },
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            const SizedBox(height: 12),
                            Expanded(
                              child: gefilterteListe.isEmpty
                                  ? (_gerateListe.isEmpty
                                      ? Center(
                                          child: SingleChildScrollView(
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.all(32.0),
                                              child: Column(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  Icon(
                                                      Icons
                                                          .devices_other_rounded,
                                                      size: 80,
                                                      color: Colors
                                                          .grey[400]),
                                                  const SizedBox(height: 20),
                                                  Text(
                                                    getText(
                                                        lang, 'no_devices'),
                                                    textAlign:
                                                        TextAlign.center,
                                                    style: const TextStyle(
                                                        fontSize: 20,
                                                        fontWeight:
                                                            FontWeight.bold),
                                                  ),
                                                  const SizedBox(height: 10),
                                                  Text(
                                                    getText(lang,
                                                        'no_devices_desc'),
                                                    textAlign:
                                                        TextAlign.center,
                                                    style: TextStyle(
                                                        fontSize: 14,
                                                        color:
                                                            Colors.grey[600],
                                                        height: 1.4),
                                                  ),
                                                  const SizedBox(height: 24)
                                                ],
                                              ),
                                            ),
                                          ),
                                        )
                                      : Center(
                                          child: SingleChildScrollView(
                                            child: Text(getText(
                                                lang, 'no_search_results')),
                                          ),
                                        ))
                                  : ListView.builder(
                                      scrollCacheExtent:
                                          const ScrollCacheExtent.pixels(
                                              500.0),
                                      // Bottom padding so the last card is
                                      // not hidden by the FAB / navigation bar.
                                      padding: const EdgeInsets.only(
                                          top: 0, bottom: 90),
                                      itemCount: gefilterteListe.length,
                                      itemBuilder: (context, index) {
                                        final gerat =
                                            gefilterteListe[index];
                                        final String? bildPfadeText =
                                            gerat['bildPfade'];
                                        final List<String> pfade =
                                            (bildPfadeText != null &&
                                                    bildPfadeText.isNotEmpty)
                                                ? bildPfadeText.split(',')
                                                : [];

                                        final ad = _parseDatum(
                                            gerat['ablaufDatum']);
                                        final now = DateTime.now();
                                        final isExpired = ad != null &&
                                            ad.isBefore(DateTime(now.year,
                                                now.month, now.day));

                                        String woText = (gerat['woGekauft'] ==
                                                    'Unbekannt' ||
                                                gerat['woGekauft'] == null ||
                                                gerat['woGekauft']!.isEmpty)
                                            ? getText(lang, 'unknown')
                                            : gerat['woGekauft']!;

                                        String waehrung =
                                            gerat['waehrung'] ??
                                                settings.currencySymbol;
                                        String preis = gerat['preis'] ?? '';
                                        String preisText =
                                            (preis.isNotEmpty &&
                                                    preis != 'Unbekannt')
                                                ? '$preis $waehrung'
                                                : '';
                                        String ladenUndPreis =
                                            preisText.isNotEmpty
                                                ? '$woText  |  $preisText'
                                                : woText;

                                        if (showSwipeGestures) {
                                          final isRightEdit =
                                              settings.swipeRightAction ==
                                                  'edit';
                                          final radius =
                                              BorderRadius.circular(
                                                  settings.tileBorderRadius);

                                          final Color rechtsWischFarbe =
                                              isRightEdit
                                                  ? Colors.blue.shade600
                                                  : Colors
                                                      .redAccent.shade400;
                                          final Color linksWischFarbe =
                                              isRightEdit
                                                  ? Colors
                                                      .redAccent.shade400
                                                  : Colors.blue.shade600;

                                          // Current swipe direction
                                          // (null = idle) – determines the
                                          // color of the backdrop visible
                                          // behind the card's rounded corners.
                                          DismissDirection? aktiveRichtung;

                                          return Padding(
                                            padding: const EdgeInsets
                                                .symmetric(vertical: 8),
                                            child: StatefulBuilder(
                                              builder:
                                                  (context, setSwipeState) {
                                                return ClipRRect(
                                                  borderRadius: radius,
                                                  child: Stack(
                                                    children: [
                                                      Positioned.fill(
                                                        child: ColoredBox(
                                                          color: aktiveRichtung ==
                                                                  null
                                                              ? Colors
                                                                  .transparent
                                                              : (aktiveRichtung ==
                                                                      DismissDirection
                                                                          .startToEnd
                                                                  ? rechtsWischFarbe
                                                                  : linksWischFarbe),
                                                        ),
                                                      ),
                                                      Dismissible(
                                                        key: ValueKey(gerat[
                                                                    'name']! +
                                                            (gerat['kaufDatum'] ??
                                                                '') +
                                                            index.toString()),
                                                        onUpdate: (details) {
                                                          final DismissDirection?
                                                              neu = details
                                                                      .progress >
                                                                  0
                                                              ? details
                                                                  .direction
                                                              : null;
                                                          if (neu !=
                                                              aktiveRichtung) {
                                                            setSwipeState(() =>
                                                                aktiveRichtung =
                                                                    neu);
                                                          }
                                                        },
                                                        background: Container(
                                                          color:
                                                              rechtsWischFarbe,
                                                          alignment: Alignment
                                                              .centerLeft,
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                                  horizontal:
                                                                      24),
                                                          child: Icon(
                                                            isRightEdit
                                                                ? Icons.edit
                                                                : Icons.delete,
                                                            color:
                                                                Colors.white,
                                                            size: 28,
                                                          ),
                                                        ),
                                                        secondaryBackground:
                                                            Container(
                                                          color:
                                                              linksWischFarbe,
                                                          alignment: Alignment
                                                              .centerRight,
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                                  horizontal:
                                                                      24),
                                                          child: Icon(
                                                            isRightEdit
                                                                ? Icons.delete
                                                                : Icons.edit,
                                                            color:
                                                                Colors.white,
                                                            size: 28,
                                                          ),
                                                        ),
                                                        confirmDismiss:
                                                            (direction) async {
                                                          if (direction ==
                                                              DismissDirection
                                                                  .startToEnd) {
                                                            if (isRightEdit) {
                                                              _geratBearbeiten(
                                                                  gerat);
                                                              return false;
                                                            } else {
                                                              await _geratLoeschen(
                                                                  gerat);
                                                              return false;
                                                            }
                                                          } else {
                                                            if (isRightEdit) {
                                                              await _geratLoeschen(
                                                                  gerat);
                                                              return false;
                                                            } else {
                                                              _geratBearbeiten(
                                                                  gerat);
                                                              return false;
                                                            }
                                                          }
                                                        },
                                                        child:
                                                            _buildCardContent(
                                                                context,
                                                                gerat,
                                                                pfade,
                                                                isExpired,
                                                                ladenUndPreis,
                                                                index,
                                                                forSwipe: true),
                                                      ),
                                                    ],
                                                  ),
                                                );
                                              },
                                            ),
                                          );
                                        }

                                        return _buildCardContent(
                                            context,
                                            gerat,
                                            pfade,
                                            isExpired,
                                            ladenUndPreis,
                                            index);
                                      },
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ),

        floatingActionButtonLocation:
            FloatingActionButtonLocation.centerDocked,
        floatingActionButton: FloatingActionButton(
          key: _addKey,
          backgroundColor: settings.appButtonColor,
          onPressed: _isTutorialActive
              ? () {}
              : () async {
                  final neuesGerat = await Navigator.push(
                    context,
                    smoothRoute(AddScreen(existingDevices: _gerateListe)),
                  );

                  if (neuesGerat != null && neuesGerat is Map<String, String>) {
                    setState(() {
                      _gerateListe.insert(0, neuesGerat);
                    });
                    _speichereListe();
                  }
                },
          child:
              Icon(Icons.add, color: settings.onAppButtonColor, size: 28),
        ),
        // SafeArea sits INSIDE the BottomAppBar so that the
        // CircularNotchedRectangle notch stays exactly centered and the
        // FAB (centerDocked) sits cleanly in the notch – also in
        // landscape mode.
        bottomNavigationBar: BottomAppBar(
          shape: const CircularNotchedRectangle(),
          color: settings.bottomBarColor(context),
          height: (isLandscape ? 48.0 : 56.0) +
              MediaQuery.of(context).padding.bottom,
          padding: EdgeInsets.zero,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    key: _notificationsKey,
                    icon: Icon(Icons.notifications_active,
                        color: settings.bottomBarIconColor(context)),
                    onPressed: _isTutorialActive
                        ? () {}
                        : () async {
                            final aktualisierteListe = await Navigator.push(
                              context,
                              smoothRoute(
                                  ExpiryScreen(gerateListe: _gerateListe)),
                            );

                            if (aktualisierteListe != null &&
                                aktualisierteListe
                                    is List<Map<String, String>>) {
                              setState(() {
                                _gerateListe.clear();
                                _gerateListe.addAll(aktualisierteListe);
                              });
                              _speichereListe();
                            }
                          },
                  ),

                  IconButton(
                    key: _settingsKey,
                    icon: Icon(Icons.settings,
                        color: settings.bottomBarIconColor(context)),
                    onPressed: _isTutorialActive
                        ? () {}
                        : () {
                            Navigator.push(
                              context,
                              smoothRoute(SettingsScreen(
                                onRestartTutorial: () {
                                  Navigator.pop(context);
                                  _starteTutorialKomplett();
                                },
                                onAllDataDeleted: () {
                                  Navigator.of(context).pushAndRemoveUntil(
                                    MaterialPageRoute(
                                        builder: (context) =>
                                            const SplashScreen()),
                                    (route) => false,
                                  );
                                },
                                onDataImported: () async {
                                  Navigator.pop(context);
                                  await _ladeListe();
                                  if (mounted) setState(() {});
                                },
                              )),
                            );
                          },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}