import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show Random;
import 'dart:typed_data' show BytesBuilder, Uint8List;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:provider/provider.dart';
import 'package:garantiemanager/utils/app_version.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:archive/archive_io.dart';
import 'package:cryptography/cryptography.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:garantiemanager/services/calendar_service.dart';
import 'package:garantiemanager/services/notification_service.dart';
import 'package:garantiemanager/utils/app_log.dart';
import 'package:garantiemanager/utils/connectivity_helper.dart';
import 'package:garantiemanager/utils/reminder_widget.dart';
import 'package:garantiemanager/screens/settings/calendar_settings_dialog.dart';
import 'package:garantiemanager/screens/settings/gesture_settings_screen.dart';
import 'settings/currency_selection_screen.dart';
import 'settings/spellcheck_languages_screen.dart';
import 'package:garantiemanager/screens/settings/ocr_settings_screen.dart';
import 'package:garantiemanager/services/ocr/ocr_model_manager.dart';
import 'package:garantiemanager/screens/settings/update_settings_screen.dart';
import 'package:garantiemanager/screens/settings/notification_settings_screen.dart';
import 'package:garantiemanager/screens/settings/widget_settings_screen.dart'; 
import 'package:garantiemanager/services/settings_provider.dart';
import 'package:garantiemanager/screens/settings/color_settings_screen.dart';
import 'package:garantiemanager/ui/grouped_card.dart';
import 'package:garantiemanager/ui/snackbar_helper.dart';

/// Magic prefix of an encrypted backup file:
/// `WMENC1` + salt(16) + nonce(12) + mac(16) + ciphertext.
const String _backupMagic = 'WMENC1';

bool _isEncryptedBackup(Uint8List data) {
  final magic = utf8.encode(_backupMagic);
  if (data.length < magic.length) return false;
  for (var i = 0; i < magic.length; i++) {
    if (data[i] != magic[i]) return false;
  }
  return true;
}

Future<SecretKey> _deriveBackupKey(String password, List<int> salt) {
  final kdf = Pbkdf2.hmacSha256(iterations: 100000, bits: 256);
  return kdf.deriveKeyFromPassword(password: password, nonce: salt);
}

Future<Uint8List> encryptBackupBytes(
    Uint8List plain, String password) async {
  final salt = List<int>.generate(16, (_) => Random.secure().nextInt(256));
  final key = await _deriveBackupKey(password, salt);
  final algorithm = AesGcm.with256bits();
  final nonce = algorithm.newNonce();
  final cipherData =
      await algorithm.encrypt(plain, secretKey: key, nonce: nonce);
  final out = BytesBuilder(copy: false);
  out.add(utf8.encode(_backupMagic));
  out.add(salt);
  out.add(nonce);
  out.add(cipherData.mac.bytes);
  out.add(cipherData.cipherText);
  return out.toBytes();
}

Future<Uint8List> decryptBackupBytes(
    Uint8List data, String password) async {
  final magic = utf8.encode(_backupMagic);
  if (data.length < magic.length + 16 + 12 + 16) {
    throw const FormatException('encrypted backup too short');
  }
  var offset = magic.length;
  final salt = data.sublist(offset, offset + 16);
  offset += 16;
  final nonce = data.sublist(offset, offset + 12);
  offset += 12;
  final mac = data.sublist(offset, offset + 16);
  offset += 16;
  final cipherText = data.sublist(offset);
  final key = await _deriveBackupKey(password, salt);
  final plain = await AesGcm.with256bits().decrypt(
    SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
    secretKey: key,
  );
  return Uint8List.fromList(plain);
}

/// Extracts the backup ZIP into [extractPath] (flattened file names,
/// so no Zip-Slip). Returns `[readable ? 1 : 0, unreadableCount]`.
/// Runs in an isolate – large backups must not block the UI.
List<int> _extractBackupZip(List<int> bytes, String extractPath) {
  Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    return [0, 0];
  }
  var unreadable = 0;
  for (final file in archive) {
    try {
      if (!file.isFile) continue;
      final cleanName = file.name.replaceAll('\\', '/').split('/').last;
      if (cleanName.isEmpty) continue;
      final outFile = File('$extractPath/$cleanName');
      outFile.createSync(recursive: true);
      outFile.writeAsBytesSync(file.content as List<int>);
    } catch (_) {
      unreadable++;
    }
  }
  return [1, unreadable];
}

/// Copies the extracted backup files into the documents folder.
/// Pristine photo originals go back into their subfolder. Returns the
/// number of copy failures. Runs in an isolate.
int _copyExtractedBackupFiles(String extractPath, String docDirPath) {
  var failures = 0;
  final pristineDir = Directory('$docDirPath/edit_pristine_originals');
  for (final entity in Directory(extractPath).listSync(recursive: true)) {
    if (entity is! File) continue;
    final filename = entity.path.split(Platform.pathSeparator).last;
    if (filename.isEmpty ||
        filename == 'prefs_backup.json' ||
        filename == ReminderWidget.configFileName) {
      continue;
    }
    try {
      final isPristine = filename.startsWith('pristine_');
      if (isPristine) pristineDir.createSync(recursive: true);
      final targetPath =
          isPristine ? '${pristineDir.path}/$filename' : '$docDirPath/$filename';
      entity.copySync(targetPath);
    } catch (_) {
      failures++;
    }
  }
  return failures;
}

class SettingsScreen extends StatefulWidget {
  final VoidCallback onRestartTutorial;
  final VoidCallback onAllDataDeleted;
  final VoidCallback onDataImported;

  const SettingsScreen({
    super.key,
    required this.onRestartTutorial,
    required this.onAllDataDeleted,
    required this.onDataImported,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  int _versionTapCount = 0;
  DateTime? _lastVersionTap;

  void _onVersionTap(
      BuildContext context, SettingsProvider settings, String lang) {
    final now = DateTime.now();
    if (_lastVersionTap == null ||
        now.difference(_lastVersionTap!) > const Duration(seconds: 2)) {
      _versionTapCount = 0;
    }
    _lastVersionTap = now;
    _versionTapCount++;

    if (_versionTapCount >= 3) {
      _versionTapCount = 0;
      if (!settings.colorPickerUnlocked) {
        settings.unlockColorPicker();
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        showOnlySnackBar(context, 
          SnackBar(content: Text(getText(lang, 'color_unlocked'))),
        );
      }
    }
  }

  Future<String> _getAppVersion() async {
    try {
      final PackageInfo packageInfo = await PackageInfo.fromPlatform();
      return displayVersionWithBuild(packageInfo);
    } catch (e) {
      return 'V1.0.1';
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    final lang = settings.languageCode;

    final systemIsDark =
        MediaQuery.of(context).platformBrightness == Brightness.dark;
    final isDarkMode = settings.themeMode == ThemeMode.dark ||
        (settings.themeMode == ThemeMode.system && systemIsDark);

    final is12h = settings.useAmPm;

    return Scaffold(
      appBar: AppBar(
        title: Text(getText(lang, 'settings')),
      ),
      body: SafeArea(
  top: false,
  child: Align(
    alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GroupedCard(
                  items: [
                    GroupedCardItem(
                      leading: const Icon(Icons.school, color: Colors.orange),
                      title: Text(getText(lang, 'tutorial_restart')),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: widget.onRestartTutorial,
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                Text(
                  getText(lang, 'appearance'),
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: settings.appButtonColor),
                ),
                const SizedBox(height: 8),
                GroupedCard(
                  items: [
                    GroupedCardItem.switchTile(
                      switchSecondary: Icon(
                          isDarkMode ? Icons.dark_mode : Icons.light_mode,
                          color: Colors.indigo),
                      title: Text(getText(lang, 'dark_mode')),
                      subtitle: Text(getText(lang, 'dark_mode_desc')),
                      value: isDarkMode,
                      onChanged: (bool value) {
                        settings.setThemeMode(
                            value ? ThemeMode.dark : ThemeMode.light);
                      },
                      dividerAbove: false,
                    ),

                    GroupedCardItem.switchTile(
                      switchSecondary: const Icon(Icons.access_time,
                          color: Colors.orangeAccent),
                      title: Text(is12h
                          ? getText(lang, 'switch_to_24h')
                          : getText(lang, 'switch_to_12h')),
                      value: is12h,
                      onChanged: (bool value) {
                        settings.setUseAmPm(value);
                      },
                    ),

                    GroupedCardItem(
                      leading: const Icon(Icons.sort, color: Colors.deepPurple),
                      title: Text(getText(lang, 'sort_by')),
                      trailing: Text(
                        _getSortName(lang, settings.sortOrder),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      onTap: () => _zeigeSortierungsAuswahl(context, settings),
                    ),

                    GroupedCardItem(
                      leading: Icon(Icons.language,
                          color: settings.appButtonColor),
                      title: Text(getText(lang, 'language')),
                      trailing: Text(_getLanguageName(lang),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      onTap: () {
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          builder: (context) {
                            return SafeArea(
                              child: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.all(16.0),
                                      child: Text(
                                        getText(lang, 'select_language'),
                                        style: const TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                    const Divider(height: 1),
                                    ListTile(
                                        title: const Text('Deutsch'),
                                        onTap: () {
                                          settings.setLanguage('de');
                                          Navigator.pop(context);
                                        }),
                                    ListTile(
                                        title: const Text('English'),
                                        onTap: () {
                                          settings.setLanguage('en');
                                          Navigator.pop(context);
                                        }),
                                    ListTile(
                                        title: const Text('Français'),
                                        onTap: () {
                                          settings.setLanguage('fr');
                                          Navigator.pop(context);
                                        }),
                                    ListTile(
                                        title: const Text('Español'),
                                        onTap: () {
                                          settings.setLanguage('es');
                                          Navigator.pop(context);
                                        }),
                                  ],
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),

                    GroupedCardItem(
                      leading:
                          const Icon(Icons.attach_money, color: Colors.green),
                      title: Text(getText(lang, 'currency')),
                      trailing: Text(
                        settings.currencySymbol,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const CurrencySelectionScreen(),
                        ),
                      ),
                    ),

                  ],
                ),
                const SizedBox(height: 24),

                Text(
                  getText(lang, 'behavior'),
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: settings.appButtonColor),
                ),
                const SizedBox(height: 8),
                GroupedCard(
                  items: [
                    GroupedCardItem(
                      leading: const Icon(Icons.swipe, color: Colors.teal),
                      title: Text(getText(lang, 'swipe_actions')),
                      subtitle: Text(getText(lang, 'swipe_actions_desc')),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) =>
                                const GestureSettingsScreen(),
                          ),
                        );
                      },
                      dividerAbove: false,
                    ),

                    if (!kIsWeb)
                      GroupedCardItem(
                        leading: const Icon(Icons.document_scanner,
                            color: Colors.indigo),
                        title: Text(getText(lang, 'ocr_settings_title')),
                        subtitle: Text(_ocrSettingsSummary(lang, settings)),
                        trailing:
                            const Icon(Icons.arrow_forward_ios, size: 16),
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const OcrSettingsScreen(),
                            ),
                          );
                        },
                      ),

                    GroupedCardItem(
                      leading: Icon(Icons.calendar_month,
                          color: settings.appButtonColor),
                      title: Text(getText(lang, 'calendar_settings')),
                      subtitle: Text(getText(lang, 'calendar_settings_desc')),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) =>
                                const CalendarSettingsScreen(),
                          ),
                        );
                      },
                    ),

                    GroupedCardItem(
                      leading: Icon(Icons.notifications_active,
                          color: settings.appButtonColor),
                      title: Text(getText(lang, 'notif_settings')),
                      subtitle: Text(getText(lang, 'notif_settings_desc')),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) =>
                                const NotificationSettingsScreen(),
                          ),
                        );
                      },
                    ),

                    GroupedCardItem(
                      leading: Icon(Icons.widgets,
                          color: settings.appButtonColor),
                      title: Text(getText(lang, 'widget_settings')),
                      subtitle: Text(getText(lang, 'widget_settings_desc')),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) =>
                                const WidgetSettingsScreen(),
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                if (settings.colorPickerUnlocked) ...[
                  GroupedCard(
                    items: [
                      GroupedCardItem(
                        leading: Icon(Icons.palette,
                            color: settings.appButtonColor),
                        title: Text(getText(lang, 'color_settings')),
                        subtitle: Text(getText(lang, 'color_settings_desc')),
                        trailing:
                            const Icon(Icons.arrow_forward_ios, size: 16),
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (context) =>
                                    const ColorSettingsScreen()),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ],

                Text(
                  getText(lang, 'data_management'),
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: settings.appButtonColor),
                ),
                const SizedBox(height: 8),
                GroupedCard(
                  items: [
                    GroupedCardItem(
                      leading:
                          const Icon(Icons.upload_file, color: Colors.teal),
                      title: Text(getText(lang, 'export_data')),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () => _exportieren(context, lang),
                    ),
                    GroupedCardItem(
                      leading: const Icon(Icons.download_for_offline,
                          color: Colors.amber),
                      title: Text(getText(lang, 'import_data')),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () => _importieren(context, settings, lang),
                    ),
                    GroupedCardItem(
                      leading: const Icon(Icons.delete_forever,
                          color: Colors.redAccent),
                      title: Text(
                        getText(lang, 'delete_all_data'),
                        style: const TextStyle(
                            color: Colors.redAccent,
                            fontWeight: FontWeight.bold),
                      ),
                      trailing: const Icon(Icons.arrow_forward_ios,
                          size: 16, color: Colors.redAccent),
                      onTap: () => _alleDatenLoeschen(context, settings, lang),
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                Text(
                  getText(lang, 'info'),
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: settings.appButtonColor),
                ),
                const SizedBox(height: 8),
                GroupedCard(
                  items: [
                    GroupedCardItem(
                      leading: Icon(Icons.info_outline,
                          color: settings.appButtonColor),
                      title: Text(getText(lang, 'app_version')),
                      trailing: FutureBuilder<String>(
                        future: _getAppVersion(),
                        builder: (context, snapshot) {
                          final versionText = snapshot.hasData
                              ? '${snapshot.data}'
                              : getText(lang, 'loading');
                          return Text(
                            versionText,
                            style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: Colors.grey),
                          );
                        },
                      ),
                      onTap: () => _onVersionTap(context, settings, lang),
                    ),
                    GroupedCardItem(
                      leading: Icon(Icons.system_update,
                          color: settings.appButtonColor),
                      title: Text(getText(lang, 'updates')),
                      subtitle: Text(getText(lang, 'updates_desc')),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const UpdateSettingsScreen(),
                          ),
                        );
                      },
                    ),
                    GroupedCardItem(
                      leading: const Icon(Icons.security,
                          color: Colors.deepOrange),
                      title: Text(getText(lang, 'privacy_policy')),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () => _zeigeDatenschutzerklaerung(context, lang),
                    ),
                    GroupedCardItem(
                      leading: const Icon(Icons.gavel, color: Colors.purple),
                      title: Text(getText(lang, 'imprint')),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () => _zeigeImpressum(context, lang),
                    ),
                    GroupedCardItem(
                      leading: const Icon(Icons.code, color: Colors.grey),
                      title: Text(getText(lang, 'licenses')),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () async {
                        final version = await _getAppVersion();
                        if (!context.mounted) return;
                        showLicensePage(
                          context: context,
                          applicationName: getText(lang, 'app_title'),
                          applicationVersion: version,
                          applicationIcon: Padding(
                            padding: const EdgeInsets.all(16.0),
                            child: Image.asset('assets/logo.png',
                                width: 64, height: 64),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    )
    );
  }

  void _showLoading(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return const Center(child: CircularProgressIndicator());
      },
    );
  }

  /// Optional backup password dialog. Returns null = canceled,
  /// '' = export without encryption, otherwise the chosen password.
  Future<String?> _askBackupPassword(
      BuildContext context, String lang) async {
    final controller = TextEditingController();
    String? error;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(getText(lang, 'backup_password_title')),
          content: TextField(
            controller: controller,
            obscureText: true,
            autofocus: true,
            decoration: InputDecoration(
              labelText: getText(lang, 'backup_password_label'),
              hintText: getText(lang, 'backup_password_hint'),
              errorText: error,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(getText(lang, 'cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child: Text(getText(lang, 'backup_no_password')),
            ),
            ElevatedButton(
              onPressed: () {
                final pw = controller.text;
                if (pw.length < 8) {
                  setState(() =>
                      error = getText(lang, 'backup_password_hint'));
                  return;
                }
                Navigator.pop(ctx, pw);
              },
              child: Text(getText(lang, 'ok')),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    return result;
  }

  /// Simple password prompt for decrypting an imported backup.
  /// Returns null = canceled.
  Future<String?> _askDecryptPassword(
      BuildContext context, String lang) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getText(lang, 'backup_password_title')),
        content: TextField(
          controller: controller,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(
            labelText: getText(lang, 'backup_password_label'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(getText(lang, 'cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(getText(lang, 'ok')),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _exportieren(BuildContext context, String lang) async {
    final wahl = await showDialog<String>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text(getText(lang, 'export_data')),
          content: Text(getText(lang, 'export_method_desc')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'share'),
              child: Text(getText(lang, 'export_share')),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, 'save'),
              child: Text(getText(lang, 'export_save')),
            ),
          ],
        );
      },
    );

    if (wahl == null) return;

    if (!context.mounted) return;
    final password = await _askBackupPassword(context, lang);
    if (password == null) return;

    if (!context.mounted) return;
    _showLoading(context);
    await Future.delayed(const Duration(milliseconds: 50));

    try {
      final docDir = await getApplicationDocumentsDirectory();
      final tempDir = await getTemporaryDirectory();

      final stagingDir = Directory('${tempDir.path}/WarrantyManager_Staging');
      if (stagingDir.existsSync()) {
        stagingDir.deleteSync(recursive: true);
      }
      stagingDir.createSync();

      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final prefsMap = <String, dynamic>{};
      for (String key in prefs.getKeys()) {
        prefsMap[key] = prefs.get(key);
      }
      final prefsFile = File('${stagingDir.path}/prefs_backup.json');
      await prefsFile.writeAsString(jsonEncode(prefsMap));

      if (docDir.existsSync()) {
        for (var entity in docDir.listSync(recursive: false)) {
          if (entity is File) {
            final fileName = entity.path.split(Platform.pathSeparator).last;
            if (fileName.isNotEmpty) {
              entity.copySync('${stagingDir.path}/$fileName');
            }
          }
        }
      }

      // Pristine photo originals (needed to re-edit photos later) live
      // in a subfolder – include them (flattened), they are restored
      // into the subfolder on import.
      final pristineDir =
          Directory('${docDir.path}/edit_pristine_originals');
      if (pristineDir.existsSync()) {
        for (var entity in pristineDir.listSync(recursive: false)) {
          if (entity is File) {
            entity.copySync(
                '${stagingDir.path}/${entity.path.split(Platform.pathSeparator).last}');
          }
        }
      }

      // Widget configuration (default + instances) lives in the support
      // directory and must be exported explicitly as well.
      try {
        final supportDir = await getApplicationSupportDirectory();
        final widgetConfigFile =
            File('${supportDir.path}/${ReminderWidget.configFileName}');
        if (widgetConfigFile.existsSync()) {
          widgetConfigFile.copySync(
              '${stagingDir.path}/${ReminderWidget.configFileName}');
        }
      } catch (_) {}

      final zipPath = '${tempDir.path}/WarrantyManager_Backup.zip';

      await Isolate.run(() {
        final encoder = ZipFileEncoder();
        encoder.create(zipPath);
        encoder.addDirectorySync(stagingDir, includeDirName: false);
        encoder.closeSync();
      });

      // Optional encryption: the whole ZIP is wrapped with AES-GCM
      // (password-derived key) so a shared backup stays private.
      final Uint8List outBytes;
      final String outName;
      if (password.isNotEmpty) {
        outBytes = await encryptBackupBytes(
            await File(zipPath).readAsBytes(), password);
        outName = 'WarrantyManager_Backup.wmenc';
      } else {
        outBytes = await File(zipPath).readAsBytes();
        outName = 'WarrantyManager_Backup.zip';
      }

      if (!context.mounted) return;
      Navigator.pop(context);

      if (wahl == 'save') {
        final saveResult = await FilePicker.saveFile(
          dialogTitle: getText(lang, 'backup_save_title'),
          fileName: outName,
          bytes: outBytes,
        );

        if (saveResult != null && context.mounted) {
          showOnlySnackBar(context, 
            SnackBar(content: Text(getText(lang, 'export_success'))),
          );
        }
      } else {
        final String sharePath;
        if (password.isNotEmpty) {
          final encryptedFile = File('${tempDir.path}/$outName');
          await encryptedFile.writeAsBytes(outBytes);
          sharePath = encryptedFile.path;
        } else {
          sharePath = zipPath;
        }
        final result = await SharePlus.instance.share(
          ShareParams(
            files: [XFile(sharePath)],
            text: getText(lang, 'backup_share_text'),
          ),
        );

        if (result.status == ShareResultStatus.success && context.mounted) {
          showOnlySnackBar(context, 
            SnackBar(content: Text(getText(lang, 'export_success'))),
          );
        }
      }
    } catch (e) {
      if (context.mounted) {
        Navigator.pop(context);
        showOnlySnackBar(context, 
          SnackBar(
              content: Text(getText(lang, 'export_error')),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  static const List<String> _knownPrefKeys = [
    'gerate_liste',
    'is_first_start',
    'app_language',
    'currency_symbol',
    'sort_order',
    'theme_mode',
    'use_am_pm',
    'accent_color',
    'accent_button_color',
    'accent_saved_colors',
    'accent_unlocked',
    'use_swipe_actions',
    'swipe_right_action',
    'swipe_left_action',
    'auto_add_to_calendar',
    'auto_update_calendar',
    'preferred_calendar_app',
    'default_reminder_minutes',
    'notif_template', // >>> NEW
    'use_ocr',
    'widget_use_app_accent',
    'widget_custom_color',
    'notif_use_app_accent',
    'notif_custom_color',
    'widget_template',
    'widget_separator_mode',
    'widget_separator_custom',
  ];

  Future<void> _importieren(
      BuildContext context, SettingsProvider settings, String lang) async {
    final wahl = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(getText(lang, 'import_data')),
          content: Text(getText(lang, 'import_desc')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(getText(lang, 'cancel')),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(getText(lang, 'import_select_file')),
            ),
          ],
        );
      },
    );

    if (wahl != true) return;

    List<PlatformFile> files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );

    if (files.isNotEmpty && context.mounted) {
      _showLoading(context);
      await Future.delayed(const Duration(milliseconds: 50));

      try {
        final Uint8List pickedBytes = await files.single.readAsBytes();
      final Uint8List bytes;
      if (_isEncryptedBackup(pickedBytes)) {
        if (!context.mounted) return;
        final decryptPassword = await _askDecryptPassword(context, lang);
        if (decryptPassword == null) {
          if (context.mounted) Navigator.pop(context);
          return;
        }
        try {
          bytes = await decryptBackupBytes(pickedBytes, decryptPassword);
        } catch (e) {
          appLogError('Settings.import decrypt', e);
          if (context.mounted) {
            Navigator.pop(context);
            showOnlySnackBar(context,
              SnackBar(
                content: Text(getText(lang, 'backup_decrypt_failed')),
                backgroundColor: Colors.red,
              ),
            );
          }
          return;
        }
      } else {
        bytes = pickedBytes;
      }

        final tempDir = await getTemporaryDirectory();
        final extractPath = Directory('${tempDir.path}/extracted_backup');

        if (extractPath.existsSync()) {
          extractPath.deleteSync(recursive: true);
        }
        extractPath.createSync();

        // Extraction in an isolate: synchronously unpacking a large
        // backup on the UI isolate would freeze the app.
        final extractResult = await Isolate.run(
            () => _extractBackupZip(bytes, extractPath.path));
        final bool zipReadable = extractResult[0] == 1;
        final int unreadableFiles = extractResult[1];

        if (!zipReadable) {
          throw const FormatException('zip not readable');
        }

        final docDir = await getApplicationDocumentsDirectory();
        final prefsFile = File('${extractPath.path}/prefs_backup.json');

        Map<String, dynamic>? prefsMap;
        if (prefsFile.existsSync()) {
          try {
            final decoded = jsonDecode(prefsFile.readAsStringSync());
            if (decoded is Map) {
              prefsMap = Map<String, dynamic>.from(decoded);
            }
          } catch (_) {
            prefsMap = null;
          }
        }

        final bool kompatibel =
            prefsMap != null && prefsMap.keys.any(_knownPrefKeys.contains);

        if (!kompatibel) {
          try {
            extractPath.deleteSync(recursive: true);
          } catch (_) {}
          if (context.mounted) {
            Navigator.pop(context);
            showOnlySnackBar(context, 
              SnackBar(
                content: Text(getText(lang, 'import_error_incompatible')),
                backgroundColor: Colors.red,
                duration: const Duration(seconds: 6),
              ),
            );
          }
          return;
        }

        final Map<String, dynamic> backup = prefsMap;

        int skippedEntries = 0;
        int missingImages = 0;
        bool listUnreadable = false;
        String? neueListeJson;

        if (backup.containsKey('gerate_liste')) {
          try {
            final rawListe = backup['gerate_liste'];
            if (rawListe is! String) throw const FormatException('list');
            final decodedListe = jsonDecode(rawListe);
            if (decodedListe is! List) throw const FormatException('list');

            final List<Map<String, dynamic>> gueltige = [];
            for (final g in decodedListe) {
              final bool gueltig = g is Map &&
                  g.values.every((v) => v is String) &&
                  (g['name']?.toString().trim().isNotEmpty ?? false);

              if (!gueltig) {
                skippedEntries++;
                continue;
              }

              final entry = Map<String, dynamic>.from(g);

String remapDateiname(String p) {
  String fileName = p.trim();
  if (fileName.contains('/')) {
    fileName = fileName.split('/').last;
  }
  if (fileName.contains('\\')) {
    fileName = fileName.split('\\').last;
  }
  if (fileName.isNotEmpty &&
      !File('${extractPath.path}/$fileName').existsSync() &&
      !File('${docDir.path}/$fileName').existsSync()) {
    missingImages++;
  }
  return fileName;
}

for (final field in ['bildPfade', 'kachelPfade']) {
  final pfade = entry[field]?.toString() ?? '';
  if (pfade.isEmpty) continue;

  final teile = pfade.split(',');
  final neuePfade = teile.map((p) {
    final fileName = remapDateiname(p);
    return '${docDir.path}/$fileName';
  }).join(',');

  entry[field] = neuePfade;
}

// Remap cropped photo copies (bildBearbeitungen): both the original
// path (key) and the path of the edited copy (value 'edited') must
// point to files in the new app documents folder.
final rohBearbeitungen = entry['bildBearbeitungen']?.toString() ?? '';
if (rohBearbeitungen.isNotEmpty) {
  try {
    final decodedBearbeitungen = jsonDecode(rohBearbeitungen);
    if (decodedBearbeitungen is Map) {
      final neueBearbeitungen = <String, dynamic>{};
      decodedBearbeitungen.forEach((key, value) {
        final neuerOriginalName = remapDateiname(key.toString());
        if (neuerOriginalName.isEmpty) return;
        final neuerOriginalPfad = '${docDir.path}/$neuerOriginalName';

        if (value is Map) {
          final altEdited = value['edited']?.toString() ?? '';
          String neuerEditedPfad = '';
          if (altEdited.isNotEmpty) {
            final neuerEditedName = remapDateiname(altEdited);
            if (neuerEditedName.isNotEmpty) {
              neuerEditedPfad = '${docDir.path}/$neuerEditedName';
            }
          }
          neueBearbeitungen[neuerOriginalPfad] = {
            'edited': neuerEditedPfad,
            'count': value['count']?.toString() ?? '0',
          };
        }
      });
      entry['bildBearbeitungen'] =
          neueBearbeitungen.isEmpty ? '' : jsonEncode(neueBearbeitungen);
    } else {
      entry['bildBearbeitungen'] = '';
    }
  } catch (_) {
    entry['bildBearbeitungen'] = '';
  }
}

gueltige.add(entry);
            }

            if (gueltige.isEmpty && skippedEntries > 0) {
              listUnreadable = true;
            } else {
              neueListeJson = jsonEncode(gueltige);
            }
          } catch (_) {
            listUnreadable = true;
            neueListeJson = null;
          }
        }

        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        final bool wasUnlocked = prefs.getBool('accent_unlocked') ?? false;
        final String? bisherigeListe = prefs.getString('gerate_liste');
        // Snapshot of the current preferences: if restoring the backup
        // fails halfway (after the clear), roll back instead of
        // leaving the app with empty settings.
        final previousPrefs = <String, Object?>{};
        for (final key in prefs.getKeys()) {
          previousPrefs[key] = prefs.get(key);
        }
        await prefs.clear();

        try {
          for (final key in backup.keys) {
            final value = backup[key];

            if (key == 'gerate_liste') {
              if (neueListeJson != null) {
                await prefs.setString(key, neueListeJson);
              }
            } else {
              if (value is bool) {
                await prefs.setBool(key, value);
              } else if (value is int) {
                await prefs.setInt(key, value);
              } else if (value is double) {
                await prefs.setDouble(key, value);
              } else if (value is String) {
                await prefs.setString(key, value);
              } else if (value is List) {
                await prefs.setStringList(
                    key, value.map((e) => e.toString()).toList());
              }
            }
          }

          if (listUnreadable && bisherigeListe != null) {
            await prefs.setString('gerate_liste', bisherigeListe);
          }
        } catch (e) {
          appLogError('Settings.import restore', e);
          await prefs.clear();
          for (final entry in previousPrefs.entries) {
            final v = entry.value;
            if (v is bool) {
              await prefs.setBool(entry.key, v);
            } else if (v is int) {
              await prefs.setInt(entry.key, v);
            } else if (v is double) {
              await prefs.setDouble(entry.key, v);
            } else if (v is String) {
              await prefs.setString(entry.key, v);
            } else if (v is List<String>) {
              await prefs.setStringList(entry.key, v);
            }
          }
          rethrow;
        }

        final copyFailures = await Isolate.run(() =>
            _copyExtractedBackupFiles(extractPath.path, docDir.path));

        // Write the widget configuration back to the support folder so
        // the widget (default + instances) picks it up immediately.
        try {
          final importedConfig =
              File('${extractPath.path}/${ReminderWidget.configFileName}');
          if (importedConfig.existsSync()) {
            final supportDir = await getApplicationSupportDirectory();
            importedConfig.copySync(
                '${supportDir.path}/${ReminderWidget.configFileName}');
          }
        } catch (_) {}

        if (wasUnlocked) {
          final p = await SharedPreferences.getInstance();
          await p.setBool('accent_unlocked', true);
        }

        try {
          final providers = await CalendarService().getAvailableProviders();
          final importedApp = prefs.getString('preferred_calendar_app');
          final available = providers.any((p) => p.id == importedApp);
          if (!available && importedApp != 'ics' && importedApp != null) {
            if (providers.isNotEmpty) {
              await prefs.setString(
                  'preferred_calendar_app', providers.first.id);
            } else {
              await prefs.setString('preferred_calendar_app', 'ics');
              await prefs.setBool('auto_add_to_calendar', false);
              await prefs.setBool('auto_update_calendar', false);
            }
          }
        } catch (_) {
          await prefs.setString('preferred_calendar_app', 'ics');
          await prefs.setBool('auto_add_to_calendar', false);
          await prefs.setBool('auto_update_calendar', false);
        }

        await settings.loadSettings();
        await ReminderWidget.refreshFromStorage();

        try {
          extractPath.deleteSync(recursive: true);
        } catch (_) {}

        final int fileProblems = unreadableFiles + copyFailures;
        final bool teilweise = listUnreadable ||
            skippedEntries > 0 ||
            missingImages > 0 ||
            fileProblems > 0;

        if (context.mounted) {
          Navigator.pop(context);

          if (teilweise) {
            final meldung = StringBuffer(getText(lang, 'import_partial'));
            if (listUnreadable) {
              meldung.write('\n• ${getText(lang, 'import_partial_list')}');
            } else if (skippedEntries > 0) {
              meldung.write(
                  '\n• ${getText(lang, 'import_partial_entries')}$skippedEntries');
            }
            if (missingImages > 0) {
              meldung.write(
                  '\n• ${getText(lang, 'import_partial_images')}$missingImages');
            }
            if (fileProblems > 0) {
              meldung.write(
                  '\n• ${getText(lang, 'import_partial_files')}$fileProblems');
            }
            showOnlySnackBar(context, 
              SnackBar(
                content: Text(meldung.toString()),
                backgroundColor: Colors.orange.shade800,
                duration: const Duration(seconds: 10),
              ),
            );
          } else {
            showOnlySnackBar(context, 
              SnackBar(content: Text(getText(lang, 'import_success'))),
            );
          }
          widget.onDataImported();
        }
      } catch (e) {
        if (context.mounted) {
          Navigator.pop(context);
          showOnlySnackBar(context, 
            SnackBar(
                content: Text(getText(lang, 'import_error')),
                backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  void _alleDatenLoeschen(
      BuildContext context, SettingsProvider settings, String lang) {
    showDialog(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(getText(lang, 'delete_all_title')),
          content: Text(
            getText(lang, 'delete_all_desc'),
            style: const TextStyle(height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(getText(lang, 'cancel')),
            ),
            TextButton(
              onPressed: () async {
                Navigator.of(dialogContext).pop();

                // Cancel all scheduled notifications and delete the
                // auto-created calendar events, so nothing of the
                // deleted data resurfaces after "delete all".
                await NotificationService().cancelAllNotifications();
                try {
                  final prefsVorher =
                      await SharedPreferences.getInstance();
                  final rawListeVorher =
                      prefsVorher.getString('gerate_liste');
                  if (rawListeVorher != null && rawListeVorher.isNotEmpty) {
                    final decodedVorher = jsonDecode(rawListeVorher);
                    if (decodedVorher is List) {
                      for (final entry in decodedVorher) {
                        if (entry is Map) {
                          final cid =
                              entry['calendarEventId']?.toString();
                          if (cid != null && cid.isNotEmpty) {
                            try {
                              await CalendarService().deleteEvent(
                                eventId: cid,
                                providerId:
                                    settings.preferredCalendarApp,
                              );
                            } catch (_) {}
                          }
                        }
                      }
                    }
                  }
                } catch (e) {
                  appLogError(
                      'Settings.deleteAll calendar cleanup', e);
                }

                await settings.deleteAllData();

                final prefs = await SharedPreferences.getInstance();
                await prefs.remove('gerate_liste');
                await prefs.setBool('is_first_start', true);

                try {
                  final docDir = await getApplicationDocumentsDirectory();
                  if (docDir.existsSync()) {
                    for (var entity in docDir.listSync()) {
                      if (entity is File) {
                        entity.deleteSync();
                      } else if (entity is Directory) {
                        entity.deleteSync(recursive: true);
                      }
                    }
                  }
                } catch (e) {
                  // ignore: empty_catches
                }
                try {
                  final supportDir = await getApplicationSupportDirectory();
                  for (final entity in supportDir.listSync()) {
                    if (entity is File &&
                        entity.path
                            .split(Platform.pathSeparator)
                            .last
                            .startsWith('reminder_widget')) {
                      entity.deleteSync();
                    }
                  }
                } catch (e) {
                  // ignore: empty_catches
                }
                await settings.loadSettings();
                await ReminderWidget.refreshFromStorage();
                if (context.mounted) {
                  widget.onAllDataDeleted();
                }
              },
              child: Text(
                getText(lang, 'delete_all_confirm'),
                style: const TextStyle(
                    color: Colors.redAccent, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );
  }

  void _zeigeImpressum(BuildContext context, String lang) {
    showDialog(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(getText(lang, 'imprint_title')),
          content: SingleChildScrollView(
            child: Text(
              getText(lang, 'imprint_text'),
              style: const TextStyle(height: 1.4),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(getText(lang, 'ok')),
            ),
          ],
        );
      },
    );
  }

  Future<void> _zeigeDatenschutzerklaerung(
      BuildContext context, String lang) async {
    // Without the INTERNET permission, only the connection status can be checked.
    if (await isOnline()) {
      final Uri url = Uri.parse(kPrivacyPolicyUrl);

      try {
        final launched = await launchUrl(
          url,
          mode: LaunchMode.externalApplication,
        );
        if (launched) return;
      } catch (_) {
        // Offline-Fallback
      }
    }

    String assetPath;
    switch (lang) {
      case 'en':
        assetPath = 'assets/DSVG_ENG.txt';
        break;
      case 'fr':
        assetPath = 'assets/DSVG_FR.txt';
        break;
      case 'es':
        assetPath = 'assets/DSVG_ES.txt';
        break;
      case 'de':
      default:
        assetPath = 'assets/DSVG_DE.txt';
        break;
    }

    if (!context.mounted) return;

    showDialog(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(getText(lang, 'privacy_policy_title')),
          content: SizedBox(
            width: double.maxFinite,
            child: FutureBuilder<String>(
              future:
                  DefaultAssetBundle.of(dialogContext).loadString(assetPath),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const SizedBox(
                    height: 100,
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snapshot.hasError) {
                  return Text(getText(lang, 'error_loading_file'));
                }
                return SingleChildScrollView(
                  child: Text(
                    snapshot.data ?? '',
                    style: const TextStyle(fontSize: 13, height: 1.4),
                  ),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(getText(lang, 'ok')),
            ),
          ],
        );
      },
    );
  }

  void _zeigeSortierungsAuswahl(
      BuildContext context, SettingsProvider settings) {
    final lang = settings.languageCode;
    showModalBottomSheet(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(getText(lang, 'sort_a_z')),
                trailing: settings.sortOrder == 'a_z'
                    ? Icon(Icons.check, color: settings.appButtonColor)
                    : null,
                onTap: () {
                  settings.setSortOrder('a_z');
                  Navigator.pop(context);
                },
              ),
              ListTile(
                title: Text(getText(lang, 'sort_z_a')),
                trailing: settings.sortOrder == 'z_a'
                    ? Icon(Icons.check, color: settings.appButtonColor)
                    : null,
                onTap: () {
                  settings.setSortOrder('z_a');
                  Navigator.pop(context);
                },
              ),
              ListTile(
                title: Text(getText(lang, 'sort_newest')),
                trailing: settings.sortOrder == 'newest'
                    ? Icon(Icons.check, color: settings.appButtonColor)
                    : null,
                onTap: () {
                  settings.setSortOrder('newest');
                  Navigator.pop(context);
                },
              ),
              ListTile(
                title: Text(getText(lang, 'sort_oldest')),
                trailing: settings.sortOrder == 'oldest'
                    ? Icon(Icons.check, color: settings.appButtonColor)
                    : null,
                onTap: () {
                  settings.setSortOrder('oldest');
                  Navigator.pop(context);
                },
              ),
              ListTile(
                title: Text(getText(lang, 'sort_expiry')),
                trailing: settings.sortOrder == 'expiry_asc'
                    ? Icon(Icons.check, color: settings.appButtonColor)
                    : null,
                onTap: () {
                  settings.setSortOrder('expiry_asc');
                  Navigator.pop(context);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  String _ocrSettingsSummary(String lang, SettingsProvider settings) {
    if (!OcrModelManager.supportsOcr) {
      return getText(lang, 'ocr_unsupported_device');
    }
    final parts = <String>[
      settings.useOcr
          ? getText(lang, 'ocr_summary_on')
          : getText(lang, 'ocr_summary_off'),
    ];
    if (settings.useOcr) {
      if (settings.spellcheckEnabled) {
        parts.add(settings.spellcheckLanguages.map(languageName).join(', '));
      } else {
        parts.add(getText(lang, 'ocr_summary_spellcheck_off'));
      }
    }
    return parts.join(' · ');
  }

  String _getSortName(String lang, String order) {
    switch (order) {
      case 'z_a':
        return getText(lang, 'sort_z_a');
      case 'newest':
        return getText(lang, 'sort_newest');
      case 'oldest':
        return getText(lang, 'sort_oldest');
      case 'expiry_asc':
        return getText(lang, 'sort_expiry');
      case 'a_z':
      default:
        return getText(lang, 'sort_a_z');
    }
  }

  String _getLanguageName(String code) {
    switch (code) {
      case 'en':
        return 'English';
      case 'fr':
        return 'Français';
      case 'es':
        return 'Español';
      case 'de':
      default:
        return 'Deutsch';
    }
  }
}
