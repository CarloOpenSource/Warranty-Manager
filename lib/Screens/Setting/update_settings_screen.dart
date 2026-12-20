import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../Services/Helpers/grouped_card.dart';
import '../../Services/Helpers/app_version.dart';
import '../../Services/OCR/ocr_model_manager.dart';
import '../../Services/settings_provider.dart';
import '../../Services/update_service.dart';
import 'ocr_model_setup.dart';

/// Update-Einstellungen: Prüf-Modus, Kanal (stabil/Beta) und Installation.
class UpdateSettingsScreen extends StatefulWidget {
  const UpdateSettingsScreen({super.key});

  @override
  State<UpdateSettingsScreen> createState() => _UpdateSettingsScreenState();
}

class _UpdateSettingsScreenState extends State<UpdateSettingsScreen> {
  String _currentVersion = '';
  bool _checking = false;
  bool _downloading = false;
  bool _ocrInstalled = false;
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    _loadVersion();
    _loadOcrState();
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) setState(() => _currentVersion = displayVersion(info));
    } catch (_) {}
  }

  Future<void> _loadOcrState() async {
    final installed = await OcrModelManager.hasBaseModels();
    if (mounted) setState(() => _ocrInstalled = installed);
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _check(SettingsProvider settings) async {
    setState(() => _checking = true);
    final result = await UpdateService.check(
        includeBeta: settings.updateChannel == 'beta');
    if (!mounted) return;
    setState(() => _checking = false);
    if (result == null) {
      _showMessage(getText(settings.languageCode, 'update_none'));
    }
  }

  Future<void> _openRelease(UpdateInfo info) async {
    try {
      await launchUrl(Uri.parse(info.releaseUrl),
          mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _downloadAndInstall(
      UpdateInfo info, SettingsProvider settings) async {
    final lang = settings.languageCode;
    // Bestätigung VOR jeder Installation (Beta zusätzlich mit Warnung).
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getText(lang, 'update_confirm_title')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${getText(lang, 'update_current_version')}: $_currentVersion\n'
                '${getText(lang, 'update_new_version')}: V${info.version}'),
            if (info.isBeta) ...[
              const SizedBox(height: 8),
              Text(getText(lang, 'update_beta_warning'),
                  style: const TextStyle(color: Colors.orange)),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(getText(lang, 'cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(getText(lang, 'ok')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _downloading = true;
      _progress = 0;
    });
    final path = await UpdateService.downloadApk(info, onProgress: (p) {
      if (mounted) setState(() => _progress = p);
    });
    if (!mounted) return;
    setState(() => _downloading = false);
    if (path == null) {
      _showMessage(getText(lang, 'update_download_failed'));
      return;
    }
    // Öffnet den System-Installer (Nutzer bestätigt dort erneut).
    try {
      await const MethodChannel('com.warrantymanager.ch2026/install')
          .invokeMethod('installApk', {'path': path});
    } catch (_) {
      if (mounted) _showMessage(getText(lang, 'update_download_failed'));
    }
  }

  /// Prüft das OCR-Manifest und lädt Updates für installierte Pakete.
  Future<void> _updateOcrModels(SettingsProvider settings) async {
    final lang = settings.languageCode;
    final manifest = await OcrModelManager.fetchManifest(forceRefresh: true);
    if (!mounted) return;
    if (manifest == null || manifest.packages.isEmpty) {
      _showMessage(getText(lang, 'ocr_models_unavailable'));
      return;
    }
    final updates = await OcrModelManager.availableUpdates();
    if (!mounted) return;
    if (updates.isEmpty) {
      _showMessage(getText(lang, 'ocr_models_up_to_date'));
      await _loadOcrState();
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getText(lang, 'ocr_models_update_title')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(getText(lang, 'ocr_models_update_desc')),
            const SizedBox(height: 8),
            for (final p in updates)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text('• ${p.name} (${p.sizeLabel})',
                    style: const TextStyle(fontSize: 13)),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(getText(lang, 'cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(getText(lang, 'download')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await downloadOcrPackages(context, settings, updates);
    await _loadOcrState();
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    final lang = settings.languageCode;
    final update = UpdateService.latest;

    final showAppUpdates = settings.updateScope != 'ocr';
    final showOcrUpdates = settings.updateScope != 'app';
    final scopeValid = _ocrInstalled || settings.updateScope != 'ocr'
        ? settings.updateScope
        : 'all';

    return Scaffold(
      appBar: AppBar(title: Text(getText(lang, 'updates'))),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GroupedCard(
                    items: [
                      GroupedCardItem(
                        leading: Icon(Icons.system_update,
                            color: settings.appButtonColor),
                        title: Text(getText(lang, 'update_check_mode')),
                        trailing: DropdownButton<String>(
                          value: settings.updateCheckMode,
                          underline: const SizedBox(),
                          items: [
                            DropdownMenuItem(
                                value: 'auto',
                                child: Text(getText(lang, 'update_mode_auto'),
                                    style: const TextStyle(fontSize: 14))),
                            DropdownMenuItem(
                                value: 'browser',
                                child: Text(
                                    getText(lang, 'update_mode_browser'),
                                    style: const TextStyle(fontSize: 14))),
                            DropdownMenuItem(
                                value: 'off',
                                child: Text(getText(lang, 'update_mode_off'),
                                    style: const TextStyle(fontSize: 14))),
                          ],
                          onChanged: (val) {
                            if (val != null) settings.setUpdateCheckMode(val);
                          },
                        ),
                        dividerAbove: false,
                      ),
                      GroupedCardItem(
                        leading: Icon(Icons.science_outlined,
                            color: Colors.purple),
                        title: Text(getText(lang, 'update_channel')),
                        trailing: DropdownButton<String>(
                          value: settings.updateChannel,
                          underline: const SizedBox(),
                          items: [
                            DropdownMenuItem(
                                value: 'stable',
                                child: Text(
                                    getText(lang, 'update_channel_stable'),
                                    style: const TextStyle(fontSize: 14))),
                            DropdownMenuItem(
                                value: 'beta',
                                child: Text(
                                    getText(lang, 'update_channel_beta'),
                                    style: const TextStyle(fontSize: 14))),
                          ],
                          onChanged: (val) {
                            if (val != null) settings.setUpdateChannel(val);
                          },
                        ),
                      ),
                      if (OcrModelManager.supportsOcr)
                        GroupedCardItem(
                          leading: Icon(Icons.tune, color: Colors.teal),
                          title: Text(getText(lang, 'update_scope')),
                          subtitle: Text(getText(lang, 'update_scope_desc'),
                              style: const TextStyle(fontSize: 12)),
                          trailing: DropdownButton<String>(
                            value: scopeValid,
                            underline: const SizedBox(),
                            items: [
                              DropdownMenuItem(
                                  value: 'all',
                                  child: Text(
                                      getText(lang, 'update_scope_all'),
                                      style: const TextStyle(fontSize: 14))),
                              DropdownMenuItem(
                                  value: 'app',
                                  child: Text(
                                      getText(lang, 'update_scope_app'),
                                      style: const TextStyle(fontSize: 14))),
                              if (_ocrInstalled)
                                DropdownMenuItem(
                                    value: 'ocr',
                                    child: Text(
                                        getText(lang, 'update_scope_ocr'),
                                        style: const TextStyle(fontSize: 14))),
                            ],
                            onChanged: (val) {
                              if (val != null) settings.setUpdateScope(val);
                            },
                          ),
                        ),
                    ],
                  ),
                  if (settings.updateChannel == 'beta')
                    Padding(
                      padding: const EdgeInsets.only(top: 8, left: 4),
                      child: Text(
                        getText(lang, 'update_beta_warning'),
                        style:
                            const TextStyle(fontSize: 12, color: Colors.orange),
                      ),
                    ),
                  const SizedBox(height: 12),
                  if (showAppUpdates)
                    GroupedCard(
                      items: [
                        GroupedCardItem(
                          leading: Icon(Icons.smartphone,
                              color: settings.appButtonColor),
                          title: Text(getText(lang, 'update_current_version')),
                          trailing: Text(_currentVersion,
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)),
                          dividerAbove: false,
                        ),
                        if (update != null)
                          GroupedCardItem(
                            leading: const Icon(Icons.new_releases,
                                color: Colors.green),
                            title: Text(getText(lang, 'update_new_version')),
                            trailing: Text('V${update.version}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.green)),
                          ),
                        GroupedCardItem(
                          leading: Icon(Icons.refresh,
                              color: settings.appButtonColor),
                          title: Text(getText(lang, 'update_check_now')),
                          trailing: _checking
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2))
                              : null,
                          onTap: _checking ? null : () => _check(settings),
                        ),
                      ],
                    ),
                  if (showAppUpdates && update != null) ...[
                    const SizedBox(height: 12),
                    if (settings.updateCheckMode == 'auto' &&
                        update.apkUrl != null)
                      ElevatedButton.icon(
                        onPressed: _downloading
                            ? null
                            : () => _downloadAndInstall(update, settings),
                        icon: const Icon(Icons.download),
                        label: Text(_downloading
                            ? '${getText(lang, 'update_downloading')} '
                                '${(_progress * 100).round()} %'
                            : getText(lang, 'update_download_install')),
                      ),
                    if (settings.updateCheckMode == 'auto' &&
                        update.apkUrl != null)
                      const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => _openRelease(update),
                      icon: const Icon(Icons.open_in_browser),
                      label: Text(getText(lang, 'update_open_browser')),
                    ),
                  ],
                  // ── OCR-Modelle ────────────────────────────────────
                  if (showOcrUpdates && OcrModelManager.supportsOcr) ...[
                    const SizedBox(height: 12),
                    GroupedCard(
                      items: [
                        GroupedCardItem(
                          leading: const Icon(Icons.sd_storage,
                              color: Colors.indigo),
                          title: Text(getText(lang, 'ocr_models_title')),
                          subtitle: Text(
                            _ocrInstalled
                                ? getText(lang, 'update_ocr_installed_desc')
                                : getText(lang, 'update_ocr_none_installed'),
                            style: const TextStyle(fontSize: 12),
                          ),
                          trailing: _ocrInstalled
                              ? IconButton(
                                  tooltip: getText(
                                      lang, 'ocr_models_check_updates'),
                                  icon: Icon(Icons.system_update,
                                      color: settings.appButtonColor),
                                  onPressed: () =>
                                      _updateOcrModels(settings),
                                )
                              : null,
                          onTap: _ocrInstalled
                              ? null
                              : () async {
                                  await showOcrModelSetup(context, settings);
                                  await _loadOcrState();
                                },
                          dividerAbove: false,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
