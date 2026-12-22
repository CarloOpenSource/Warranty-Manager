import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:garantiemanager/ui/grouped_card.dart';
import 'package:garantiemanager/services/ocr/ocr_model_manager.dart';
import 'package:garantiemanager/services/settings_provider.dart';
import 'ocr_model_setup.dart';

/// Manages the downloaded OCR models (install, delete).
class OcrModelsScreen extends StatefulWidget {
  const OcrModelsScreen({super.key});

  @override
  State<OcrModelsScreen> createState() => _OcrModelsScreenState();
}

class _OcrModelsScreenState extends State<OcrModelsScreen> {
  OcrModelManifest? _manifest;
  final Map<String, bool> _installed = {};
  final Map<String, bool> _needsUpdate = {};
  final Map<String, int> _sizes = {};
  final Map<String, String?> _versions = {};
  int _totalSize = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final manifest = await OcrModelManager.fetchManifest(forceRefresh: true) ??
        await OcrModelManager.fetchManifest();
    final installed = <String, bool>{};
    final updates = <String, bool>{};
    final sizes = <String, int>{};
    final versions = <String, String?>{};
    if (manifest != null) {
      for (final p in manifest.packages) {
        installed[p.id] = await OcrModelManager.isPackageInstalled(p);
        updates[p.id] = installed[p.id]! &&
            await OcrModelManager.needsUpdate(p);
        sizes[p.id] = await OcrModelManager.installedSize(p);
        versions[p.id] = await OcrModelManager.installedVersion(p);
      }
    }
    final total = await OcrModelManager.totalInstalledSize();
    if (!mounted) return;
    setState(() {
      _manifest = manifest;
      _totalSize = total;
      _installed
        ..clear()
        ..addAll(installed);
      _needsUpdate
        ..clear()
        ..addAll(updates);
      _sizes
        ..clear()
        ..addAll(sizes);
      _versions
        ..clear()
        ..addAll(versions);
    });
  }

  String _sizeLabel(int bytes) =>
      '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

  Future<void> _install(OcrModelPackage p, SettingsProvider settings) async {
    if (_busy) return;
    setState(() => _busy = true);
    if (!mounted) return;
    await downloadOcrPackageWithDependencies(
        context, settings, p, _manifest);
    if (!mounted) return;
    setState(() => _busy = false);
    await _load();
  }

  Future<void> _delete(OcrModelPackage p, SettingsProvider settings) async {
    if (_busy) return;
    final lang = settings.languageCode;
    final manifest = _manifest;
    final dependents = manifest?.packages
            .where((other) =>
                other.requires == p.id && _installed[other.id] == true)
            .map((other) => other.name)
            .toList() ??
        const <String>[];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getText(lang, 'ocr_delete_model')),
        content: Text([
          getText(lang, 'ocr_delete_model_text'),
          p.name,
          if (dependents.isNotEmpty)
            '${getText(lang, 'ocr_delete_dependent')} ${dependents.join(', ')}',
        ].join('\n')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(getText(lang, 'cancel')),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(getText(lang, 'delete'),
                style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    await OcrModelManager.deletePackage(p);
    if (!mounted) return;
    setState(() => _busy = false);
    await _load();
  }

  Future<void> _checkAndRepair(
      OcrModelPackage p, SettingsProvider settings) async {
    if (_busy) return;
    final lang = settings.languageCode;
    setState(() => _busy = true);
    final broken = await OcrModelManager.brokenFiles(p);
    final needsUpdate = await OcrModelManager.needsUpdate(p);
    if (!mounted) return;
    setState(() => _busy = false);
    if (broken.isEmpty && !needsUpdate) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
            SnackBar(content: Text(getText(lang, 'ocr_model_check_ok'))));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(getText(lang, 'ocr_model_repair_title')),
        content: Text(broken.isNotEmpty
            ? getText(lang, 'ocr_model_repair_text')
            : getText(lang, 'ocr_model_update_text')),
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
    if (ok != true || !mounted) return;
    await OcrModelManager.deleteFiles(p, broken);
    if (!mounted) return;
    await _install(p, settings);
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    final lang = settings.languageCode;
    final manifest = _manifest;

    return Scaffold(
      appBar: AppBar(title: Text(getText(lang, 'ocr_models_title'))),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: manifest == null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(getText(lang, 'ocr_models_unavailable'),
                          textAlign: TextAlign.center),
                    )
                  : Column(
                      children: [
                        GroupedCard(
                          items: [
                            for (var i = 0; i < manifest.packages.length; i++)
                              _buildItem(manifest.packages[i], settings,
                                  first: i == 0),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '${getText(lang, 'ocr_models_storage_used')}: '
                          '${_sizeLabel(_totalSize)}',
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          getText(lang, 'ocr_models_manage_desc'),
                          style: const TextStyle(
                              fontSize: 12, color: Colors.grey),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  GroupedCardItem _buildItem(OcrModelPackage p, SettingsProvider settings,
      {required bool first}) {
    final lang = settings.languageCode;
    final installed = _installed[p.id] == true;
    final needsUpdate = _needsUpdate[p.id] == true;
    final size = installed ? _sizes[p.id] ?? 0 : p.totalSize;
    final version = _versions[p.id] ?? p.version;
    final status = !installed
        ? getText(lang, 'ocr_model_not_installed')
        : needsUpdate
            ? getText(lang, 'ocr_model_update_available')
            : getText(lang, 'ocr_model_installed');

    return GroupedCardItem(
      leading: Icon(
        installed ? Icons.check_circle : Icons.cloud_download,
        color: installed
            ? (needsUpdate ? Colors.orange : Colors.green)
            : Colors.grey,
      ),
      title: Text(p.name),
      subtitle: Text(
        'v$version · ${_sizeLabel(size)} · $status',
        style: const TextStyle(fontSize: 12),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (installed)
            IconButton(
              tooltip: getText(lang, 'ocr_model_repair'),
              icon: Icon(
                needsUpdate ? Icons.system_update : Icons.build_circle_outlined,
                color: needsUpdate ? Colors.orange : settings.appButtonColor,
              ),
              onPressed: _busy ? null : () => _checkAndRepair(p, settings),
            ),
          IconButton(
            icon: Icon(installed
                ? Icons.delete_outline
                : Icons.download),
            color: installed ? Colors.redAccent : settings.appButtonColor,
            onPressed: _busy
                ? null
                : () => installed
                    ? _delete(p, settings)
                    : _install(p, settings),
          ),
        ],
      ),
      dividerAbove: !first,
    );
  }
}
