import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:garantiemanager/services/ocr/ocr_spellchecker.dart';
import 'package:garantiemanager/services/settings_provider.dart';

/// Display name of a language (always in the language itself).
String languageName(String code) {
  switch (code) {
    case 'de':
      return 'Deutsch';
    case 'fr':
      return 'Français';
    case 'es':
      return 'Español';
    case 'en':
    default:
      return 'English';
  }
}

/// Selection of dictionary languages for the OCR spell check.
/// Same design/pattern as the currency selection.
class SpellcheckLanguagesScreen extends StatefulWidget {
  const SpellcheckLanguagesScreen({super.key});

  @override
  State<SpellcheckLanguagesScreen> createState() =>
      _SpellcheckLanguagesScreenState();
}

class _SpellcheckLanguagesScreenState extends State<SpellcheckLanguagesScreen> {
  late List<String> _selected;

  @override
  void initState() {
    super.initState();
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    _selected = List<String>.from(settings.spellcheckLanguages);
  }

  void _toggle(String code, bool? val) {
    setState(() {
      if (val == true) {
        if (!_selected.contains(code)) _selected.add(code);
      } else {
        _selected.remove(code);
      }
    });
  }

  Future<void> _save() async {
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    await settings.setSpellcheckLanguages(_selected);
    if (!mounted) return;
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    final lang = settings.languageCode;

    return Scaffold(
      appBar: AppBar(title: Text(getText(lang, 'spellcheck_languages'))),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Text(
                getText(lang, 'spellcheck_languages_hint'),
                style: const TextStyle(fontSize: 14, color: Colors.grey),
              ),
            ),
            if (_selected.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Text(
                  getText(lang, 'spellcheck_languages_none'),
                  style: const TextStyle(fontSize: 12, color: Colors.orange),
                ),
              ),
            const Divider(),
            Expanded(
              child: ListView.builder(
                itemCount: OcrSpellchecker.supportedLanguages.length,
                itemBuilder: (context, index) {
                  final code = OcrSpellchecker.supportedLanguages[index];
                  return CheckboxListTile(
                    title: Text(languageName(code)),
                    value: _selected.contains(code),
                    onChanged: (val) => _toggle(code, val),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _save,
                  child: Text(getText(lang, 'save')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
