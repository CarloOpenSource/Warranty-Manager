import 'package:flutter/material.dart';

import '../../Services/OCR/ocr_model_manager.dart';
import '../../Services/settings_provider.dart';

/// Fragt beim ersten Start, ob Offline-OCR eingerichtet werden soll.
///
/// Speichert die Entscheidung dauerhaft in [SettingsProvider]:
///  • „Ja" + erfolgreicher Download → OCR an, Einrichtung abgeschlossen
///  • „Nein" → OCR aus, Einrichtung abgeschlossen
///  • „Später" → OCR aus, Einrichtung abgeschlossen (nachträglich über die
///    Einstellungen installierbar – der Dialog erscheint nicht erneut)
///
/// Auf Geräten ohne arm64-Unterstützung wird nur „Ohne OCR verwenden"
/// angeboten.
Future<bool> showOcrFirstStartPrompt(
  BuildContext context,
  SettingsProvider settings,
) async {
  final lang = settings.languageCode;

  if (!OcrModelManager.supportsOcr) {
    await _showUnsupportedDialog(context, lang);
    await settings.setUseOcr(false);
    await settings.setOcrSetupDone(true);
    return false;
  }

  final choice = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text(getText(lang, 'ocr_setup_title')),
      content: Text(getText(lang, 'ocr_setup_explain')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, 'later'),
          child: Text(getText(lang, 'ocr_setup_later')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, 'no'),
          child: Text(getText(lang, 'ocr_setup_no')),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, 'yes'),
          child: Text(getText(lang, 'ocr_setup_yes')),
        ),
      ],
    ),
  );

  if (choice == 'yes') {
    if (!context.mounted) return false;
    // ABI passt, aber fehlen die nativen Bibliotheken in dieser APK?
    if (!await OcrModelManager.canRunOcr()) {
      if (!context.mounted) return false;
      await _showUnsupportedDialog(context, lang);
      await settings.setUseOcr(false);
      await settings.setOcrSetupDone(true);
      return false;
    }
    if (!context.mounted) return false;
    OcrModelManifest? manifest =
        await OcrModelManager.fetchManifest(forceRefresh: true) ??
            await OcrModelManager.fetchManifest();
    while (manifest == null || manifest.packages.isEmpty) {
      if (!context.mounted) return false;
      final action = await _showOfflineHint(context, settings);
      if (action != 'retry') {
        await settings.setUseOcr(false);
        return false;
      }
      manifest = await OcrModelManager.fetchManifest(forceRefresh: true);
    }
    if (!context.mounted) return false;
    final ok = await showOcrModelSetup(context, settings, firstStart: true);
    if (ok) {
      await settings.setUseOcr(true);
      await settings.setOcrSetupDone(true);
      return true;
    }
    // Download abgebrochen/fehlgeschlagen: OCR bleibt aus und die Frage
    // erscheint beim nächsten Start erneut.
    await settings.setUseOcr(false);
    return false;
  }

  if (choice == 'later') {
    // Noch keine Entscheidung: OCR aus, beim nächsten Start erneut fragen.
    await settings.setUseOcr(false);
    return false;
  }
  await settings.setUseOcr(false);
  await settings.setOcrSetupDone(true);
  return false;
}

Future<void> _showUnsupportedDialog(BuildContext context, String lang) async {
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text(getText(lang, 'ocr_setup_unsupported_title')),
      content: Text(getText(lang, 'ocr_setup_unsupported_desc')),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(getText(lang, 'ocr_setup_use_without')),
        ),
      ],
    ),
  );
}

/// Hinweis ohne Internet. Rückgabe: 'retry' oder 'later'.
Future<String> _showOfflineHint(
  BuildContext context,
  SettingsProvider settings,
) async {
  final lang = settings.languageCode;
  final result = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      title: Text(getText(lang, 'ocr_download_failed')),
      content: Text(getText(lang, 'ocr_setup_offline')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, 'later'),
          child: Text(getText(lang, 'ocr_setup_later')),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, 'retry'),
          child: Text(getText(lang, 'retry')),
        ),
      ],
    ),
  );
  return result ?? 'later';
}

/// Zeigt die Paketauswahl und lädt OCR-Modelle herunter.
/// Gibt true zurück, wenn am Ende mindestens das Basispaket installiert ist.
Future<bool> showOcrModelSetup(
  BuildContext context,
  SettingsProvider settings, {
  bool firstStart = false,
}) async {
  final lang = settings.languageCode;
  final manifest = await OcrModelManager.fetchManifest(forceRefresh: true) ??
      await OcrModelManager.fetchManifest();
  if (!context.mounted) return false;
  if (manifest == null || manifest.packages.isEmpty) {
    _message(context, getText(lang, 'ocr_models_unavailable'));
    return false;
  }

  final installed = <String, bool>{};
  for (final p in manifest.packages) {
    installed[p.id] = await OcrModelManager.isPackageInstalled(p);
  }
  if (!context.mounted) return false;

  var selectedId = OcrModelManager.basePackageId;
  final chosen = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(
            getText(lang, firstStart ? 'ocr_setup_title' : 'ocr_models_title')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(getText(lang, 'ocr_setup_explain'),
                  style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 12),
              for (final p in manifest.packages)
                RadioListTile<String>(
                  value: p.id,
                  // ignore: deprecated_member_use
                  groupValue: selectedId,
                  // ignore: deprecated_member_use
                  onChanged: (v) => setState(() => selectedId = v ?? p.id),
                  title: Text(p.name, style: const TextStyle(fontSize: 14)),
                  subtitle: Text(
                    [
                      p.languages.join(', '),
                      p.sizeLabel,
                      if (installed[p.id] == true)
                        getText(lang, 'ocr_model_installed'),
                      if (p.requires != null && installed[p.requires] != true)
                        getText(lang, 'ocr_model_required'),
                    ].join(' · '),
                    style: const TextStyle(fontSize: 12),
                  ),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(getText(lang, 'cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, selectedId),
            child: Text(getText(lang, 'download')),
          ),
        ],
      ),
    ),
  );
  if (chosen == null || !context.mounted) {
    return OcrModelManager.hasBaseModels();
  }

  final package = manifest.packageById(chosen);
  if (package == null) return OcrModelManager.hasBaseModels();

  if (!context.mounted) return false;
  final ok = await downloadOcrPackageWithDependencies(
      context, settings, package, manifest);
  final base = await OcrModelManager.hasBaseModels();
  if (ok && base && firstStart) {
    await settings.setUseOcr(true);
  }
  return base;
}

/// Lädt ein Paket – ein benötigtes Basis-Paket wird vorher als **eigener**
/// Download mit eigenem Ladescreen installiert (getrennte Fortschritte).
Future<bool> downloadOcrPackageWithDependencies(
  BuildContext context,
  SettingsProvider settings,
  OcrModelPackage package,
  OcrModelManifest? manifest,
) async {
  if (package.requires != null) {
    final required = manifest?.packageById(package.requires!);
    if (required != null &&
        !await OcrModelManager.isPackageInstalled(required)) {
      if (!context.mounted) return false;
      final okBase = await downloadOcrPackages(context, settings, [required]);
      if (!okBase || !context.mounted) return false;
    }
  }
  if (!context.mounted) return false;
  return downloadOcrPackages(context, settings, [package]);
}

/// Lädt mehrere Pakete nacheinander mit Fortschritts-Dialog.
/// Abbrechbar und wiederholbar.
Future<bool> downloadOcrPackages(
  BuildContext context,
  SettingsProvider settings,
  List<OcrModelPackage> packages,
) async {
  if (packages.isEmpty) return true;
  final lang = settings.languageCode;

  final outcome = await showDialog<_DownloadOutcome>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _OcrDownloadDialog(
      packages: packages,
      lang: lang,
    ),
  );
  if (outcome == null) return false;
  if (outcome.success) return true;
  if (outcome.canceled) {
    if (context.mounted) {
      _message(context, getText(lang, 'ocr_download_canceled'));
    }
    return false;
  }

  if (!context.mounted) return false;
  final retry = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(getText(lang, 'ocr_download_failed')),
      content: Text(ocrErrorMessage(lang, outcome.error)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(getText(lang, 'cancel')),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(getText(lang, 'ocr_download_retry')),
        ),
      ],
    ),
  );
  if (retry == true && context.mounted) {
    return downloadOcrPackages(context, settings, packages);
  }
  return false;
}

String ocrErrorMessage(String lang, Object? error) {
  if (error is OcrNoInternetException) {
    return getText(lang, 'ocr_download_no_internet');
  }
  if (error is OcrChecksumException) {
    return getText(lang, 'ocr_download_checksum_failed');
  }
  if (error is OcrIncompleteException) {
    return getText(lang, 'ocr_download_incomplete');
  }
  if (error is OcrStorageException) {
    return getText(lang, 'ocr_download_storage_failed');
  }
  if (error is OcrHttpException) {
    return '${getText(lang, 'ocr_download_failed')} (HTTP ${error.statusCode})';
  }
  return getText(lang, 'ocr_download_failed');
}

/// Hinweis, wenn beim Scannen ein Modell fehlt. Gibt true zurück, wenn
/// anschließend ein Basismodell installiert wurde.
Future<bool> showOcrModelsMissingPrompt(
  BuildContext context,
  SettingsProvider settings,
) async {
  final lang = settings.languageCode;
  if (!OcrModelManager.supportsOcr) {
    _message(context, getText(lang, 'ocr_unsupported_device'));
    return false;
  }
  final install = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(getText(lang, 'ocr_model_missing_title')),
      content: Text(getText(lang, 'ocr_model_missing_text')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(getText(lang, 'cancel')),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(getText(lang, 'ocr_model_missing_install')),
        ),
      ],
    ),
  );
  if (install != true || !context.mounted) return false;
  return showOcrModelSetup(context, settings);
}

class _OcrDownloadDialog extends StatefulWidget {
  final List<OcrModelPackage> packages;
  final String lang;

  const _OcrDownloadDialog({required this.packages, required this.lang});

  @override
  State<_OcrDownloadDialog> createState() => _OcrDownloadDialogState();
}

class _OcrDownloadDialogState extends State<_OcrDownloadDialog> {
  double _progress = 0;
  int _index = 0;
  bool _canceled = false;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final total = widget.packages.length;
    try {
      for (var i = 0; i < total; i++) {
        if (_canceled) throw const OcrDownloadCanceled();
        if (mounted) setState(() => _index = i);
        await OcrModelManager.updatePackage(
          widget.packages[i],
          onProgress: (p) {
            if (mounted) {
              setState(() => _progress = (i + p) / total);
            }
          },
          isCanceled: () => _canceled,
        );
        // Nie stillschweigend „fertig": alle Dateien müssen vorhanden sein.
        if (!await OcrModelManager.isPackageInstalled(widget.packages[i])) {
          throw const OcrIncompleteException();
        }
      }
      _finish(const _DownloadOutcome.success());
    } on OcrDownloadCanceled {
      _finish(const _DownloadOutcome.canceled());
    } catch (e) {
      _finish(_DownloadOutcome.error(e));
    }
  }

  void _finish(_DownloadOutcome outcome) {
    if (!mounted || _finished) return;
    _finished = true;
    Navigator.of(context).pop(outcome);
  }

  @override
  Widget build(BuildContext context) {
    var index = _index;
    if (index < 0) index = 0;
    if (index >= widget.packages.length) index = widget.packages.length - 1;
    final package = widget.packages[index];
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(getText(widget.lang, 'ocr_download_title')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.packages.length > 1
                  ? '${package.name} (${index + 1}/${widget.packages.length})'
                  : package.name,
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _progress),
            const SizedBox(height: 6),
            Text(
              '${(_progress * 100).round()} % · ${package.sizeLabel}',
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed:
                _canceled ? null : () => setState(() => _canceled = true),
            child: Text(getText(widget.lang, 'cancel')),
          ),
        ],
      ),
    );
  }
}

class _DownloadOutcome {
  final bool success;
  final bool canceled;
  final Object? error;

  const _DownloadOutcome.success()
      : success = true,
        canceled = false,
        error = null;

  const _DownloadOutcome.canceled()
      : success = false,
        canceled = true,
        error = null;

  const _DownloadOutcome.error(this.error)
      : success = false,
        canceled = false;
}

void _message(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));
}
