import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../Services/Helpers/grouped_card.dart';
import '../../Services/OCR/ocr_model_manager.dart';
import '../../Services/settings_provider.dart';
import '../spellcheck_languages_screen.dart';
import 'ocr_model_setup.dart';
import 'ocr_models_screen.dart';

/// Zentrale OCR-Einstellungen (Offline-OCR + Rechtschreibprüfung).
/// Erreichbar über eine einzige Kachel im Einstellungs-Screen –
/// gleiche Logik wie bei den Wischgesten.
class OcrSettingsScreen extends StatelessWidget {
  const OcrSettingsScreen({super.key});

  Future<void> _toggleOcr(BuildContext context, SettingsProvider settings,
      bool value) async {
    if (value) {
      if (!OcrModelManager.supportsOcr) return;
      if (!await OcrModelManager.canRunOcr()) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(
              content:
                  Text(getText(settings.languageCode, 'ocr_unsupported_device'))));
        return;
      }
      final hasModels = await OcrModelManager.hasBaseModels();
      if (!context.mounted) return;
      if (!hasModels) {
        final ok = await showOcrModelSetup(context, settings);
        if (!ok) return;
      }
    }
    await settings.setUseOcr(value);
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<SettingsProvider>(
      builder: (context, settings, _) {
        final lang = settings.languageCode;
        final supported = OcrModelManager.supportsOcr;

        return Scaffold(
          appBar: AppBar(title: Text(getText(lang, 'ocr_settings_title'))),
          body: SafeArea(
            top: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 800),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      GroupedCard(
                        items: [
                          if (supported)
                            GroupedCardItem.switchTile(
                              switchSecondary: const Icon(
                                Icons.document_scanner,
                                color: Colors.indigo,
                              ),
                              title: Text(getText(lang, 'ocr_use')),
                              subtitle: Text(getText(lang, 'ocr_desc')),
                              value: settings.useOcr,
                              onChanged: (bool value) {
                                _toggleOcr(context, settings, value);
                              },
                              dividerAbove: false,
                            )
                          else
                            GroupedCardItem(
                              leading: const Icon(Icons.block,
                                  color: Colors.orange),
                              title: Text(getText(lang, 'ocr_use')),
                              subtitle: Text(
                                  getText(lang, 'ocr_unsupported_device')),
                              dividerAbove: false,
                            ),
                          if (supported && settings.useOcr)
                            GroupedCardItem.switchTile(
                              switchSecondary: const Icon(Icons.description,
                                  color: Colors.indigo),
                              title: Text(getText(lang, 'document_mode')),
                              subtitle:
                                  Text(getText(lang, 'document_mode_desc')),
                              value: settings.documentModeEnabled,
                              onChanged: (bool value) {
                                settings.setDocumentModeEnabled(value);
                              },
                            ),
                          if (supported && settings.useOcr)
                            GroupedCardItem.switchTile(
                              switchSecondary: const Icon(Icons.receipt_long,
                                  color: Colors.indigo),
                              title: Text(getText(lang, 'receipt_analysis')),
                              subtitle:
                                  Text(getText(lang, 'receipt_analysis_desc')),
                              value: settings.receiptAnalysisEnabled,
                              onChanged: (bool value) {
                                settings.setReceiptAnalysisEnabled(value);
                              },
                            ),
                          if (supported && settings.useOcr)
                            GroupedCardItem.switchTile(
                              switchSecondary: const Icon(
                                  Icons.description_outlined,
                                  color: Colors.indigo),
                              title: Text(getText(lang, 'document_analysis')),
                              subtitle: Text(
                                  getText(lang, 'document_analysis_desc')),
                              value: settings.documentAnalysisEnabled,
                              onChanged: (bool value) {
                                settings.setDocumentAnalysisEnabled(value);
                              },
                            ),
                        ],
                      ),
                      // Erklärung Beleg vs. Dokument.
                      if (supported && settings.useOcr)
                        Padding(
                          padding:
                              const EdgeInsets.only(top: 8, left: 4, right: 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(getText(lang, 'document_mode_info_receipt'),
                                  style: const TextStyle(
                                      fontSize: 12, color: Colors.grey)),
                              const SizedBox(height: 4),
                              Text(getText(lang, 'document_mode_info_document'),
                                  style: const TextStyle(
                                      fontSize: 12, color: Colors.grey)),
                              if (!settings.receiptAnalysisEnabled &&
                                  !settings.documentAnalysisEnabled) ...[
                                const SizedBox(height: 4),
                                Text(
                                    getText(
                                        lang, 'analysis_both_disabled_hint'),
                                    style: const TextStyle(
                                        fontSize: 12, color: Colors.orange)),
                              ],
                            ],
                          ),
                        ),
                      // Modellverwaltung: auch bei ausgeschalteter OCR
                      // erreichbar, damit Modelle nachinstalliert werden können.
                      if (supported) ...[
                        const SizedBox(height: 12),
                        GroupedCard(
                          items: [
                            GroupedCardItem(
                              leading: const Icon(Icons.sd_storage,
                                  color: Colors.indigo),
                              title: Text(getText(lang, 'ocr_models_manage')),
                              subtitle:
                                  Text(getText(lang, 'ocr_models_manage_desc')),
                              trailing: const Icon(
                                Icons.arrow_forward_ios,
                                size: 16,
                              ),
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const OcrModelsScreen(),
                                  ),
                                );
                              },
                              dividerAbove: false,
                            ),
                          ],
                        ),
                      ],
                      // Rechtschreib-Einstellungen nur, wenn OCR aktiv ist.
                      if (supported && settings.useOcr) ...[
                        const SizedBox(height: 12),
                        GroupedCard(
                          items: [
                            GroupedCardItem.switchTile(
                              switchSecondary: const Icon(
                                Icons.spellcheck,
                                color: Colors.purple,
                              ),
                              title: Text(getText(lang, 'ocr_spellcheck')),
                              subtitle:
                                  Text(getText(lang, 'ocr_spellcheck_desc')),
                              value: settings.spellcheckEnabled,
                              onChanged: (bool value) {
                                settings.setSpellcheckEnabled(value);
                              },
                              dividerAbove: false,
                            ),
                            if (settings.spellcheckEnabled)
                              GroupedCardItem(
                                leading: const Icon(
                                  Icons.translate,
                                  color: Colors.purple,
                                ),
                                title:
                                    Text(getText(lang, 'spellcheck_languages')),
                                subtitle: Text(settings.spellcheckLanguages
                                    .map(languageName)
                                    .join(', ')),
                                trailing: const Icon(
                                  Icons.arrow_forward_ios,
                                  size: 16,
                                ),
                                onTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const SpellcheckLanguagesScreen(),
                                    ),
                                  );
                                },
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
      },
    );
  }
}
