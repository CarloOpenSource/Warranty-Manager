import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../Services/settings_provider.dart';
import '../Services/notification_service.dart';
import 'package:garantiemanager/Manual/tutorial.dart';
import 'dart:convert';
import '../Services/calendar_service.dart';
import 'package:garantiemanager/Screens/edit_screen.dart';
import 'package:share_plus/share_plus.dart';
import 'package:garantiemanager/Services/OCR/ocr_service.dart'
    if (dart.library.html) 'package:garantiemanager/Services/OCR/ocr_service_web.dart';
import 'package:garantiemanager/Services/OCR/ocr_model_manager.dart';
import 'package:garantiemanager/Services/OCR/ocr_spellchecker.dart';
import 'package:garantiemanager/Services/OCR/layout_product_extractor.dart';
import '../Services/Helpers/app_messenger.dart';
import '../Services/Helpers/app_design.dart';
import 'package:image/image.dart' as img;
import '../Services/Helpers/snackbar_helper.dart';
import 'Setting/ocr_model_setup.dart';

class _SettingsTimeLocalizations extends DefaultMaterialLocalizations {
  final String lang;
  const _SettingsTimeLocalizations(this.lang);

  @override
  String get okButtonLabel => getText(lang, 'ok');
  @override
  String get cancelButtonLabel => getText(lang, 'cancel').toUpperCase();
  @override
  String get timePickerDialHelpText => getText(lang, 'time_picker_dial_help');
  @override
  String get timePickerInputHelpText => getText(lang, 'time_picker_input_help');
  @override
  String get timePickerHourLabel => getText(lang, 'time_picker_hour');
  @override
  String get timePickerMinuteLabel => getText(lang, 'time_picker_minute');
  @override
  String get dialModeButtonLabel => getText(lang, 'time_picker_dial_mode');
  @override
  String get inputTimeModeButtonLabel => getText(lang, 'time_picker_input_mode');
  @override
  String get invalidTimeLabel => getText(lang, 'time_picker_invalid');
  @override
  String get timePickerHourModeAnnouncement => getText(lang, 'time_picker_hour_announce');
  @override
  String get timePickerMinuteModeAnnouncement => getText(lang, 'time_picker_minute_announce');
  @override
  String get anteMeridiemAbbreviation => getText(lang, 'time_am');
  @override
  String get postMeridiemAbbreviation => getText(lang, 'time_pm');
}

class _SettingsTimeLocalizationsDelegate extends LocalizationsDelegate<MaterialLocalizations> {
  final String lang;
  const _SettingsTimeLocalizationsDelegate(this.lang);

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<MaterialLocalizations> load(Locale locale) async {
    return _SettingsTimeLocalizations(lang);
  }

  @override
  bool shouldReload(_SettingsTimeLocalizationsDelegate old) => old.lang != lang;
}

class AddScreen extends StatefulWidget {
  final Map<String, String>? bearbeitenGerat;
  final bool isFromTutorial;
  final List<Map<String, String>>? existingDevices;

  const AddScreen({
    super.key,
    this.bearbeitenGerat,
    this.isFromTutorial = false,
    this.existingDevices,
  });

  @override
  State<AddScreen> createState() => _AddScreenState();
}

class _AddScreenState extends State<AddScreen> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _woGekauftController = TextEditingController();
  final TextEditingController _herstellerController = TextEditingController();
  final TextEditingController _preisController = TextEditingController();
  final TextEditingController _eigeneGarantieController = TextEditingController(text: '1');
  final TextEditingController _bemerkungController = TextEditingController();

  final GlobalKey _nameKey = GlobalKey();
  final GlobalKey _kaufdetailsKey = GlobalKey();
  final GlobalKey _garantieKey = GlobalKey();
  final GlobalKey _timerKey = GlobalKey();
  final GlobalKey _fotosKey = GlobalKey();
  final GlobalKey _saveKey = GlobalKey();

  DateTime _kaufDatum = DateTime.now();
  int _garantieMonate = 24;
  String _eigeneGarantieEinheit = 'Jahre';
  bool _istEigeneGarantieSelected = false;
  String _kategorie = 'electronics';

  // Version-Counter für Bilder, um Cache zu umgehen nach Bearbeitung
  final Map<String, int> _imageVersions = {};

  void _incrementImageVersion(String path) {
    setState(() {
      _imageVersions[path] = (_imageVersions[path] ?? 0) + 1;
    });
  }

  bool _erinnerungNie = false;
  DateTime? _erinnerungsDatum;
  TimeOfDay? _erinnerungsUhrzeit;

  String? _selectedWaehrung;
  bool _waehrungInitialisiert = false;

  bool _nameError = false;
  bool _woGekauftError = false;
  bool _herstellerError = false;
  bool _preisError = false;
  bool _fotoError = false;
  bool _dauerError = false;

  bool _showFotoInfo = false;

  final List<String> _kategorieKeys = ['electronics', 'furniture', 'household', 'others'];

  final Map<int, String> _garantieOptionen = {
    6: '6 Monate',
    12: '1 Jahr',
    24: '2 Jahre',
    36: '3 Jahre',
    60: '5 Jahre'
  };

  List<XFile> _bonBilder = [];

  Set<String> _kachelAuswahl = {};

  final ImagePicker _picker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _eigeneGarantieController.addListener(_updateState);
    _erinnerungsUhrzeit = TimeOfDay.now();

    if (widget.isFromTutorial) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final route = ModalRoute.of(context);
        if (route != null) {
          void handler(AnimationStatus status) {
            if (status == AnimationStatus.completed) {
              route.animation?.removeStatusListener(handler);
              if (!mounted) return;
              final lang = Provider.of<SettingsProvider>(context, listen: false).languageCode;
              TutorialHelper.zeigeAddDeviceTutorial(
                context: context,
                nameKey: _nameKey,
                kaufdetailsKey: _kaufdetailsKey,
                garantieKey: _garantieKey,
                timerKey: _timerKey,
                fotosKey: _fotosKey,
                saveKey: _saveKey,
                onSaveDemo: () {
                  _nameController.text = getText(lang, 'demo_product');
                  _woGekauftController.text = getText(lang, 'demo_store');
                  _preisController.text = '149.99';
                  _speichern();
                },
              );
            }
          }
          route.animation?.addStatusListener(handler);
        }
      });
    }

    bool standardKachelGeladen = false;

    if (widget.bearbeitenGerat != null) {
      final g = widget.bearbeitenGerat!;
      _nameController.text = g['name'] ?? '';

      String rawPreis = g['preis'] ?? '';
      _preisController.text = rawPreis.replaceAll(RegExp(r'[^\d.,]'), '').trim();

      _woGekauftController.text = (g['woGekauft'] == 'Unbekannt') ? '' : (g['woGekauft'] ?? '');
      _herstellerController.text = (g['hersteller'] == 'Unbekannt') ? '' : (g['hersteller'] ?? '');
       _selectedWaehrung = g['waehrung'];
      _bemerkungController.text = g['bemerkung'] ?? '';

      if (g['kategorie'] != null && _kategorieKeys.contains(g['kategorie'])) {
        _kategorie = g['kategorie']!;
      } else {
        _kategorie = _kategorieKeys.first;
      }

      if (g['kaufDatum'] != null && g['kaufDatum']!.isNotEmpty) {
        try {
          final teile = g['kaufDatum']!.split('.');
          if (teile.length == 3) {
            _kaufDatum = DateTime(int.parse(teile[2]), int.parse(teile[1]), int.parse(teile[0]));
          }
        } catch (_) {}
      }

      if (g['garantieDauer'] != null && g['garantieDauer']!.isNotEmpty) {
        final gText = g['garantieDauer']!;
        final lowerG = gText.toLowerCase();
        bool isStandard = false;

        for (var entry in _garantieOptionen.entries) {
          if (gText == entry.value) {
            _garantieMonate = entry.key;
            _istEigeneGarantieSelected = false;
            isStandard = true;
            standardKachelGeladen = true;
            break;
          }
        }

        if (!isStandard) {
          _istEigeneGarantieSelected = true;
          final numMatch = RegExp(r'\d+').firstMatch(gText);
          int rawWert = numMatch != null ? int.parse(numMatch.group(0)!) : 1;

          if (lowerG.contains('woche')) {
            if (rawWert > 0 && rawWert % 52 == 0) {
              _eigeneGarantieEinheit = 'Jahre';
              _eigeneGarantieController.text = (rawWert ~/ 52).toString();
            } else if (rawWert > 0 && rawWert % 4 == 0) {
              _eigeneGarantieEinheit = 'Monate';
              _eigeneGarantieController.text = (rawWert ~/ 4).toString();
            } else {
              _eigeneGarantieEinheit = 'Wochen';
              _eigeneGarantieController.text = rawWert.toString();
            }
          } else if (lowerG.contains('monat')) {
            if (rawWert > 0 && rawWert % 12 == 0) {
              _eigeneGarantieEinheit = 'Jahre';
              _eigeneGarantieController.text = (rawWert ~/ 12).toString();
            } else {
              _eigeneGarantieEinheit = 'Monate';
              _eigeneGarantieController.text = rawWert.toString();
            }
          } else {
            _eigeneGarantieEinheit = 'Jahre';
            _eigeneGarantieController.text = rawWert.toString();
          }
        }
      }

      if (g['erinnerung'] != null && g['erinnerung']!.isNotEmpty) {
        if (g['erinnerung'] == 'Nie') {
          _erinnerungNie = true;
        } else {
          _erinnerungNie = false;
          try {
            Map<String, dynamic> timerData = jsonDecode(g['erinnerung']!);
            if (timerData['ausloeseZeit'] != null) {
              DateTime saved = DateTime.parse(timerData['ausloeseZeit']);
              _erinnerungsDatum = DateTime(saved.year, saved.month, saved.day);
              _erinnerungsUhrzeit = TimeOfDay(hour: saved.hour, minute: saved.minute);
            }
          } catch (e) {
            //ignore
          }
        }
      }

      if (g['bildPfade'] != null && g['bildPfade']!.isNotEmpty) {
        _bonBilder = g['bildPfade']!
            .split(',')
            .where((p) => p.trim().isNotEmpty)
            .map((p) => XFile(p.trim()))
            .toList();
      }

      if (g['kachelPfade'] != null && g['kachelPfade']!.isNotEmpty) {
        final gueltigeBonPfade = _bonBilder.map((f) => f.path).toSet();
        _kachelAuswahl = g['kachelPfade']!
            .split(',')
            .where((p) => p.trim().isNotEmpty && gueltigeBonPfade.contains(p.trim()))
            .map((p) => p.trim())
            .toSet();
      }
    }

    if (standardKachelGeladen) {
      _updateReminderLimits();
    } else {
      _berechneEigeneGarantie(initial: true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_waehrungInitialisiert) {
      final settings = Provider.of<SettingsProvider>(context, listen: false);
      _selectedWaehrung ??= settings.currencySymbol;
      _waehrungInitialisiert = true;
    }
  }

  void _updateState() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _eigeneGarantieController.dispose();
    _nameController.dispose();
    _woGekauftController.dispose();
    _herstellerController.dispose();
    _preisController.dispose();
    _bemerkungController.dispose();
    super.dispose();
  }

  void _updateReminderLimits() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final ablauf = _ablaufDatum;

    if (ablauf.isBefore(today)) {
      _erinnerungNie = true;
    } else {
      if (_erinnerungNie && widget.bearbeitenGerat?['erinnerung'] != 'Nie') {
        _erinnerungNie = false;
      }

      DateTime vorbelastung = ablauf.subtract(const Duration(days: 14));
      if (vorbelastung.isBefore(today)) vorbelastung = today;

      _erinnerungsDatum = vorbelastung;
    }
  }

  void _berechneEigeneGarantie({bool initial = false}) {
    double wert = double.tryParse(_eigeneGarantieController.text.trim()) ?? 0;
    if (wert > 10000) wert = 10000;

    if (_eigeneGarantieEinheit == 'Jahre') {
      _garantieMonate = (wert * 12).round();
    } else if (_eigeneGarantieEinheit == 'Wochen') {
      _garantieMonate = (wert / 4.345).round();
    } else {
      _garantieMonate = wert.round();
    }

    if (!initial) {
      setState(() {
        _updateReminderLimits();
      });
    } else {
      _updateReminderLimits();
    }
  }

  void _zeigeFehler(String text) {
    final bool istDunkel = Theme.of(context).brightness == Brightness.dark;
    final Color hintergrund = istDunkel ? Colors.white : Colors.black;
    final Color schrift = istDunkel ? Colors.black : Colors.white;
    showOnlySnackBar(context, 
      SnackBar(
        content: Text(text, style: TextStyle(color: schrift)),
        backgroundColor: hintergrund,
      ),
    );
  }

  Future<void> _fotoAufnehmen(ImageSource source) async {
    final lang = Provider.of<SettingsProvider>(context, listen: false).languageCode;
    if (_bonBilder.length >= 4) {
      _zeigeFehler(getText(lang, 'error_max_photos'));
      return;
    }
    try {
      final XFile? gewaehltesBild = await _picker.pickImage(source: source, imageQuality: 80);
      if (gewaehltesBild == null) return;

      if (!kIsWeb && !await _istGueltigesBild(gewaehltesBild.path)) {
        final String ungueltigerPfad = gewaehltesBild.path;
        if (ungueltigerPfad.toLowerCase().contains('cache')) {
          try { await File(ungueltigerPfad).delete(); } catch (_) {}
        }
        if (mounted) {
          _zeigeFehler(getText(lang, 'error_loading_file'));
        }
        return;
      }

      String? zielPfad;
      try {
        final Directory appDocDir = await getApplicationDocumentsDirectory();
        final String dateiName = '${DateTime.now().millisecondsSinceEpoch}_${path.basename(gewaehltesBild.path)}';
        zielPfad = path.join(appDocDir.path, dateiName);
        await gewaehltesBild.saveTo(zielPfad);
        await _bakeExifOrientation(zielPfad);
      } catch (_) {
        zielPfad = gewaehltesBild.path;
      }
      setState(() {
        _bonBilder.add(XFile(zielPfad!));
        _fotoError = false;
      });
    } catch (e) {
      //
    }
  }

  Future<void> _fotosAusGalerieWaehlen() async {
    final lang = Provider.of<SettingsProvider>(context, listen: false).languageCode;
    final int frei = 4 - _bonBilder.length;

    if (frei <= 0) {
      _zeigeFehler(getText(lang, 'error_max_photos'));
      return;
    }

    if (frei == 1) {
      await _fotoAufnehmen(ImageSource.gallery);
      return;
    }

    try {
      final List<XFile> gewaehlt = await _picker.pickMultiImage(imageQuality: 80, limit: frei);
      if (gewaehlt.isEmpty || !mounted) return;

      List<XFile> verwendet = gewaehlt;
      if (gewaehlt.length > frei) {
        verwendet = gewaehlt.sublist(0, frei);
        _zeigeFehler(getText(lang, 'error_max_photos'));
      }

      int abgelehnt = 0;
      for (final bild in verwendet) {
        if (_bonBilder.length >= 4) break;
        final XFile? gespeichert = await _bildPruefenUndSpeichern(bild);
        if (gespeichert == null) {
          abgelehnt++;
          continue;
        }
        if (!mounted) return;
        setState(() {
          _bonBilder.add(gespeichert);
          _fotoError = false;
        });
      }

      if (abgelehnt > 0 && mounted) {
        _zeigeFehler(getText(lang, 'error_loading_file'));
      }
    } catch (e) {
      //
    }
  }

  Future<XFile?> _bildPruefenUndSpeichern(XFile gewaehltesBild) async {
    if (!kIsWeb && !await _istGueltigesBild(gewaehltesBild.path)) {
      final String ungueltigerPfad = gewaehltesBild.path;
      if (ungueltigerPfad.toLowerCase().contains('cache')) {
        try { await File(ungueltigerPfad).delete(); } catch (_) {}
      }
      return null;
    }

    String? zielPfad;
    try {
      final Directory appDocDir = await getApplicationDocumentsDirectory();
      final String dateiName = '${DateTime.now().millisecondsSinceEpoch}_${path.basename(gewaehltesBild.path)}';
      zielPfad = path.join(appDocDir.path, dateiName);
      await gewaehltesBild.saveTo(zielPfad);
      await _bakeExifOrientation(zielPfad);
    } catch (_) {
      zielPfad = gewaehltesBild.path;
    }
    return XFile(zielPfad);
  }

  /// Wendet die EXIF-Orientierung dauerhaft an und entfernt sie.
  /// Danach stimmen Anzeige, PDF-Export und OCR immer überein.
  Future<void> _bakeExifOrientation(String pfad) async {
    try {
      final bytes = await File(pfad).readAsBytes();
      final orientation = img.decodeJpgExif(bytes)?.imageIfd.orientation;
      if (orientation == null || orientation == 1) return;
      final isPng = pfad.toLowerCase().endsWith('.png');
      final baked = await Isolate.run(() {
        final decoded = img.decodeImage(bytes);
        if (decoded == null) return null;
        final upright = img.bakeOrientation(decoded);
        return isPng
            ? img.encodePng(upright)
            : img.encodeJpg(upright, quality: 95);
      });
      if (baked != null) {
        await File(pfad).writeAsBytes(Uint8List.fromList(baked));
      }
    } catch (_) {
      // Bei Fehlern bleibt das Original erhalten (OCR korrigiert EXIF selbst).
    }
  }

  Future<bool> _istGueltigesBild(String pfad) async {
    RandomAccessFile? raf;
    try {
      final datei = File(pfad);
      if (!await datei.exists()) return false;
      raf = await datei.open();
      final kopf = await raf.read(16);
      if (kopf.length < 12) return false;

      if (kopf[0] == 0xFF && kopf[1] == 0xD8 && kopf[2] == 0xFF) return true;
      if (kopf[0] == 0x89 && kopf[1] == 0x50 && kopf[2] == 0x4E && kopf[3] == 0x47) return true;
      if (kopf[0] == 0x47 && kopf[1] == 0x49 && kopf[2] == 0x46 && kopf[3] == 0x38) return true;
      if (kopf[0] == 0x42 && kopf[1] == 0x4D) return true;
      if (kopf[0] == 0x52 && kopf[1] == 0x49 && kopf[2] == 0x46 && kopf[3] == 0x46 &&
          kopf[8] == 0x57 && kopf[9] == 0x45 && kopf[10] == 0x42 && kopf[11] == 0x50) {
        return true;
      }
      if (kopf[4] == 0x66 && kopf[5] == 0x74 && kopf[6] == 0x79 && kopf[7] == 0x70) {
        final marke = String.fromCharCodes(kopf.sublist(8, 12));
        const bildMarken = ['heic', 'heix', 'hevc', 'hevx', 'heim', 'heis', 'mif1', 'msf1', 'avif', 'avis'];
        return bildMarken.contains(marke);
      }
      return false;
    } catch (_) {
      return false;
    } finally {
      try { await raf?.close(); } catch (_) {}
    }
  }

  Future<void> _analysiereFoto(String bildPfad) async {
    // Backward-compat: fragt den Nutzer, falls kein Modus übergeben wurde.
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final lang = settings.languageCode;
    final modus = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getText(lang, 'ocr_analyze')),
        content: Text(getText(lang, 'ocr_offline_hint')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'region'),
            child: Text(getText(lang, 'ocr_select_region')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, 'whole'),
            child: Text(getText(lang, 'ocr_whole_receipt')),
          ),
        ],
      ),
    );
    if (modus == null) return;
    await _analysiereFotoModus(bildPfad, modus, dokument: false);
    return;
  }

  Route<void>? _ladeRoute;

  /// Entfernt Zeilen mit sehr niedriger OCR-Konfidenz (< 25) – dort steht
  /// fast nur Zeichensalat, der den Parser verwirrt.
  String _filterLowConfidence(String text) {
    final conf = OcrService.lastLineConfidence;
    if (conf.isEmpty) return text;
    final kept = <String>[];
    var removed = 0;
    for (final line in text.split('\n')) {
      final c = conf[line.trim()];
      if (c != null && c < 25) {
        removed++;
        continue;
      }
      kept.add(line);
    }
    if (removed > 0) {
      _ocrLog('$removed Zeilen mit niedriger Konfidenz entfernt');
    }
    return kept.join('\n');
  }

  void _ocrLog(String message) {
    if (kDebugMode) debugPrint('[OCR] $message');
  }

  /// Abdunkelndes Lade-Overlay während der OCR-Analyse.
  /// Hell: weißlich abgedunkelt, Dunkel: schwarz abgedunkelt.
  /// Wird als exakte Route gehalten, damit sie zuverlässig nur sich selbst
  /// schließt (kein versehentliches Poppen des Review-Dialogs).
  void _zeigeLadeOverlay(String lang) {
    if (_ladeRoute != null || !mounted) return;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final route = PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: false,
      barrierColor: isDark
          ? Colors.black.withValues(alpha: 0.65)
          : Colors.white.withValues(alpha: 0.65),
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (ctx, _, _) {
        final contentDark = Theme.of(ctx).brightness == Brightness.dark;
        return PopScope(
          canPop: false,
          child: Material(
            type: MaterialType.transparency,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: settings.appButtonColor),
                  const SizedBox(height: 16),
                  Text(
                    getText(lang, 'ocr_analyzing'),
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: contentDark ? Colors.white : Colors.black87,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    _ladeRoute = route;
    Navigator.of(context, rootNavigator: true).push(route);
  }

  void _schliesseLadeOverlay() {
    final route = _ladeRoute;
    if (route == null) return;
    _ladeRoute = null;
    if (!mounted) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    if (route.isActive) {
      // Entfernt genau diese Route – unabhängig davon, was oben liegt.
      navigator.removeRoute(route);
    }
  }

  /// Startzeit des laufenden Scans – verhindert, dass ein hängender Lauf
  /// alle weiteren Scans blockiert.
  DateTime? _analyseStart;

  Future<void> _analysiereFotoModus(String bildPfad, String modus,
      {bool dokument = false}) async {
    if (_analyseStart != null) {
      if (DateTime.now().difference(_analyseStart!) <
          const Duration(minutes: 2)) {
        _ocrLog('Ignoriert: Analyse läuft bereits');
        return;
      }
      _ocrLog('Vorangegangener Lauf hängt – wird zurückgesetzt');
      _analyseStart = null;
    }
    _analyseStart = DateTime.now();

    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final lang = settings.languageCode;

    // Sicherheitsnetz: Wenn das Lade-Overlay geschlossen ist, aber der
    // Review-Dialog nie erscheint, bekommt der Nutzer eine Meldung.
    var checkDialog = false;
    var dialogOpened = false;
    var hadError = false;

    try {
      if (kIsWeb) {
        _ocrLog('Abbruch: OCR ist im Web nicht verfügbar');
        _zeigeFehler(getText(lang, 'ocr_web_unavailable'));
        return;
      }
      if (!settings.useOcr) {
        _ocrLog('Abbruch: OCR in den Einstellungen deaktiviert');
        _zeigeFehler(getText(lang, 'ocr_disabled'));
        return;
      }
      // Das OCR-Plugin ist nur auf arm64 verfügbar.
      if (!OcrModelManager.supportsOcr) {
        _ocrLog('Abbruch: nicht unterstützte Plattform/ABI');
        _zeigeFehler(getText(lang, 'ocr_unsupported_device'));
        return;
      }
      // Engine vorab initialisieren – Fehler erscheinen sofort und sichtbar.
      try {
        OcrService.ocrModel = settings.ocrModel;
        await OcrService.instance.warmUp();
      } catch (e) {
        if (e is OcrModelMissingException && mounted) {
          // Modelle fehlen (z. B. nach Neuinstallation oder Löschen):
          // kein Absturz, sondern Nachladen anbieten.
          _ocrLog('OCR-Modell fehlt: ${e.fileName}');
          final installed = await showOcrModelsMissingPrompt(context, settings);
          if (!installed) return;
          try {
            await OcrService.instance.dispose();
            OcrService.ocrModel = settings.ocrModel;
            await OcrService.instance.warmUp();
          } catch (e2) {
            hadError = true;
            _ocrLog('Engine-Init nach Installation fehlgeschlagen: $e2');
            if (mounted) {
              _zeigeFehler('${getText(lang, 'ocr_failed')}: $e2');
            }
            return;
          }
        } else {
          hadError = true;
          _ocrLog('Engine-Init fehlgeschlagen: $e');
          if (mounted) _zeigeFehler('${getText(lang, 'ocr_failed')}: $e');
          return;
        }
      }
      _ocrLog('Start: modus=$modus, bild=$bildPfad');

      // Wörterbücher parallel zur OCR laden – vermeidet die Pause nach der
      // Erkennung (erster Scan: Laden dauert einen Moment).
      final dictionariesFuture = settings.spellcheckEnabled
          ? OcrSpellchecker.loadDictionaries(settings.spellcheckLanguages)
          : null;

      String text = '';
      if (modus == 'region') {
        final region = await _waehleBereich(bildPfad);
        if (region == null) {
          _ocrLog('Region-Auswahl abgebrochen');
          return;
        }
        _ocrLog('Region gewählt: ${region.width.toStringAsFixed(2)} x '
            '${region.height.toStringAsFixed(2)}');
        _zeigeLadeOverlay(lang);
        text = await OcrService.instance
            .recognizeRegion(bildPfad, region, cleanReceipt: !dokument);
      } else {
        _zeigeLadeOverlay(lang);
        text = await OcrService.instance
            .recognizeText(bildPfad, cleanReceipt: !dokument);
      }
      _ocrLog('OCR-Text: ${text.trim().length} Zeichen');
      text = _filterLowConfidence(text);

      final hasText = text.trim().isNotEmpty;
      if (!hasText) {
        // Kein Text: trotzdem den Review-Dialog öffnen, damit der Nutzer
        // erneut analysieren oder abbrechen kann (statt stiller Rückkehr).
        _ocrLog('Warnung: kein Text erkannt – Dialog mit Wiederholen-Option');
      }

      // Offline-Rechtschreibprüfung: nur eindeutige OCR-Fehler korrigieren.
      // Der Rohtext bleibt für Review-Dialog und Debug-Export erhalten.
      final rawText = text;
      String correctedText = text;
      List<SpellcheckSegment>? spellcheckSegments;
      if (settings.spellcheckEnabled) {
        try {
          final dictionaries = await dictionariesFuture!;
          final checker = OcrSpellchecker(
            dictionaries: dictionaries,
            protectedWords: await OcrService.protectedBrandWords(),
            primaryLanguage: lang,
          );
          // Steuer- und Zahlungszeilen werden nie korrigiert; der Rest des
          // Textes schon, damit auch untere Belegabschnitte korrigiert werden.
          final conf = OcrService.lastLineConfidence;
          final rawLines = text.split('\n');
          final correctedLines = <String>[];
          final segments = <SpellcheckSegment>[];
          for (var i = 0; i < rawLines.length; i++) {
            final line = rawLines[i];
            final hasTax = RegExp(
                    r'mwst|mehrwertsteuer|\btva\b|\biva\b|\bvat\b|\btax\b|steuer',
                    caseSensitive: false)
                .hasMatch(line);
            if (hasTax) {
              correctedLines.add(line);
              segments.add(SpellcheckSegment(line));
            } else {
              final lineSegments = checker.correctTextSegments(line,
                  confidenceOf: (_) => conf[line.trim()]);
              segments.addAll(lineSegments);
              correctedLines.add(lineSegments.map((s) => s.text).join());
            }
            if (i < rawLines.length - 1) {
              segments.add(const SpellcheckSegment('\n'));
            }
          }
          correctedText = correctedLines.join('\n');
          spellcheckSegments = segments;
          // Alle Korrekturen in den Debug-Export schreiben (Original → neu).
          await OcrService.logSpellcheckCorrections(segments);
          _ocrLog(
              'Spellcheck: ${rawText == correctedText ? "keine Änderung" : "Text korrigiert"} '
              '(${settings.spellcheckLanguages.join(", ")}) – '
              '${segments.where((s) => s.corrected).length} Wörter korrigiert');
        } catch (e) {
          _ocrLog('Spellcheck-Fehler, Rohtext wird verwendet: $e');
          correctedText = text;
        }
      }

      final candidates = await OcrService.extractCandidates(correctedText);

      // Layout-Auswertung zusätzlich: Name und Preis über die Position
      // paaren (hilft besonders bei mehrspaltigen Rechnungen).
      final layoutCandidates =
          LayoutProductExtractor.extract(OcrService.lastLines);
      final mergedCandidates = <Map<String, String>>[];
      final seenNames = <String>{};
      for (final c in [...layoutCandidates, ...candidates]) {
        final n = (c['name'] ?? '').trim();
        if (n.isEmpty) continue;
        if (!seenNames.add(n.toLowerCase())) continue;
        mergedCandidates.add(c);
      }
      if (mergedCandidates.isEmpty) {
        mergedCandidates.add({'name': '', 'preis': '', 'hersteller': ''});
      }

      final parsed = await OcrService.parseFields(correctedText,
          languageCode: lang, documentMode: dokument);
      // Layout-Treffer als Name nutzen, wenn der Text-Parser keinen hat.
      if ((parsed['name'] ?? '').isEmpty &&
          (mergedCandidates.first['name'] ?? '').isNotEmpty) {
        parsed['name'] = mergedCandidates.first['name']!;
      }
      _ocrLog('Kandidaten=${candidates.length} '
          '(Layout: ${layoutCandidates.length}), erkannte Felder='
          '${parsed.entries.where((e) => e.value.isNotEmpty).map((e) => e.key).toList()}');

      if (!mounted) {
        _ocrLog('Abbruch: Widget nicht mehr mounted');
        // Meldung übernimmt das finally-Sicherheitsnetz.
        checkDialog = true;
        return;
      }
      checkDialog = true;
      // Overlay erst schließen, wenn alles fertig ist – Dialog direkt danach,
      // damit kein leerer Moment entsteht.
      _schliesseLadeOverlay();
      dialogOpened = true;
      final choice =
          await _zeigeOcrErgebnisDialog(
              lang, parsed, mergedCandidates, rawText, spellcheckSegments);
      _ocrLog('Dialog-Ergebnis: '
          '${choice == null ? "abgelehnt" : choice == "retry" ? "erneut analysieren" : "übernommen"}');
      if (choice == null) return; // abgelehnt
      if (choice == 'retry') {
        // Guard freigeben, sonst würde der erneute Aufruf ignoriert.
        _analyseStart = null;
        await _analysiereFotoModus(bildPfad, modus, dokument: dokument);
        return;
      }
      final g = choice as Map<String, String>;
      setState(() {
        if ((g['name'] ?? '').isNotEmpty) {
          _nameController.text = g['name']!;
        }
        final kat = g['kategorie'];
        if (kat != null && kat.isNotEmpty && _kategorieKeys.contains(kat)) {
          _kategorie = kat;
        }
        if ((g['woGekauft'] ?? '').isNotEmpty) {
          _woGekauftController.text = g['woGekauft']!;
        }
        if ((g['hersteller'] ?? '').isNotEmpty) {
          _herstellerController.text = g['hersteller']!;
        }
        if ((g['preis'] ?? '').isNotEmpty) {
          _preisController.text = g['preis']!;
        }
        if ((g['kaufDatum'] ?? '').isNotEmpty) {
          try {
            final teile = g['kaufDatum']!.split('.');
            if (teile.length == 3) {
              _kaufDatum = DateTime(int.parse(teile[2]), int.parse(teile[1]), int.parse(teile[0]));
              _updateReminderLimits();
            }
          } catch (_) {}
        }
        final garantieMonate = g['garantieMonate'] ?? '';
        if (garantieMonate.isNotEmpty) {
          final monate = int.tryParse(garantieMonate);
          if (monate != null && monate > 0) {
            _istEigeneGarantieSelected = true;
            _eigeneGarantieEinheit = 'Monate';
            _eigeneGarantieController.text = monate.toString();
          }
        }
      });
    } on PlatformException catch (e) {
      hadError = true;
      _ocrLog('PlatformException: ${e.code} ${e.message}');
      if (mounted) {
        _zeigeFehler(
            '${getText(lang, 'ocr_failed')}: ${e.message ?? e.code}');
      }
    } catch (e) {
      hadError = true;
      _ocrLog('Fehler: $e');
      if (mounted) _zeigeFehler('${getText(lang, 'ocr_failed')}: $e');
    } finally {
      _analyseStart = null;
      // Sicherheitsnetz: Overlay immer schließen (idempotent).
      _schliesseLadeOverlay();
      if (checkDialog && !dialogOpened && !hadError) {
        // Overlay ist geschlossen, aber der Review-Dialog wurde nie geöffnet.
        _ocrLog('Sicherheitsnetz: Dialog nicht geöffnet -> Fehlermeldung');
        showGlobalSnackBar(getText(lang, 'ocr_failed'));
      }
    }
  }

  Future<Rect?> _waehleBereich(String bildPfad) async {
    return showDialog<Rect>(
      context: context,
      builder: (ctx) => _RegionSelectorDialog(bildPfad: bildPfad),
    );
  }

  /// Teilt den Debug-Export der letzten OCR-Analyse (nur Debug-Builds).
  Future<void> _shareOcrDebug() async {
    final dir = OcrService.lastDebugDir;
    if (dir == null) return;
    try {
      final files = Directory(dir)
          .listSync()
          .whereType<File>()
          .map((f) => XFile(f.path))
          .toList();
      if (files.isEmpty) return;
      await SharePlus.instance.share(
        ShareParams(files: files, subject: 'OCR Debug'),
      );
    } catch (_) {}
  }

  /// Zeigt die erkannten Daten zur Prüfung an.
  /// Rückgabe: `null` = nicht übernehmen, `'retry'` = erneut analysieren,
  /// `Map<String,String>` = ausgewählte Felder übernehmen.
  Future<Object?> _zeigeOcrErgebnisDialog(
    String lang,
    Map<String, String> parsed,
    List<Map<String, String>> candidates,
    String rawText,
    List<SpellcheckSegment>? segments,
  ) async {
    final named =
        candidates.where((c) => (c['name'] ?? '').isNotEmpty).toList();
    final baseFields = <String, String>{
      'name': parsed['name'] ?? '',
      'hersteller': parsed['hersteller'] ?? '',
      'preis': parsed['preis'] ?? '',
      'woGekauft': parsed['woGekauft'] ?? '',
      'kaufDatum': parsed['kaufDatum'] ?? '',
      'kategorie': parsed['kategorie'] ?? '',
      'garantieMonate': parsed['garantieMonate'] ?? '',
    };
    final selected = baseFields.entries
        .where((e) => e.value.isNotEmpty)
        .map((e) => e.key)
        .toSet();
    var candidateIndex = -1;

    String labelFor(String key) {
      switch (key) {
        case 'name':
          return getText(lang, 'product_name');
        case 'hersteller':
          return getText(lang, 'manufacturer');
        case 'preis':
          return getText(lang, 'price');
        case 'woGekauft':
          return getText(lang, 'bought_at');
        case 'kaufDatum':
          return getText(lang, 'buy_date');
        case 'kategorie':
          return getText(lang, 'category');
        case 'garantieMonate':
          return getText(lang, 'warranty_duration');
      }
      return key;
    }

    return showDialog<Object?>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final fields = Map<String, String>.from(baseFields);
            if (candidateIndex >= 0 && candidateIndex < named.length) {
              final c = named[candidateIndex];
              if ((c['name'] ?? '').isNotEmpty) fields['name'] = c['name']!;
              if ((c['preis'] ?? '').isNotEmpty) fields['preis'] = c['preis']!;
              if ((c['hersteller'] ?? '').isNotEmpty) {
                fields['hersteller'] = c['hersteller']!;
              }
            }
            final entries =
                fields.entries.where((e) => e.value.isNotEmpty).toList();
            return AlertDialog(
              title: Text(getText(lang, 'ocr_result_title')),
              content: SizedBox(
                width: double.maxFinite,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (named.length > 1) ...[
                        Text(getText(lang, 'ocr_candidate'),
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                        DropdownButton<int>(
                          isExpanded: true,
                          value: candidateIndex >= 0 ? candidateIndex : null,
                          hint: Text(getText(lang, 'ocr_candidate_hint')),
                          items: [
                            for (var i = 0; i < named.length; i++)
                              DropdownMenuItem(
                                value: i,
                                child: Text(
                                  '${named[i]['name']}${(named[i]['preis'] ?? '').isEmpty ? '' : ' – ${named[i]['preis']}'}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (v) =>
                              setDialogState(() => candidateIndex = v ?? -1),
                        ),
                        const SizedBox(height: 12),
                      ],
                      Text(getText(lang, 'ocr_select_fields'),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      if (rawText.trim().length < 20)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            getText(lang, 'ocr_low_quality_hint'),
                            style: const TextStyle(
                                fontSize: 12, color: Colors.orange),
                          ),
                        ),
                      const SizedBox(height: 4),
                      if (entries.isEmpty)
                        Text(getText(lang, 'ocr_no_text'))
                      else
                        for (final e in entries)
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: selected.contains(e.key),
                            title: Text(labelFor(e.key)),
                            subtitle: Text(e.value,
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            onChanged: (v) => setDialogState(() {
                              if (v == true) {
                                selected.add(e.key);
                              } else {
                                selected.remove(e.key);
                              }
                            }),
                          ),
                      // Rohtext zur Kontrolle anzeigen (hilfreich bei
                      // schlechter Erkennung).
                      if (rawText.trim().isNotEmpty)
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: Text(getText(lang, 'ocr_raw_text'),
                              style: const TextStyle(fontSize: 13)),
                          childrenPadding: EdgeInsets.zero,
                          children: [
                            Container(
                              width: double.infinity,
                              constraints: const BoxConstraints(maxHeight: 160),
                              child: SingleChildScrollView(
                                child: segments != null
                                    // Korrigierte Wörter gelb markiert.
                                    ? Text.rich(
                                        TextSpan(
                                          style: const TextStyle(
                                              fontSize: 12,
                                              fontFamily: 'monospace'),
                                          children: [
                                            for (final s in segments)
                                              TextSpan(
                                                text: s.text,
                                                style: s.corrected
                                                    ? TextStyle(
                                                        backgroundColor: Colors
                                                            .yellow
                                                            .withValues(
                                                                alpha: 0.7),
                                                        color: Colors.black,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                      )
                                                    : null,
                                              ),
                                          ],
                                        ),
                                      )
                                    : Text(
                                        rawText,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontFamily: 'monospace'),
                                      ),
                              ),
                            ),
                          ],
                        ),
                      // Unkorrigierter OCR-Rohtext (nur wenn korrigiert wurde).
                      if (segments != null &&
                          segments.any((s) => s.corrected) &&
                          rawText.trim().isNotEmpty)
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: Text(getText(lang, 'ocr_raw_text_original'),
                              style: const TextStyle(fontSize: 13)),
                          childrenPadding: EdgeInsets.zero,
                          children: [
                            Container(
                              width: double.infinity,
                              constraints: const BoxConstraints(maxHeight: 160),
                              child: SingleChildScrollView(
                                child: Text(
                                  rawText,
                                  style: const TextStyle(
                                      fontSize: 12, fontFamily: 'monospace'),
                                ),
                              ),
                            ),
                          ],
                        ),
                      // Nur Debug: Zwischenbilder/Rohtext/Score als Diagnose teilen.
                      if (kDebugMode && OcrService.lastDebugDir != null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: _shareOcrDebug,
                            icon: const Icon(Icons.share, size: 16),
                            label: Text(getText(lang, 'ocr_share_debug')),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, 'retry'),
                  child: Text(getText(lang, 'ocr_retry')),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, null),
                  child: Text(getText(lang, 'cancel')),
                ),
                ElevatedButton(
                  onPressed: entries.isEmpty
                      ? null
                      : () {
                          final apply = <String, String>{};
                          for (final e in fields.entries) {
                            if (selected.contains(e.key) &&
                                e.value.isNotEmpty) {
                              apply[e.key] = e.value;
                            }
                          }
                          Navigator.pop(ctx, apply);
                        },
                  child: Text(getText(lang, 'ocr_apply')),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _toggleKachelAuswahl(String pfad) {
    final lang = Provider.of<SettingsProvider>(context, listen: false).languageCode;
    if (_kachelAuswahl.contains(pfad)) {
      setState(() => _kachelAuswahl.remove(pfad));
    } else {
      if (_kachelAuswahl.length >= 2) {
        _zeigeFehler(getText(lang, 'tile_preview_max'));
        return;
      }
      setState(() => _kachelAuswahl.add(pfad));
    }
  }

  void _zeigeBildVollbild(String bildPfad) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => BildVollbildScreen(
          bildPfad: bildPfad,
          onImageEdited: () {
            // Cache evictieren für alle Thumbnails dieses Bildes
            _incrementImageVersion(bildPfad);
          },
        ),
      ),
    );
  }

  void _zeigeFotoOptionen(String lang) {
    showModalBottomSheet(
      context: context,
      builder: (BuildContext bc) {
        return SafeArea(
          child: Wrap(
            children: <Widget>[
              ListTile(
                leading: const Icon(Icons.photo_camera),
                title: Text(getText(lang, 'camera')),
                onTap: () { Navigator.of(context).pop(); _fotoAufnehmen(ImageSource.camera); },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library),
                title: Text(getText(lang, 'gallery')),
                onTap: () { Navigator.of(context).pop(); _fotosAusGalerieWaehlen(); },
              ),
            ],
          ),
        );
      },
    );
  }

  /// Wählt ein Foto (Kamera/Galerie) und analysiert es direkt im gewünschten
  /// Modus – [asDocument] true = Dokument, false = Beleg.
  Future<void> _waehleFotoUndAnalysiere(bool asDocument) async {
    final lang =
        Provider.of<SettingsProvider>(context, listen: false).languageCode;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (bc) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: Text(getText(lang, 'camera')),
              onTap: () => Navigator.of(bc).pop(ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: Text(getText(lang, 'gallery')),
              onTap: () => Navigator.of(bc).pop(ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    try {
      final XFile? picked =
          await _picker.pickImage(source: source, imageQuality: 80);
      if (picked == null || !mounted) return;
      await _analysiereFotoModus(picked.path, 'whole', dokument: asDocument);
    } catch (_) {
      // Fehler werden im Analyse-Dialog gemeldet.
    }
  }

  /// Ein Analyse-Bereich (Hineinziehen oder Antippen) für Beleg/Dokument.
  Widget _buildAnalysisDropArea({
    required bool asDocument,
    required IconData icon,
    required String label,
    required String hint,
    required SettingsProvider settings,
  }) {
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => true,
      onAcceptWithDetails: (details) {
        _analysiereFotoModus(details.data, 'whole', dokument: asDocument);
      },
      builder: (context, candidateData, rejectedData) {
        final aktiv = candidateData.isNotEmpty;
        final accent = settings.appButtonColor;
        final border = aktiv
            ? accent
            : Theme.of(context).dividerColor.withValues(alpha: 0.5);
        return InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => _waehleFotoUndAnalysiere(asDocument),
          child: Container(
            width: double.infinity,
            height: 64,
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: aktiv
                  ? accent.withValues(alpha: 0.18)
                  : Colors.grey.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: border),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 18, color: aktiv ? accent : Colors.grey),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: aktiv ? accent : Colors.grey,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  hint,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 10, color: Colors.grey),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Analyse-Bereiche im Dokument-Modus: links Dokument, rechts Beleg.
  /// Ist nur eine Analyse-Art aktiviert, wird sie in voller Breite gezeigt.
  Widget _buildAnalysisAreas(SettingsProvider settings) {
    final lang = settings.languageCode;
    final showReceipt = settings.receiptAnalysisEnabled;
    final showDocument = settings.documentAnalysisEnabled;
    if (!showReceipt && !showDocument) {
      // Beide Analyse-Arten aus: kein Analyse-Bereich im Add-Screen.
      return const SizedBox.shrink();
    }
    final hint = getText(lang, 'analysis_drop_hint');
    final documentArea = _buildAnalysisDropArea(
      asDocument: true,
      icon: Icons.description,
      label: getText(lang, 'analysis_document_drop'),
      hint: hint,
      settings: settings,
    );
    final receiptArea = _buildAnalysisDropArea(
      asDocument: false,
      icon: Icons.receipt_long,
      label: getText(lang, 'analysis_receipt_drop'),
      hint: hint,
      settings: settings,
    );
    if (showReceipt && showDocument) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: documentArea),
          const SizedBox(width: 8),
          Expanded(child: receiptArea),
        ],
      );
    }
    return showDocument ? documentArea : receiptArea;
  }

  /// Bisheriger einzelner Analyse-Bereich (OCR an, Dokument-Modus aus).
  Widget _buildLegacyAnalysisArea(SettingsProvider settings) {
    final lang = settings.languageCode;
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => true,
      onAcceptWithDetails: (details) {
        _analysiereFoto(details.data);
      },
      builder: (context, candidateData, rejectedData) {
        final aktiv = candidateData.isNotEmpty;
        return Container(
          width: double.infinity,
          height: 44,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: aktiv
                ? settings.appButtonColor.withValues(alpha: 0.18)
                : Colors.grey.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: aktiv
                  ? settings.appButtonColor
                  : Theme.of(context).dividerColor.withValues(alpha: 0.5),
            ),
          ),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.document_scanner,
                    size: 18,
                    color: aktiv ? settings.appButtonColor : Colors.grey),
                const SizedBox(width: 6),
                Text(
                  getText(lang, 'drag_to_analyze'),
                  style: TextStyle(
                    fontSize: 12,
                    color:
                        aktiv ? settings.appButtonColor : Colors.grey,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  DateTime get _ablaufDatum {
    if (_istEigeneGarantieSelected) {
      int wert = int.tryParse(_eigeneGarantieController.text.trim()) ?? 1;
      if (wert > 10000) wert = 10000;

      DateTime berechnet;
      try {
        if (_eigeneGarantieEinheit == 'Wochen') {
          berechnet = _kaufDatum.add(Duration(days: wert * 7));
        } else if (_eigeneGarantieEinheit == 'Monate') {
          int addedYears = wert ~/ 12;
          if (_kaufDatum.year + addedYears > 2099) return DateTime(2099, 12, 31);
          berechnet = DateTime(_kaufDatum.year, _kaufDatum.month + wert, _kaufDatum.day);
        } else {
          if (_kaufDatum.year + wert > 2099) return DateTime(2099, 12, 31);
          berechnet = DateTime(_kaufDatum.year + wert, _kaufDatum.month, _kaufDatum.day);
        }
      } catch (e) {
        return DateTime(2099, 12, 31);
      }

      if (berechnet.year > 2099) return DateTime(2099, 12, 31);
      return berechnet;
    }

    DateTime berechnet = DateTime(_kaufDatum.year, _kaufDatum.month + _garantieMonate, _kaufDatum.day);
    if (berechnet.year > 2099) return DateTime(2099, 12, 31);
    return berechnet;
  }

  Future<void> _erinnerungsDatumAuswaehlen() async {
    final lang = Provider.of<SettingsProvider>(context, listen: false).languageCode;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    DateTime first = today;
    DateTime last = _ablaufDatum;
    if (last.isBefore(first)) last = first;

    final DateTime initial = _erinnerungsDatum ?? _ablaufDatum.subtract(const Duration(days: 14));
    DateTime safeInitial = initial.isBefore(first) ? first : initial;
    if (safeInitial.isAfter(last)) safeInitial = last;

    final DateTime? gewaehlt = await showDatePicker(
      context: context,
      initialDate: safeInitial,
      firstDate: first,
      lastDate: last,
      builder: (context, child) {
        return Localizations.override(
          context: context,
          locale: Locale(lang),
          delegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          child: child!,
        );
      },
    );

    if (!mounted) return;

    if (gewaehlt != null) {
      setState(() {
        _erinnerungsDatum = gewaehlt;

        if (gewaehlt.year == now.year &&
            gewaehlt.month == now.month &&
            gewaehlt.day == now.day) {

          final int jetzigeMinuten = now.hour * 60 + now.minute;
          final int aktuelleUhrzeitMinuten = (_erinnerungsUhrzeit?.hour ?? 9) * 60 + (_erinnerungsUhrzeit?.minute ?? 0);

          if (aktuelleUhrzeitMinuten <= jetzigeMinuten) {
            final futureTime = now.add(const Duration(hours: 1));
            _erinnerungsUhrzeit = TimeOfDay(hour: futureTime.hour, minute: futureTime.minute);
          }
        }
      });
    }
  }

  Future<void> _erinnerungsZeitAuswaehlen() async {
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final lang = settings.languageCode;
    final bool useAmPm = settings.useAmPm;

    TimeOfDay initialTime = _erinnerungsUhrzeit ?? const TimeOfDay(hour: 9, minute: 0);

    if (_erinnerungsDatum != null) {
      final now = DateTime.now();
      if (_erinnerungsDatum!.year == now.year &&
          _erinnerungsDatum!.month == now.month &&
          _erinnerungsDatum!.day == now.day) {
        final int eingestellteMinuten = initialTime.hour * 60 + initialTime.minute;
        final int jetzigeMinuten = now.hour * 60 + now.minute;
        if (eingestellteMinuten <= jetzigeMinuten) {
          final future = now.add(const Duration(hours: 1));
          initialTime = TimeOfDay(hour: future.hour, minute: future.minute);
        }
      }
    }

    final TimeOfDay? gewaehlt = await showTimePicker(
      context: context,
      initialTime: initialTime,
      builder: (context, child) {
        return Localizations.override(
          context: context,
          locale: Locale(lang),
          delegates: [
            _SettingsTimeLocalizationsDelegate(lang),
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: !useAmPm),
            child: child!,
          ),
        );
      },
    );

    if (!mounted) return;

    if (gewaehlt != null) {
      if (_erinnerungsDatum != null) {
        final now = DateTime.now();
        if (_erinnerungsDatum!.year == now.year &&
            _erinnerungsDatum!.month == now.month &&
            _erinnerungsDatum!.day == now.day) {

          final int gewaehlteMinuten = gewaehlt.hour * 60 + gewaehlt.minute;
          final int jetzigeMinuten = now.hour * 60 + now.minute;

          if (gewaehlteMinuten <= jetzigeMinuten) {
            _zeigeFehler(getText(lang, 'past_time_error'));
            return;
          }
        }
      }
      setState(() => _erinnerungsUhrzeit = gewaehlt);
    }
  }

  Future<void> _kaufDatumAuswaehlen() async {
    final lang = Provider.of<SettingsProvider>(context, listen: false).languageCode;
    final DateTime? gewaehlt = await showDatePicker(
      context: context,
      initialDate: _kaufDatum,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      builder: (context, child) {
        return Localizations.override(
          context: context,
          locale: Locale(lang),
          delegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          child: child!,
        );
      },
    );
    if (!mounted) return;
    if (gewaehlt != null) {
      setState(() {
        _kaufDatum = gewaehlt;
        _updateReminderLimits();
      });
    }
  }

  String _formatDateStr(int d, int m, int y) {
    return '${d.toString().padLeft(2, '0')}.${m.toString().padLeft(2, '0')}.$y';
  }

  String _formatUhrzeitAnzeige(TimeOfDay time, bool useAmPm, String lang) {
    return localizeTimeOfDay(time.hour, time.minute, lang, useAmPm);
  }

  /// Dedupliziert Vorschläge ohne Beachtung der Groß-/Kleinschreibung
  /// (behält die erste Schreibweise bei).
  List<String> _dedupeSuggestions(Iterable<String> values) {
    final seen = <String>{};
    final out = <String>[];
    for (final v in values) {
      final trimmed = v.trim();
      if (trimmed.isEmpty) continue;
      final key = trimmed.toLowerCase();
      if (seen.add(key)) out.add(trimmed);
    }
    return out;
  }

  List<String> _getLadenVorschlaegeList() {
    if (widget.existingDevices == null) return [];
    List<String> stores = _dedupeSuggestions(widget.existingDevices!
        .map((e) => (e['woGekauft'] ?? ''))
        .where((s) => s.toUpperCase() != 'UNBEKANNT'));
    if (stores.length > 1) {
      stores.insert(0, '');
    }
    return stores;
  }

  List<String> _getHerstellerVorschlaegeList() {
    if (widget.existingDevices == null) return [];
    List<String> list = _dedupeSuggestions(widget.existingDevices!
        .map((e) => (e['hersteller'] ?? ''))
        .where((s) => s.toUpperCase() != 'UNBEKANNT'));
    if (list.length > 1) {
      list.insert(0, '');
    }
    return list;
  }

  Future<void> _speichern() async {
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final lang = settings.languageCode;

    setState(() {
      _nameError = false;
      _woGekauftError = false;
      _herstellerError = false;
      _preisError = false;
      _fotoError = false;
      _dauerError = false;
    });

    bool hasError = false;
    String errorMsg = '';

    final String name = _nameController.text.trim();
    String rawPreis = _preisController.text.trim().replaceAll(',', '.');
    final String woGekauft = _woGekauftController.text.trim();
    final String hersteller = _herstellerController.text.trim();

    if (!widget.isFromTutorial) {
      if (name.isEmpty) {
        _nameError = true;
        hasError = true;
        errorMsg += '${getText(lang, "error_name_missing")}\n';
      } else if (widget.existingDevices != null) {
        bool exists = widget.existingDevices!.any((d) =>
            d['name']?.toLowerCase() == name.toLowerCase() &&
            d['name'] != widget.bearbeitenGerat?['name']);
        if (exists) {
          _nameError = true;
          hasError = true;
          errorMsg += '${getText(lang, "error_name_used")}\n';
        }
      }

      double? preisVal = double.tryParse(rawPreis);
      if (rawPreis.isEmpty || preisVal == null || preisVal < 1.0) {
        _preisError = true;
        hasError = true;
        errorMsg += '${getText(lang, "error_price_invalid")}\n';
      }

      // Store (Laden) ist optional; Hersteller ist Pflicht.
      if (hersteller.isEmpty) {
        _herstellerError = true;
        hasError = true;
        errorMsg += '${getText(lang, "error_manufacturer_missing")}\n';
      }

      if (_istEigeneGarantieSelected) {
        int wert = int.tryParse(_eigeneGarantieController.text.trim()) ?? 0;
        if (wert <= 0 || (_eigeneGarantieEinheit == 'Wochen' && wert < 1)) {
          _dauerError = true;
          hasError = true;
          errorMsg += '${getText(lang, "error_duration_invalid")}\n';
        }
      }

      if (!kIsWeb && _bonBilder.isEmpty) {
        _fotoError = true;
        hasError = true;
        errorMsg += '${getText(lang, "error_photo_missing")}\n';
      }

      if (hasError) {
        _zeigeFehler(errorMsg.trim());
        return;
      }
    }

    DateTime ablaufDatum;
    String garantieDauerText;

    if (_istEigeneGarantieSelected) {
      int wert = int.tryParse(_eigeneGarantieController.text.trim()) ?? 1;
      if (wert > 10000) wert = 10000;

      garantieDauerText = '$wert $_eigeneGarantieEinheit';

      try {
        if (_eigeneGarantieEinheit == 'Wochen') {
          ablaufDatum = _kaufDatum.add(Duration(days: wert * 7));
        } else if (_eigeneGarantieEinheit == 'Monate') {
          int addedYears = wert ~/ 12;
          if (_kaufDatum.year + addedYears > 2099) {
            ablaufDatum = DateTime(2099, 12, 31);
          } else {
            ablaufDatum = DateTime(_kaufDatum.year, _kaufDatum.month + wert, _kaufDatum.day);
          }
        } else {
          if (_kaufDatum.year + wert > 2099) {
            ablaufDatum = DateTime(2099, 12, 31);
          } else {
            ablaufDatum = DateTime(_kaufDatum.year + wert, _kaufDatum.month, _kaufDatum.day);
          }
        }
      } catch (e) {
        ablaufDatum = DateTime(2099, 12, 31);
      }
    } else {
      garantieDauerText = _garantieOptionen[_garantieMonate] ?? '2 Jahre';
      ablaufDatum = DateTime(_kaufDatum.year, _kaufDatum.month + _garantieMonate, _kaufDatum.day);
    }

    if (ablaufDatum.year > 2099) {
      ablaufDatum = DateTime(2099, 12, 31);
    }

    final String ablaufDatumStr = _formatDateStr(ablaufDatum.day, ablaufDatum.month, ablaufDatum.year);

    String erinnerungDatenStr;
    DateTime finaleErinnerung = DateTime.now();

    if (_erinnerungNie) {
      erinnerungDatenStr = 'Nie';
    } else {
      final datePart = _erinnerungsDatum ?? ablaufDatum.subtract(const Duration(days: 14));
      final timePart = _erinnerungsUhrzeit ?? TimeOfDay.now();

      finaleErinnerung = DateTime(datePart.year, datePart.month, datePart.day, timePart.hour, timePart.minute);

      Map<String, dynamic> timerData = {
        'ausloeseZeit': finaleErinnerung.toIso8601String(),
      };
      erinnerungDatenStr = jsonEncode(timerData);
    }

    int notificationId;
    if (widget.bearbeitenGerat != null && widget.bearbeitenGerat!['notificationId'] != null) {
      notificationId = int.tryParse(widget.bearbeitenGerat!['notificationId']!) ??
          DateTime.now().millisecondsSinceEpoch.remainder(100000);
    } else {
      notificationId = DateTime.now().millisecondsSinceEpoch.remainder(100000);
    }

    if (!_erinnerungNie) {
      final notificationGerat = <String, String>{
        'name': name,
        'woGekauft': woGekauft,
        'hersteller': hersteller,
        'preis': rawPreis,
        'waehrung': _selectedWaehrung ?? '€',
        'kaufDatum': _formatDateStr(_kaufDatum.day, _kaufDatum.month, _kaufDatum.year),
        'garantieDauer': garantieDauerText,
        'kategorie': _kategorie,
        'ablaufDatum': ablaufDatumStr,
        'bemerkung': _bemerkungController.text.trim(),
      };

      await NotificationService().scheduleNotification(
        id: notificationId,
        produktName: name,
        ablaufDatumStr: ablaufDatumStr,
        benachrichtigungsDatum: finaleErinnerung,
        langCode: lang,
        gerat: notificationGerat,
      );
    } else {
      await NotificationService().cancelNotification(notificationId);
    }

    String bildPfade = _bonBilder.map((b) => b.path).join(',');

    final gueltigeBonPfade = _bonBilder.map((b) => b.path).toSet();
    final String kachelPfade = _kachelAuswahl
        .where((p) => gueltigeBonPfade.contains(p))
        .join(',');

    String bemerkungText = _bemerkungController.text.trim();

    String? existingCalendarEventId = widget.bearbeitenGerat?['calendarEventId'];
    String? existingCalendarId = widget.bearbeitenGerat?['calendarId'];
    String? newCalendarEventId = existingCalendarEventId;
    String? newCalendarId = existingCalendarId;

    if (!widget.isFromTutorial &&
        settings.preferredCalendarApp != 'ics' &&
        (settings.autoAddToCalendar || settings.autoUpdateCalendar)) {
      final description =
          'Garantie bis $ablaufDatumStr\n'
          'Gekauft bei: $woGekauft\n'
          'Kategorie: ${getText(lang, _kategorie)}';

      if (existingCalendarEventId != null && existingCalendarEventId.isNotEmpty) {
        if (settings.autoUpdateCalendar) {
          final updated = await CalendarService().updateEvent(
            eventId: existingCalendarEventId,
            calendarId: existingCalendarId,
            providerId: settings.preferredCalendarApp,
            title: name,
            description: description,
            expiryDate: ablaufDatum,
            startTime: _erinnerungNie ? null : _erinnerungsUhrzeit,
            reminderMinutes: settings.defaultReminderMinutes,
          );
          if (updated != null) {
            newCalendarEventId = updated.eventId;
            newCalendarId = updated.calendarId;
          } else {
            final created = await CalendarService().addEvent(
              title: name,
              description: description,
              expiryDate: ablaufDatum,
              startTime: _erinnerungNie ? null : _erinnerungsUhrzeit,
              providerId: settings.preferredCalendarApp,
              reminderMinutes: settings.defaultReminderMinutes,
            );
            if (created != null) {
              newCalendarEventId = created.eventId;
              newCalendarId = created.calendarId;
            }
          }
        }
      } else {
        if (settings.autoAddToCalendar) {
          final created = await CalendarService().addEvent(
            title: name,
            description: description,
            expiryDate: ablaufDatum,
            startTime: _erinnerungNie ? null : _erinnerungsUhrzeit,
            providerId: settings.preferredCalendarApp,
            reminderMinutes: settings.defaultReminderMinutes,
          );
          if (created != null) {
            newCalendarEventId = created.eventId;
            newCalendarId = created.calendarId;
          }
        }
      }
    }

    if (!mounted) return;

    Navigator.pop(context, <String, String>{
      'name': name,
      'woGekauft': woGekauft,
      'hersteller': hersteller,
      'preis': rawPreis,
      'waehrung': _selectedWaehrung ?? '€',
      'kaufDatum': _formatDateStr(_kaufDatum.day, _kaufDatum.month, _kaufDatum.year),
      'garantieDauer': garantieDauerText,
      'kategorie': _kategorie,
      'ablaufDatum': ablaufDatumStr,
      'erinnerung': erinnerungDatenStr,
      'bildPfade': bildPfade,
      'kachelPfade': kachelPfade,
      'notificationId': notificationId.toString(),
      'bemerkung': bemerkungText,
      'calendarEventId': newCalendarEventId ?? '',
      'calendarId': newCalendarId ?? '',
    });
  }

  Widget _sectionHeader(IconData icon, String text, SettingsProvider settings) {
    return Row(
      children: [
        Icon(icon, color: settings.appButtonColor, size: 20),
        const SizedBox(width: 8),
        Text(text, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    final lang = settings.languageCode;
    final useAmPm = settings.useAmPm;

    DateTime displayDate = _erinnerungsDatum ?? _ablaufDatum.subtract(const Duration(days: 14));
    TimeOfDay displayTime = _erinnerungsUhrzeit ?? TimeOfDay.now();

    final tag = displayDate.day.toString().padLeft(2, '0');
    final monat = displayDate.month.toString().padLeft(2, '0');
    final jahr = displayDate.year.toString();

    final anzeigeZeitString = _formatUhrzeitAnzeige(displayTime, useAmPm, lang);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    bool isAblaufInVergangenheit = _ablaufDatum.isBefore(today);

    final verfuegbareLaeden = _getLadenVorschlaegeList();

    return Scaffold(
      appBar: AppBar(
        title: Text(getText(lang, 'app_title')),
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: AbsorbPointer(
              absorbing: TutorialHelper.isTutorialActive,
              child: SingleChildScrollView(
                physics: TutorialHelper.isTutorialActive
                    ? const NeverScrollableScrollPhysics()
                    : const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  children: [
                    _buildKachel(
                      context,
                      child: Column(
                        key: _nameKey,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            controller: _nameController,
                            inputFormatters: [LengthLimitingTextInputFormatter(15)],
                            decoration: InputDecoration(
                              labelText: getText(lang, 'product_name'),
                              prefixIcon: const Icon(Icons.devices),
                              enabledBorder: OutlineInputBorder(
                                  borderSide: BorderSide(color: _nameError ? Colors.red : Colors.grey)),
                              focusedBorder: OutlineInputBorder(
                                  borderSide: BorderSide(
                                      color: _nameError ? Colors.red : settings.appButtonColor, width: 2)),
                            ),
                            onChanged: (_) => setState(() => _nameError = false),
                          ),
                          const SizedBox(height: 16),
                          DropdownButtonFormField<String>(
                            initialValue: _kategorie,
                            decoration: const InputDecoration(border: OutlineInputBorder()),
                            items: _kategorieKeys
                                .map((kat) => DropdownMenuItem(value: kat, child: Text(getText(lang, kat))))
                                .toList(),
                            onChanged: (val) {
                              if (val != null) setState(() => _kategorie = val);
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    _buildKachel(
                      context,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Column(
                            key: _kaufdetailsKey,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _sectionHeader(Icons.shopping_bag, getText(lang, 'buy_details'), settings),
                              const SizedBox(height: 12),

                              TextField(
                                controller: _herstellerController,
                                textCapitalization: TextCapitalization.none,
                                inputFormatters: [LengthLimitingTextInputFormatter(15)],
                                decoration: InputDecoration(
                                  labelText: getText(lang, 'manufacturer'),
                                  prefixIcon: const Icon(Icons.business),
                                  suffixIcon: _getHerstellerVorschlaegeList().isNotEmpty
                                      ? PopupMenuButton<String>(
                                          icon: const Icon(Icons.arrow_drop_down, size: 24),
                                          position: PopupMenuPosition.under,
                                          onSelected: (String newValue) {
                                            setState(() {
                                              _herstellerController.text = newValue;
                                              _herstellerError = false;
                                            });
                                          },
                                          itemBuilder: (BuildContext context) {
                                            return _getHerstellerVorschlaegeList().map((h) {
                                              return PopupMenuItem<String>(
                                                value: h,
                                                child: ConstrainedBox(
                                                  constraints: const BoxConstraints(maxWidth: 150),
                                                  child: Text(
                                                    h.isEmpty ? getText(lang, 'select_empty') : h,
                                                    overflow: TextOverflow.ellipsis,
                                                    maxLines: 1,
                                                  ),
                                                ),
                                              );
                                            }).toList();
                                          },
                                        )
                                      : null,
                                  enabledBorder: OutlineInputBorder(
                                      borderSide: BorderSide(color: _herstellerError ? Colors.red : Colors.grey)),
                                  focusedBorder: OutlineInputBorder(
                                      borderSide: BorderSide(
                                          color: _herstellerError ? Colors.red : settings.appButtonColor, width: 2)),
                                ),
                                onChanged: (_) => setState(() => _herstellerError = false),
                              ),

                              const SizedBox(height: 16),

                              TextField(
                                controller: _woGekauftController,
                                textCapitalization: TextCapitalization.words,
                                inputFormatters: [LengthLimitingTextInputFormatter(15)],
                                decoration: InputDecoration(
                                  labelText: getText(lang, 'bought_at'),
                                  prefixIcon: const Icon(Icons.store),
                                  suffixIcon: verfuegbareLaeden.isNotEmpty
                                      ? PopupMenuButton<String>(
                                          icon: const Icon(Icons.arrow_drop_down, size: 24),
                                          position: PopupMenuPosition.under,
                                          onSelected: (String newValue) {
                                            setState(() {
                                              _woGekauftController.text = newValue;
                                              _woGekauftError = false;
                                            });
                                          },
                                          itemBuilder: (BuildContext context) {
                                            return verfuegbareLaeden.map((laden) {
                                              return PopupMenuItem<String>(
                                                value: laden,
                                                child: ConstrainedBox(
                                                  constraints: const BoxConstraints(maxWidth: 150),
                                                  child: Text(
                                                    laden.isEmpty ? getText(lang, 'select_empty') : laden,
                                                    overflow: TextOverflow.ellipsis,
                                                    maxLines: 1,
                                                  ),
                                                ),
                                              );
                                            }).toList();
                                          },
                                        )
                                      : null,
                                  enabledBorder: OutlineInputBorder(
                                      borderSide: BorderSide(color: _woGekauftError ? Colors.red : Colors.grey)),
                                  focusedBorder: OutlineInputBorder(
                                      borderSide: BorderSide(
                                          color: _woGekauftError ? Colors.red : settings.appButtonColor, width: 2)),
                                ),
                                onChanged: (_) => setState(() => _woGekauftError = false),
                              ),

                              const SizedBox(height: 16),

                              TextField(
                                controller: _preisController,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                inputFormatters: [
                                  FilteringTextInputFormatter.allow(RegExp(r'^\d*[,.]?\d*')),
                                  LengthLimitingTextInputFormatter(15),
                                ],
                                decoration: InputDecoration(
                                  labelText: getText(lang, 'price'),
                                  prefixIcon: const Icon(Icons.payments),
                                  suffixIcon: PopupMenuButton<String>(
                                    icon: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(_selectedWaehrung ?? '€',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                                        const Icon(Icons.arrow_drop_down, size: 20),
                                      ],
                                    ),
                                    position: PopupMenuPosition.under,
                                    onSelected: (String newValue) {
                                      setState(() => _selectedWaehrung = newValue);
                                    },
                                    itemBuilder: (BuildContext context) {
                                      final selected = settings.selectedCurrencies;
                                       final list = selected.isEmpty
                                           ? appCurrencies
                                           : appCurrencies
                                               .where((c) => selected.contains(c['symbol']))
                                               .toList();
                                       return list.map((c) {
                                        return PopupMenuItem<String>(
                                          value: c['symbol'],
                                          child: Text('${getText(lang, c['label_key']!)} (${c['symbol']})'),
                                        );
                                      }).toList();
                                    },
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                      borderSide: BorderSide(color: _preisError ? Colors.red : Colors.grey)),
                                  focusedBorder: OutlineInputBorder(
                                      borderSide: BorderSide(
                                          color: _preisError ? Colors.red : settings.appButtonColor, width: 2)),
                                ),
                                onChanged: (_) => setState(() => _preisError = false),
                              ),

                              const SizedBox(height: 16),

                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    getText(lang, 'buy_date'),
                                    style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                                  ),
                                  const SizedBox(height: 4),
                                  Material(
                                    color: Colors.transparent,
                                    borderRadius: BorderRadius.circular(8),
                                    clipBehavior: Clip.antiAlias,
                                    child: InkWell(
                                      splashColor: Colors.grey.withValues(alpha: 0.18),
                                      highlightColor: Colors.grey.withValues(alpha: 0.10),
                                      onTap: _kaufDatumAuswaehlen,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 14, horizontal: 12),
                                        decoration: BoxDecoration(
                                            border:
                                                Border.all(color: Colors.grey.shade400),
                                            borderRadius: BorderRadius.circular(8)),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(
                                                '${_kaufDatum.day.toString().padLeft(2, '0')}.${_kaufDatum.month.toString().padLeft(2, '0')}.${_kaufDatum.year}',
                                                style: const TextStyle(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w600)),
                                            Icon(Icons.calendar_month,
                                                color: settings.appButtonColor,
                                                size: 20),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),

                          const SizedBox(height: 16),

                          Column(
                            key: _garantieKey,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _sectionHeader(Icons.timer, getText(lang, 'warranty_duration'), settings),
                              const SizedBox(height: 8),

                              Wrap(
                                spacing: 8.0,
                                children: [
                                  ..._garantieOptionen.entries.map((entry) {
                                    return ChoiceChip(
                                      label: Text(localizeDuration(entry.value, lang)),
                                      selected: !_istEigeneGarantieSelected && _garantieMonate == entry.key,
                                      onSelected: (selected) {
                                        if (selected) {
                                          setState(() {
                                            _istEigeneGarantieSelected = false;
                                            _garantieMonate = entry.key;
                                            _updateReminderLimits();
                                          });
                                        }
                                      },
                                    );
                                  }),
                                  ChoiceChip(
                                    label: Text(getText(lang, 'own_duration')),
                                    selected: _istEigeneGarantieSelected,
                                    onSelected: (selected) {
                                      if (selected) {
                                        setState(() {
                                          _istEigeneGarantieSelected = true;
                                          _berechneEigeneGarantie();
                                        });
                                      }
                                    },
                                  ),
                                ],
                              ),

                              if (_istEigeneGarantieSelected) ...[
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                      flex: 2,
                                      child: TextField(
                                        controller: _eigeneGarantieController,
                                        keyboardType: TextInputType.number,
                                        inputFormatters: [
                                          FilteringTextInputFormatter.digitsOnly,
                                          LengthLimitingTextInputFormatter(4)
                                        ],
                                        decoration: InputDecoration(
                                          labelText: getText(lang, 'duration'),
                                          enabledBorder: OutlineInputBorder(
                                              borderSide: BorderSide(
                                                  color: _dauerError ? Colors.red : Colors.grey)),
                                          focusedBorder: OutlineInputBorder(
                                              borderSide: BorderSide(
                                                  color: _dauerError ? Colors.red : settings.appButtonColor,
                                                  width: 2)),
                                        ),
                                        onChanged: (wert) {
                                          setState(() => _dauerError = false);
                                          _berechneEigeneGarantie();
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      flex: 3,
                                      child: DropdownButtonFormField<String>(
                                        initialValue: _eigeneGarantieEinheit,
                                        decoration: InputDecoration(
                                            labelText: getText(lang, 'unit'),
                                            border: const OutlineInputBorder()),
                                        items: ['Wochen', 'Monate', 'Jahre']
                                            .map((e) => DropdownMenuItem(
                                                value: e, child: Text(getText(lang, e.toLowerCase()))))
                                            .toList(),
                                        onChanged: (neu) {
                                          if (neu != null) {
                                            setState(() {
                                              _eigeneGarantieEinheit = neu;
                                              _dauerError = false;
                                              _berechneEigeneGarantie();
                                            });
                                          }
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              const SizedBox(height: 12),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                    color: settings.appButtonColor.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(8)),
                                child: Text(
                                  '${getText(lang, 'expiry_date')}: ${_ablaufDatum.day.toString().padLeft(2, '0')}.${_ablaufDatum.month.toString().padLeft(2, '0')}.${_ablaufDatum.year}',
                                  style: TextStyle(color: settings.appButtonColor, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),

                          const SizedBox(height: 16),

                          TextField(
                            controller: _bemerkungController,
                            maxLines: 3,
                            maxLength: 500,
                            decoration: InputDecoration(
                              labelText: getText(lang, 'remarks'),
                              hintText: getText(lang, 'remarks_hint'),
                              border: const OutlineInputBorder(),
                              alignLabelWithHint: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    _buildKachel(
                      context,
                      child: Column(
                        key: _timerKey,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _sectionHeader(
                                  Icons.notifications_active, getText(lang, 'set_reminder'), settings),
                              Row(
                                children: [
                                  Text(getText(lang, 'never')),
                                  Checkbox(
                                    value: _erinnerungNie,
                                    onChanged: isAblaufInVergangenheit
                                        ? null
                                        : (val) {
                                            setState(() {
                                              _erinnerungNie = val ?? false;
                                            });
                                          },
                                  ),
                                ],
                              ),
                            ],
                          ),

                          if (!_erinnerungNie) ...[
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(8),
                                     splashColor: Colors.grey.withValues(alpha: 0.18),
                                     highlightColor: Colors.grey.withValues(alpha: 0.10),
                                     onTap: _erinnerungsDatumAuswaehlen,
                                    child: Container(
                                      padding:
                                          const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
                                      decoration: BoxDecoration(
                                        border: Border.all(color: Colors.grey.shade400),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text('$tag.$monat.$jahr',
                                              style: const TextStyle(
                                                  fontSize: 15, fontWeight: FontWeight.w600)),
                                          Icon(Icons.calendar_month,
                                              color: settings.appButtonColor, size: 20),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(8),
                                     splashColor: Colors.grey.withValues(alpha: 0.18),
                                     highlightColor: Colors.grey.withValues(alpha: 0.10),
                                     onTap: _erinnerungsZeitAuswaehlen,
                                    child: Container(
                                      padding:
                                          const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
                                      decoration: BoxDecoration(
                                        border: Border.all(color: Colors.grey.shade400),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(anzeigeZeitString,
                                              style: const TextStyle(
                                                  fontSize: 15, fontWeight: FontWeight.w600)),
                                          const Icon(Icons.access_time,
                                              color: Colors.orangeAccent, size: 20),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    if (kIsWeb)
                      _buildKachel(
                        context,
                        child: Column(
                          key: _fotosKey,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _sectionHeader(
                                Icons.receipt_long, getText(lang, 'photos'), settings),
                            const SizedBox(height: 20),
                            Center(
                              child: Column(
                                children: [
                                  Opacity(
                                    opacity: 0.30,
                                    child: Image.asset(
                                      'assets/logo.png',
                                      width: 72,
                                      height: 72,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    lang == 'de'
                                        ? 'Fotos nur in der App verfügbar'
                                        : lang == 'fr'
                                            ? 'Photos disponibles uniquement dans l\'application'
                                            : lang == 'es'
                                                ? 'Fotos disponibles solo en la aplicación'
                                                : 'Photos only available in the app',
                                    style: const TextStyle(
                                        color: Colors.grey, fontSize: 13),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 20),
                          ],
                        ),
                      )
                    else
                    _buildKachel(
                      context,
                      child: Column(
                        key: _fotosKey,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  _sectionHeader(
                                      Icons.receipt_long, getText(lang, 'photos'), settings),
                                  const SizedBox(width: 4),
                                  IconButton(
                                    icon: Icon(
                                      _showFotoInfo ? Icons.info : Icons.info_outline,
                                      color: settings.appButtonColor,
                                      size: 20,
                                    ),
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(),
                                    onPressed: () {
                                      setState(() {
                                        _showFotoInfo = !_showFotoInfo;
                                      });
                                    },
                                  ),
                                ],
                              ),
                              Row(
                                children: [
                                  Text('${_bonBilder.length} / 4',
                                      style: const TextStyle(
                                          color: Colors.grey, fontWeight: FontWeight.bold)),
                                  if (_kachelAuswahl.isNotEmpty) ...[
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.amber.withValues(alpha: 0.2),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.star, size: 12, color: Colors.amber),
                                          const SizedBox(width: 2),
                                          Text('${_kachelAuswahl.length}',
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.amber.shade800,
                                                  fontWeight: FontWeight.bold)),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                          if (_showFotoInfo) ...[
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: settings.appButtonColor.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                getText(lang, 'photo_info_text'),
                                style: TextStyle(fontSize: 13, color: settings.appButtonColor),
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          // Analyse-Bereiche: geteilt (Dokument/Beleg) sobald
                          // OCR und Dokument-Modus aktiv sind, sonst wie bisher.
                          if (!kIsWeb && OcrModelManager.supportsOcr && settings.useOcr && settings.documentModeEnabled)
                            _buildAnalysisAreas(settings)
                          else if (!kIsWeb && OcrModelManager.supportsOcr && settings.useOcr)
                            _buildLegacyAnalysisArea(settings),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              getText(lang, 'tile_preview_hint'),
                              style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                            ),
                          ),
                          const SizedBox(height: 12),

                          Container(
                            padding: _fotoError ? const EdgeInsets.all(8) : EdgeInsets.zero,
                            decoration: _fotoError
                                ? BoxDecoration(
                                    border: Border.all(color: Colors.red, width: 2),
                                    borderRadius: BorderRadius.circular(8))
                                : null,
                            child: Wrap(
                              spacing: 16,
                              runSpacing: 16,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                ..._bonBilder.map((bild) {
                                  final bool isPreview = _kachelAuswahl.contains(bild.path);
                                  return Draggable<String>(
                                    data: bild.path,
                                    feedback: Material(
                                      color: Colors.transparent,
                                      child: SizedBox(
                                        width: 80,
                                        height: 80,
                                        child: Image.file(File(bild.path), fit: BoxFit.cover),
                                      ),
                                    ),
                                    childWhenDragging: const Opacity(
                                      opacity: 0.4,
                                      child: SizedBox(width: 100, height: 100),
                                    ),
                                    child: SizedBox(
                                      width: 100,
                                      height: 100,
                                    child: Stack(
                                      children: [
                                        Positioned.fill(
                                          child: GestureDetector(
                                            onTap: () => _zeigeBildVollbild(bild.path),
                                            child: AnimatedContainer(
                                              duration: const Duration(milliseconds: 180),
                                              curve: Curves.easeOut,
                                              decoration: BoxDecoration(
                                                borderRadius: BorderRadius.circular(8),
                                                border: Border.all(
                                                  color: isPreview ? Colors.amber : Colors.transparent,
                                                  width: 2.5,
                                                ),
                                              ),
                                              child: ClipRRect(
                                                borderRadius: BorderRadius.circular(6),
                                                child: kIsWeb
                                                    ? Image.network(bild.path, fit: BoxFit.cover, key: ValueKey('${bild.path}_${_imageVersions[bild.path] ?? 0}'))
                                                    : Image.file(File(bild.path), fit: BoxFit.cover, key: ValueKey('${bild.path}_${_imageVersions[bild.path] ?? 0}')),
                                              ),
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          top: 4,
                                          left: 4,
                                          child: GestureDetector(
                                            onTap: () => _toggleKachelAuswahl(bild.path),
                                            child: AnimatedContainer(
                                              duration: const Duration(milliseconds: 180),
                                              curve: Curves.easeOut,
                                              padding: const EdgeInsets.all(4),
                                              decoration: BoxDecoration(
                                                color: isPreview ? Colors.amber : Colors.black54,
                                                shape: BoxShape.circle,
                                                boxShadow: [
                                                  BoxShadow(
                                                    color: Colors.black.withValues(alpha: 0.2),
                                                    blurRadius: 3,
                                                  ),
                                                ],
                                              ),
                                              child: Icon(
                                                isPreview ? Icons.star : Icons.star_border,
                                                size: 14,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                        Positioned(
                                          top: 4,
                                          right: 4,
                                          child: GestureDetector(
                                            onTap: () => setState(() {
                                              _bonBilder.remove(bild);
                                              _kachelAuswahl.remove(bild.path);
                                            }),
                                            child: Container(
                                              padding: const EdgeInsets.all(4),
                                              decoration: const BoxDecoration(
                                                  color: Colors.red, shape: BoxShape.circle),
                                              child: const Icon(Icons.close,
                                                  size: 14, color: Colors.white),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                                }),
                                if (_bonBilder.length < 4)
                                  InkWell(
                                    borderRadius: BorderRadius.circular(8),
                                     splashColor: Colors.grey.withValues(alpha: 0.18),
                                     highlightColor: Colors.grey.withValues(alpha: 0.10),
                                     onTap: () => _zeigeFotoOptionen(lang),
                                    child: Container(
                                      width: 60,
                                      height: 60,
                                      decoration: BoxDecoration(
                                        color: Theme.of(context).scaffoldBackgroundColor,
                                        border: Border.all(color: Colors.grey.shade400),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Center(
                                        child: Icon(Icons.add_a_photo,
                                            color: settings.appButtonColor, size: 24),
                                      ),
                                    ),
                                  )
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),


                    const SizedBox(height: 28),

                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton.icon(
                        key: _saveKey,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: settings.appButtonColor,
                          foregroundColor: settings.onAppButtonColor,
                          elevation: 2,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                        icon: Icon(Icons.save_outlined,
                            color: settings.onAppButtonColor),
                        onPressed: _speichern,
                        label: Text(getText(lang, 'save'),
                            style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: settings.onAppButtonColor)),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKachel(BuildContext context, {required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16.0),
      decoration: AppDesign.tileDecoration(context),
      child: child,
    );
  }
}

class _RegionSelectorDialog extends StatefulWidget {
  final String bildPfad;
  const _RegionSelectorDialog({required this.bildPfad});

  @override
  State<_RegionSelectorDialog> createState() => _RegionSelectorDialogState();
}

class _RegionSelectorDialogState extends State<_RegionSelectorDialog> {
  Offset? _start;
  Offset? _current;
  final GlobalKey _boxKey = GlobalKey();
  Size? _imageSize;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      try {
        final bytes = File(widget.bildPfad).readAsBytesSync();
        final decoded = img.decodeImage(bytes);
        if (decoded != null) {
          _imageSize = Size(decoded.width.toDouble(), decoded.height.toDouble());
        }
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final lang = settings.languageCode;
    return AlertDialog(
      title: Text(getText(lang, 'ocr_select_region')),
      content: SizedBox(
        width: double.maxFinite,
        height: 320,
        child: GestureDetector(
          key: _boxKey,
          onPanStart: (d) {
            setState(() {
              _start = d.localPosition;
              _current = d.localPosition;
            });
          },
          onPanUpdate: (d) {
            setState(() {
              _current = d.localPosition;
            });
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              kIsWeb
                  ? Image.network(widget.bildPfad, fit: BoxFit.contain)
                  : Image.file(File(widget.bildPfad), fit: BoxFit.contain),
              if (_start != null && _current != null)
                Positioned.fromRect(
                  rect: Rect.fromPoints(_start!, _current!),
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.red, width: 2),
                      color: Colors.red.withValues(alpha: 0.15),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(getText(lang, 'cancel')),
        ),
        TextButton(
          onPressed: () {
            if (_start == null || _current == null) {
              Navigator.pop(context);
              return;
            }
            final renderBox =
                _boxKey.currentContext?.findRenderObject() as RenderBox?;
            final size = renderBox?.size ?? const Size(1, 1);
             final rect = Rect.fromPoints(_start!, _current!);
             // Bild wird mit BoxFit.contain angezeigt -> tatsaechliche
             // Bildflaeche (offset/size) berechnen und Koordinaten darauf mappen,
             // damit die Auswahl nicht verzerrt wird.
             double imgLeft = 0, imgTop = 0, imgW = size.width, imgH = size.height;
             final imgSize = _imageSize;
             if (imgSize != null && imgSize.width > 0 && imgSize.height > 0) {
               final imgAspect = imgSize.width / imgSize.height;
               final boxAspect = size.width / size.height;
               if (imgAspect > boxAspect) {
                 imgW = size.width;
                 imgH = size.width / imgAspect;
                 imgTop = (size.height - imgH) / 2;
               } else {
                 imgH = size.height;
                 imgW = size.height * imgAspect;
                 imgLeft = (size.width - imgW) / 2;
               }
             }
             double toImgX(double v) => ((v - imgLeft) / imgW).clamp(0.0, 1.0);
             double toImgY(double v) => ((v - imgTop) / imgH).clamp(0.0, 1.0);
             final normalized = Rect.fromLTWH(
               toImgX(rect.left),
               toImgY(rect.top),
               (toImgX(rect.right) - toImgX(rect.left)).abs(),
               (toImgY(rect.bottom) - toImgY(rect.top)).abs(),
             );
             Navigator.pop(context, normalized);
          },
          child: Text(getText(lang, 'ocr_apply')),
        ),
      ],
    );
  }
}
