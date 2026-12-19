import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../Services/Helpers/grouped_card.dart';
import '../../Services/settings_provider.dart';
import '../spellcheck_languages_screen.dart';

/// Zentrale OCR-Einstellungen (Offline-OCR + Rechtschreibprüfung).
/// Erreichbar über eine einzige Kachel im Einstellungs-Screen –
/// gleiche Logik wie bei den Wischgesten.
class OcrSettingsScreen extends StatelessWidget {
  const OcrSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<SettingsProvider>(
      builder: (context, settings, _) {
        final lang = settings.languageCode;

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
                          GroupedCardItem.switchTile(
                            switchSecondary: const Icon(
                              Icons.document_scanner,
                              color: Colors.indigo,
                            ),
                            title: Text(getText(lang, 'ocr_use')),
                            subtitle: Text(getText(lang, 'ocr_desc')),
                            value: settings.useOcr,
                            onChanged: (bool value) {
                              settings.setUseOcr(value);
                            },
                            dividerAbove: false,
                          ),
                          if (settings.useOcr)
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
                        ],
                      ),
                      // Erklärung Beleg vs. Dokument.
                      if (settings.useOcr)
                        Padding(
                          padding: const EdgeInsets.only(
                              top: 8, left: 4, right: 4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                  getText(
                                      lang, 'document_mode_info_receipt'),
                                  style: const TextStyle(
                                      fontSize: 12, color: Colors.grey)),
                              const SizedBox(height: 4),
                              Text(
                                  getText(
                                      lang, 'document_mode_info_document'),
                                  style: const TextStyle(
                                      fontSize: 12, color: Colors.grey)),
                            ],
                          ),
                        ),
                      // Rechtschreib-Einstellungen nur, wenn OCR aktiv ist.
                      if (settings.useOcr) ...[
                        const SizedBox(height: 12),
                        GroupedCard(
                          items: [
                            GroupedCardItem(
                              leading: const Icon(Icons.psychology,
                                  color: Colors.indigo),
                              title: Text(getText(lang, 'ocr_model')),
                              trailing: DropdownButton<String>(
                                value: settings.ocrModel,
                                underline: const SizedBox(),
                                items: [
                                  DropdownMenuItem(
                                    value: 'latin',
                                    child: Text(
                                        getText(lang, 'ocr_model_latin'),
                                        style:
                                            const TextStyle(fontSize: 14)),
                                  ),
                                  DropdownMenuItem(
                                    value: 'multilingual',
                                    child: Text(
                                        getText(lang,
                                            'ocr_model_multilingual'),
                                        style:
                                            const TextStyle(fontSize: 14)),
                                  ),
                                ],
                                onChanged: (val) {
                                  if (val != null) settings.setOcrModel(val);
                                },
                              ),
                              dividerAbove: false,
                            ),
                          ],
                        ),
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
