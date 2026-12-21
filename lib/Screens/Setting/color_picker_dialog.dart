import 'package:flutter/material.dart';

import '../../Services/settings_provider.dart';

/// Ergebnis des Farb-Pickers: gewählte Farbe oder auf Standard zurückgesetzt.
class ColorPickerResult {
  final Color? color;
  final bool cleared;

  const ColorPickerResult(this.color, {this.cleared = false});
}

String _toHex(Color c) {
  final v = c.toARGB32() & 0xFFFFFF;
  return v.toRadixString(16).padLeft(6, '0').toUpperCase();
}

Color? _parseHex(String input) {
  var h = input.trim().replaceAll('#', '');
  if (h.length != 6) return null;
  final v = int.tryParse(h, radix: 16);
  if (v == null) return null;
  return Color(0xFF000000 | v);
}

/// Zeigt einen Dialog zur Auswahl einer Farbe (Hex-Feld + RGB-Schieberegler,
/// optional mit Deckkraft-Regler und „Keine Farbe"-Option).
/// Gibt null zurück, wenn der Nutzer abbricht.
Future<ColorPickerResult?> showAppColorPicker(
  BuildContext context, {
  required String lang,
  required Color initialColor,
  bool allowAlpha = false,
  bool allowClear = false,
}) async {
  final controller = TextEditingController(text: _toHex(initialColor));
  var alpha = (initialColor.toARGB32() >> 24) & 0xFF;
  if (alpha == 0) alpha = 255;
  Color preview = Color.fromARGB(
    allowAlpha ? alpha : 255,
    (initialColor.toARGB32() >> 16) & 0xFF,
    (initialColor.toARGB32() >> 8) & 0xFF,
    initialColor.toARGB32() & 0xFF,
  );
  String? error;

  final result = await showDialog<ColorPickerResult>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (ctx, setLocal) {
          int effectiveAlpha() => allowAlpha ? alpha : 255;

          void applyRgb(int r, int g, int b) {
            preview = Color.fromARGB(effectiveAlpha(), r, g, b);
          }

          void updateFromHex(String text) {
            final c = _parseHex(text);
            setLocal(() {
              if (c != null) {
                applyRgb(
                  (c.toARGB32() >> 16) & 0xFF,
                  (c.toARGB32() >> 8) & 0xFF,
                  c.toARGB32() & 0xFF,
                );
              }
              error = null;
            });
          }

          void updateFromSliders({int? r, int? g, int? b, int? a}) {
            final v = preview.toARGB32();
            setLocal(() {
              if (a != null) alpha = a;
              applyRgb(
                r ?? ((v >> 16) & 0xFF),
                g ?? ((v >> 8) & 0xFF),
                b ?? (v & 0xFF),
              );
              controller.text = _toHex(preview);
              error = null;
            });
          }

          final value = preview.toARGB32();
          final r = (value >> 16) & 0xFF;
          final g = (value >> 8) & 0xFF;
          final b = value & 0xFF;

          Color? validated() {
            final c = _parseHex(controller.text);
            if (c == null) {
              setLocal(() => error = getText(lang, 'hex_invalid'));
              return null;
            }
            return Color.fromARGB(
              effectiveAlpha(),
              (c.toARGB32() >> 16) & 0xFF,
              (c.toARGB32() >> 8) & 0xFF,
              c.toARGB32() & 0xFF,
            );
          }

          return AlertDialog(
            title: Text(getText(lang, 'add_color')),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    height: 56,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: preview,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.grey.shade500),
                    ),
                    child: Text(
                      '#${_toHex(preview)}',
                      style: TextStyle(
                        color: SettingsProvider.contrastColor(preview),
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: controller,
                    maxLength: 7,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: getText(lang, 'hex_code'),
                      hintText: getText(lang, 'hex_hint'),
                      prefixText: '#',
                      errorText: error,
                      counterText: '',
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: updateFromHex,
                  ),
                  const SizedBox(height: 8),
                  _pickerSlider(getText(lang, 'color_red'), r, Colors.red,
                      (v) => updateFromSliders(r: v)),
                  _pickerSlider(getText(lang, 'color_green'), g, Colors.green,
                      (v) => updateFromSliders(g: v)),
                  _pickerSlider(getText(lang, 'color_blue'), b, Colors.blue,
                      (v) => updateFromSliders(b: v)),
                  if (allowAlpha)
                    _pickerSlider(getText(lang, 'color_alpha'), alpha,
                        Colors.grey, (v) => updateFromSliders(a: v)),
                ],
              ),
            ),
            actions: [
              if (allowClear)
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext,
                      const ColorPickerResult(null, cleared: true)),
                  child: Text(getText(lang, 'no_color')),
                ),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(getText(lang, 'cancel')),
              ),
              ElevatedButton(
                onPressed: () {
                  final c = validated();
                  if (c == null) return;
                  Navigator.pop(dialogContext, ColorPickerResult(c));
                },
                child: Text(getText(lang, 'use_color')),
              ),
            ],
          );
        },
      );
    },
  );
  controller.dispose();
  return result;
}

Widget _pickerSlider(
    String label, int value, Color activeColor, ValueChanged<int> onChanged) {
  return Row(
    children: [
      SizedBox(width: 72, child: Text(label, style: const TextStyle(fontSize: 12))),
      Expanded(
        child: Slider(
          value: value.toDouble(),
          min: 0,
          max: 255,
          activeColor: activeColor,
          onChanged: (v) => onChanged(v.round()),
        ),
      ),
      SizedBox(width: 32, child: Text('$value', style: const TextStyle(fontSize: 12))),
    ],
  );
}
