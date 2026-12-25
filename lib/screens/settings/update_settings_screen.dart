import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:garantiemanager/ui/grouped_card.dart';
import 'package:garantiemanager/utils/abi_helper.dart';
import 'package:garantiemanager/utils/app_version.dart';
import 'package:garantiemanager/services/ocr/ocr_model_manager.dart';
import 'package:garantiemanager/services/settings_provider.dart';
import 'package:garantiemanager/services/update_service.dart';
import 'ocr_model_setup.dart';

/// Update settings: check mode, channel (stable/beta) and installation.
class UpdateSettingsScreen extends StatefulWidget {
  const UpdateSettingsScreen({super.key});

  @override
  State<UpdateSettingsScreen> createState() => _UpdateSettingsScreenState();
}

class _UpdateSettingsScreenState extends State<UpdateSettingsScreen> {
  String _currentVersion = '';
  int _currentBuild = 0;
  ProcessAbi _processAbi = ProcessAbi.unknown;
  bool? _nativeOcrAvailable;
  bool _checking = false;
  bool _downloading = false;
  bool _downloadCanceled = false;
  bool _ocrInstalled = false;
  double _progress = 0;

  /// False while the download size is unknown (no content-length) –
  /// then no percentage can be shown.
  bool _progressKnown = false;

  @override
  void initState() {
    super.initState();
    _loadVersion();
    _loadOcrState();
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final code = int.tryParse(info.buildNumber) ?? 0;
      if (mounted) {
        setState(() {
          _currentVersion = displayVersion(info);
          _currentBuild = UpdateService.buildNumberFromVersionCode(code);
          _processAbi = currentProcessAbi;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadOcrState() async {
    final installed = await OcrModelManager.hasBaseModels();
    final native =
        OcrModelManager.supportsOcr ? await OcrModelManager.canRunOcr() : false;
    if (mounted) {
      setState(() {
        _ocrInstalled = installed;
        _nativeOcrAvailable = native;
      });
    }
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
      _showMessage(getText(
          settings.languageCode,
          UpdateService.lastCheckError
              ? 'update_check_failed'
              : 'update_none'));
    }
  }

  Future<void> _openRelease(UpdateInfo? info) async {
    try {
      await launchUrl(Uri.parse(info?.releaseUrl ?? UpdateService.releasePageUrl),
          mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _downloadAndInstall(
      UpdateInfo info, SettingsProvider settings) async {
    final lang = settings.languageCode;
    if (info.apkUrl == null) {
      _showMessage(getText(lang, 'update_no_compatible_apk'));
      return;
    }
    // Confirmation BEFORE every installation (beta additionally shows a warning).
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getText(lang, 'update_confirm_title')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${getText(lang, 'update_current_version')}: $_currentVersion '
                '(${getText(lang, 'build')} $_currentBuild)\n'
                '${getText(lang, 'update_new_version')}: V${info.version}'
                '${info.buildNumber == null ? '' : ' (${getText(lang, 'build')} ${info.buildNumber})'}'),
            const SizedBox(height: 8),
            Text('${getText(lang, 'apk_matching')}: '
                '${info.apkName ?? '-'}'
                '${info.apkSizeLabel.isEmpty ? '' : ' · ${info.apkSizeLabel}'}'),
            if (info.isBeta) ...[
              const SizedBox(height: 8),
              Text(getText(lang, 'update_beta_warning'),
                  style: const TextStyle(color: Colors.orange)),
            ],
            if (info.notes.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(getText(lang, 'update_notes'),
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 180),
                child: SingleChildScrollView(
                  child: Text(info.notes.trim()),
                ),
              ),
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
      _downloadCanceled = false;
      _progress = 0;
      _progressKnown = false;
    });
    final result = await UpdateService.downloadApk(
      info,
      onProgress: (p) {
        if (mounted) {
          setState(() {
            _progress = p;
            _progressKnown = true;
          });
        }
      },
      isCanceled: () => _downloadCanceled,
    );
    if (!mounted) return;
    setState(() => _downloading = false);
    if (!result.isSuccess) {
      _showMessage(_downloadErrorText(lang, result.error));
      return;
    }
    final path = result.path!;

    // Verify the downloaded APK: it must be readable and strictly
    // newer than the installed version (version name first, then build
    // number; split APKs carry ABI offsets in the versionCode).
    final code = await apkVersionCode(path);
    final candidateVersion = await apkVersionName(path);
    if (!mounted) return;
    if (code <= 0 || candidateVersion == null || candidateVersion.isEmpty) {
      _showMessage(getText(lang, 'update_download_failed'));
      return;
    }
    final candidateBuild = UpdateService.buildNumberFromVersionCode(code);
    if (!UpdateService.isNewer(
      candidateVersion,
      _currentVersion,
      latestBuild: candidateBuild,
      currentBuild: _currentBuild,
    )) {
      _showMessage(getText(lang, 'update_download_older'));
      return;
    }

    // Opens the system installer (the user confirms again there).
    try {
      await const MethodChannel('com.warrantymanager.ch2026/install')
          .invokeMethod('installApk', {'path': path});
    } on PlatformException catch (e) {
      if (mounted) {
        _showMessage(getText(
            lang,
            e.code == 'NO_PERMISSION'
                ? 'update_install_permission'
                : 'update_download_failed'));
      }
    } catch (_) {
      if (mounted) _showMessage(getText(lang, 'update_download_failed'));
    }
  }

  String _downloadErrorText(String lang, ApkDownloadError error) {
    switch (error) {
      case ApkDownloadError.noCompatibleAsset:
        return getText(lang, 'update_no_compatible_apk');
      case ApkDownloadError.sizeMismatch:
        return getText(lang, 'update_download_incomplete');
      case ApkDownloadError.checksumMismatch:
        return getText(lang, 'update_download_checksum_failed');
      case ApkDownloadError.checksumUnavailable:
        return getText(lang, 'update_download_checksum_missing');
      case ApkDownloadError.storage:
        return getText(lang, 'update_download_storage_failed');
      case ApkDownloadError.canceled:
        return getText(lang, 'update_download_canceled');
      case ApkDownloadError.http:
      case ApkDownloadError.none:
        return getText(lang, 'update_download_failed');
    }
  }

  String _abiLabel(String lang, ProcessAbi abi) {
    switch (abi) {
      case ProcessAbi.arm64V8a:
        return getText(lang, 'abi_arm64');
      case ProcessAbi.armeabiV7a:
        return getText(lang, 'abi_arm32');
      case ProcessAbi.x86_64:
        return getText(lang, 'abi_x86_64');
      case ProcessAbi.x86:
        return getText(lang, 'abi_x86');
      case ProcessAbi.unknown:
        return getText(lang, 'abi_unknown');
    }
  }

  String _matchingApkName(UpdateInfo? update) {
    if (update?.apkName != null) return update!.apkName!;
    final abiName = _processAbi.apkAssetName;
    if (abiName != null) return abiName;
    if (_processAbi.isArm64) return 'app-release.apk';
    return '-';
  }

  String _ocrStatusText(String lang) {
    if (kIsWeb) {
      return '${getText(lang, 'ocr_status_unsupported')} '
          '(${getText(lang, 'ocr_reason_web')})';
    }
    if (!OcrModelManager.supportsOcr) {
      if (_processAbi != ProcessAbi.unknown) {
        return '${getText(lang, 'ocr_status_unsupported')} '
            '(${getText(lang, 'ocr_reason_abi')}: '
            '${_abiLabel(lang, _processAbi)})';
      }
      return '${getText(lang, 'ocr_status_unsupported')} '
          '(${getText(lang, 'ocr_reason_platform')})';
    }
    if (_nativeOcrAvailable == null) return getText(lang, 'loading');
    if (_nativeOcrAvailable == false) {
      return '${getText(lang, 'ocr_status_unsupported')} '
          '(${getText(lang, 'ocr_reason_libs')})';
    }
    return getText(lang, 'ocr_status_supported');
  }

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
                        subtitle: DropdownButton<String>(
                          value: settings.updateCheckMode,
                          isExpanded: true,
                          underline: const SizedBox(),
                          items: [
                            DropdownMenuItem(
                                value: 'auto',
                                child: Text(getText(lang, 'update_mode_auto'),
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 14))),
                            DropdownMenuItem(
                                value: 'browser',
                                child: Text(
                                    getText(lang, 'update_mode_browser'),
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 14))),
                            DropdownMenuItem(
                                value: 'off',
                                child: Text(getText(lang, 'update_mode_off'),
                                    overflow: TextOverflow.ellipsis,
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
                        subtitle: DropdownButton<String>(
                          value: settings.updateChannel,
                          isExpanded: true,
                          underline: const SizedBox(),
                          items: [
                            DropdownMenuItem(
                                value: 'stable',
                                child: Text(
                                    getText(lang, 'update_channel_stable'),
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 14))),
                            DropdownMenuItem(
                                value: 'beta',
                                child: Text(
                                    getText(lang, 'update_channel_beta'),
                                    overflow: TextOverflow.ellipsis,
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
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(getText(lang, 'update_scope_desc'),
                                  style: const TextStyle(fontSize: 12)),
                              DropdownButton<String>(
                                value: scopeValid,
                                isExpanded: true,
                                underline: const SizedBox(),
                                items: [
                                  DropdownMenuItem(
                                      value: 'all',
                                      child: Text(
                                          getText(lang, 'update_scope_all'),
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 14))),
                                  DropdownMenuItem(
                                      value: 'app',
                                      child: Text(
                                          getText(lang, 'update_scope_app'),
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontSize: 14))),
                                  if (_ocrInstalled)
                                    DropdownMenuItem(
                                        value: 'ocr',
                                        child: Text(
                                            getText(lang, 'update_scope_ocr'),
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontSize: 14))),
                                ],
                                onChanged: (val) {
                                  if (val != null) {
                                    settings.setUpdateScope(val);
                                  }
                                },
                              ),
                            ],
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
                  GroupedCard(
                    items: [
                      GroupedCardItem(
                        leading: Icon(Icons.phone_android,
                            color: settings.appButtonColor),
                        title: Text(getText(lang, 'abi_device')),
                        trailing: Text(
                          _abiLabel(lang, _processAbi),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        dividerAbove: false,
                      ),
                      GroupedCardItem(
                        leading: const Icon(Icons.archive_outlined,
                            color: Colors.blueGrey),
                        title: Text(getText(lang, 'apk_matching')),
                        subtitle: Text(
                          '${_matchingApkName(update)}'
                          '${update == null || update.apkSizeLabel.isEmpty ? '' : ' · ${update.apkSizeLabel}'}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      GroupedCardItem(
                        leading: const Icon(Icons.document_scanner,
                            color: Colors.indigo),
                        title: Text(getText(lang, 'ocr_device_status')),
                        subtitle: Text(
                          _ocrStatusText(lang),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                  if (_processAbi == ProcessAbi.unknown) ...[
                    const SizedBox(height: 8),
                    Text(
                      getText(lang, 'abi_unknown_hint'),
                      style: const TextStyle(fontSize: 12, color: Colors.orange),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      getText(lang, 'abi_unknown_explain'),
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => _openRelease(update),
                        icon: const Icon(Icons.open_in_browser, size: 16),
                        label: Text(getText(lang, 'update_open_browser')),
                      ),
                    ),
                  ],
                  if (showAppUpdates) ...[
                    const SizedBox(height: 12),
                    GroupedCard(
                      items: [
                        GroupedCardItem(
                          leading: Icon(Icons.smartphone,
                              color: settings.appButtonColor),
                          title: Text(getText(lang, 'update_current_version')),
                          trailing: Text(
                              '$_currentVersion · '
                              '${getText(lang, 'build')} $_currentBuild',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold)),
                          dividerAbove: false,
                        ),
                        if (update != null)
                          GroupedCardItem(
                            leading: const Icon(Icons.new_releases,
                                color: Colors.green),
                            title: Text(getText(lang, 'update_new_version')),
                            trailing: Text(
                                'V${update.version}'
                                '${update.buildNumber == null ? '' : ' · ${getText(lang, 'build')} ${update.buildNumber}'}',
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
                    if (update != null) ...[
                      const SizedBox(height: 12),
                      if (update.apkUrl == null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            getText(lang, 'update_no_compatible_apk'),
                            style: const TextStyle(
                                fontSize: 12, color: Colors.orange),
                          ),
                        ),
                      if (settings.updateCheckMode == 'auto' &&
                          update.apkUrl != null)
                        ElevatedButton.icon(
                          onPressed: _downloading
                              ? null
                              : () => _downloadAndInstall(update, settings),
                          icon: const Icon(Icons.download),
                          label: Text(_downloading
                              ? (_progressKnown
                                  ? '${getText(lang, 'update_downloading')} '
                                      '${(_progress * 100).round()} %'
                                  : getText(lang, 'update_downloading'))
                              : '${getText(lang, 'update_download_install')}'
                                  '${update.apkSizeLabel.isEmpty ? '' : ' (${update.apkSizeLabel})'}'),
                        ),
                      if (_downloading)
                        TextButton(
                          onPressed: () =>
                              setState(() => _downloadCanceled = true),
                          child: Text(getText(lang, 'cancel')),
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
                  ],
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
