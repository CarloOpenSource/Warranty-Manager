import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:garantiemanager/utils/notification_template_helper.dart';
import 'package:garantiemanager/utils/reminder_widget.dart';
import 'package:garantiemanager/ui/snackbar_helper.dart';
import 'package:garantiemanager/services/settings_provider.dart';
import 'color_picker_dialog.dart';

/// Widget builder: like the notification template, the building blocks and
/// separator of the home-screen widget can be customized here.
/// Changes are saved immediately and passed to the widget.
/// The selection at the top lets you edit the default or a single widget
/// (instance) – the same values that the launcher's native configuration
/// page writes.
class WidgetSettingsScreen extends StatefulWidget {
  /// Widget instance to preselect when the screen is opened from the
  /// launcher's widget settings entry (long-press → widget settings).
  final int? initialWidgetId;

  const WidgetSettingsScreen({super.key, this.initialWidgetId});

  @override
  State<WidgetSettingsScreen> createState() => _WidgetSettingsScreenState();
}

class _WidgetSettingsScreenState extends State<WidgetSettingsScreen>
    with WidgetsBindingObserver {
  List<Map<String, String>> _parts = [];
  bool _loaded = false;

  WidgetConfigFile? _configFile;
  List<int> _widgetIds = [];
  int? _selectedInstanceId;
  bool _initialSelectionDone = false;

  String _separatorMode = NotificationTemplateHelper.separatorCustom;
  String _customSeparator = ' – ';
  bool _useAppAccent = true;
  Color? _customColor;
  double _cornerRadius = 16;
  String _fontFamily = 'sans';
  Color? _titleColor;
  Color? _itemColor;
  final TextEditingController _customSepController = TextEditingController();

  String get _separator => NotificationTemplateHelper.resolveSeparator(
      _separatorMode, _customSeparator);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Pick up changes from the launcher configuration page.
    if (state == AppLifecycleState.resumed && _loaded) {
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _customSepController.dispose();
    super.dispose();
  }

  void _applyEntry(WidgetInstanceConfig entry) {
    _parts = entry.template
        .map((p) => Map<String, String>.from(p))
        .toList();
    _separatorMode = entry.separatorMode;
    _customSeparator = entry.customSeparator;
    _useAppAccent = entry.useAppAccent;
    _customColor = entry.customColor == null ? null : Color(entry.customColor!);
    _fontFamily = entry.fontFamily;
    _titleColor = entry.titleColor == null ? null : Color(entry.titleColor!);
    _itemColor = entry.itemColor == null ? null : Color(entry.itemColor!);
    _cornerRadius = entry.cornerRadius;
    _customSepController.text = entry.customSeparator;
  }

  Future<void> _load() async {
    final file = await ReminderWidget.loadConfigFile();
    final ids = await ReminderWidget.getWidgetIds() ?? <int>[];
    if (!mounted) return;
    setState(() {
      _configFile = file;
      _widgetIds = ids;
      // First load: preselect the instance we were opened for.
      if (!_initialSelectionDone) {
        _initialSelectionDone = true;
        if (widget.initialWidgetId != null &&
            ids.contains(widget.initialWidgetId)) {
          _selectedInstanceId = widget.initialWidgetId;
        }
      }
      if (_selectedInstanceId != null && !ids.contains(_selectedInstanceId)) {
        _selectedInstanceId = null;
      }
      _applyEntry(file.entryFor(_selectedInstanceId));
      _loaded = true;
    });
  }

  void _selectInstance(int? id) {
    final file = _configFile;
    if (file == null) return;
    setState(() {
      _selectedInstanceId = id;
      _applyEntry(file.entryFor(id));
    });
  }

  Future<void> _save() async {
    final file = _configFile ?? await ReminderWidget.loadConfigFile();
    final entry = WidgetInstanceConfig(
      template: _parts,
      separatorMode: _separatorMode,
      customSeparator: _customSeparator,
      useAppAccent: _useAppAccent,
      customColor: _customColor?.toARGB32(),
      // Transparency is controlled solely by the color's alpha channel
      // (single control, in the color picker). The stored opacity stays
      // at 1.0 so the native config page's multiplication is a no-op.
      opacity: 1.0,
      cornerRadius: _cornerRadius,
      fontFamily: _fontFamily,
      titleColor: _titleColor?.toARGB32(),
      itemColor: _itemColor?.toARGB32(),
    );
    file.setEntry(_selectedInstanceId, entry);
    if (_selectedInstanceId == null) {
      // The default tab is labeled "Standard (all widgets)", but a
      // per-instance entry (e.g. written by the launcher's native
      // config page) shadows it silently – edits to the default then
      // never reach the placed widget. Propagate the default style
      // (accent toggle, custom color, opacity, corner radius) into
      // every instance entry so saving the default always takes
      // effect everywhere. Instance templates/separators stay untouched.
      for (final inst in file.instances.values) {
        inst.useAppAccent = entry.useAppAccent;
        inst.customColor = entry.customColor;
        inst.opacity = entry.opacity;
        inst.cornerRadius = entry.cornerRadius;
        inst.fontFamily = entry.fontFamily;
        inst.titleColor = entry.titleColor;
        inst.itemColor = entry.itemColor;
      }
    }
    await ReminderWidget.saveConfigFile(file);
    _configFile = file;
    await ReminderWidget.refreshFromStorage();
  }

  String _hexOf(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  Future<void> _openWidgetColorPicker(
      SettingsProvider settings, String lang) async {
    final result = await showAppColorPicker(
      context,
      lang: lang,
      initialColor: _customColor ?? settings.accentColor ?? Colors.blueAccent,
      allowAlpha: true,
      allowClear: true,
    );
    if (result == null || !mounted) return;
    if (result.cleared) {
      setState(() => _customColor = null);
    } else if (result.color != null) {
      setState(() => _customColor = result.color);
    } else {
      return;
    }
    await _save();
  }

  void _setSeparatorMode(String mode) {
    if (_separatorMode == mode) return;
    setState(() => _separatorMode = mode);
    _save();
  }

  void _onCustomSeparatorChanged(String value) {
    setState(() => _customSeparator = value);
    _save();
  }

  void _addPart(String type, {String? customText}) {
    if (type == NotificationTemplateHelper.typeCustom &&
        NotificationTemplateHelper.countCustomParts(_parts) >=
            NotificationTemplateHelper.maxCustomParts) {
      return;
    }
    setState(() {
      _parts.add(
          NotificationTemplateHelper.createPart(type, customText: customText));
    });
    _save();
  }

  void _removePart(int index) {
    final settings = Provider.of<SettingsProvider>(context, listen: false);
    final lang = settings.languageCode;
    if (_parts[index]['type'] == NotificationTemplateHelper.typeName) {
      showOnlySnackBar(
        context,
        SnackBar(
          content: Text(getText(lang, 'notif_part_mandatory_hint')),
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }
    setState(() => _parts.removeAt(index));
    _save();
  }

  void _moveUp(int index) {
    if (index <= 0) return;
    setState(() {
      final item = _parts.removeAt(index);
      _parts.insert(index - 1, item);
    });
    _save();
  }

  void _moveDown(int index) {
    if (index >= _parts.length - 1) return;
    setState(() {
      final item = _parts.removeAt(index);
      _parts.insert(index + 1, item);
    });
    _save();
  }

  void _reorderItem(int oldIndex, int newIndex) {
    setState(() {
      final item = _parts.removeAt(oldIndex);
      _parts.insert(newIndex, item);
    });
    _save();
  }

  Future<void> _showAddPartSheet() async {
    final lang =
        Provider.of<SettingsProvider>(context, listen: false).languageCode;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    getText(lang, 'notif_add_part'),
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                const Divider(height: 1),
                ...NotificationTemplateHelper.availableTypes.map((type) {
                  final alreadyAdded = _parts.any((p) => p['type'] == type);
                  final isCustom =
                      type == NotificationTemplateHelper.typeCustom;
                  final customCount =
                      NotificationTemplateHelper.countCustomParts(_parts);
                  final maxCustom =
                      NotificationTemplateHelper.maxCustomParts;
                  final disabled =
                      isCustom ? customCount >= maxCustom : alreadyAdded;
                  final typeColor =
                      NotificationTemplateHelper.colorForType(type);

                  return ListTile(
                    enabled: !disabled,
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: disabled
                            ? Colors.grey.withValues(alpha: 0.12)
                            : typeColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        _iconForType(type),
                        color: disabled ? Colors.grey : typeColor,
                        size: 22,
                      ),
                    ),
                    title: Text(
                      getText(lang,
                          NotificationTemplateHelper.getLabelKeyForType(type)),
                      style: TextStyle(color: disabled ? Colors.grey : null),
                    ),
                    subtitle: isCustom
                        ? Text(
                            disabled
                                ? '${getText(lang, 'notif_part_already_added')} ($customCount/$maxCustom)'
                                : '$customCount/$maxCustom',
                            style: const TextStyle(fontSize: 12),
                          )
                        : (disabled
                            ? Text(
                                getText(lang, 'notif_part_already_added'),
                                style: const TextStyle(fontSize: 12),
                              )
                            : null),
                    onTap: disabled
                        ? null
                        : () async {
                            Navigator.pop(sheetContext);
                            if (isCustom) {
                              await _addCustomText();
                            } else {
                              _addPart(type);
                            }
                          },
                  );
                }),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _addCustomText() async {
    final lang =
        Provider.of<SettingsProvider>(context, listen: false).languageCode;
    final controller = TextEditingController();

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(getText(lang, 'notif_part_custom')),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLines: 3,
            maxLength: 120,
            decoration: InputDecoration(
              hintText: getText(lang, 'notif_custom_text_hint'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(getText(lang, 'cancel')),
            ),
            ElevatedButton(
              onPressed: () =>
                  Navigator.pop(dialogContext, controller.text.trim()),
              child: Text(getText(lang, 'save')),
            ),
          ],
        );
      },
    );

    if (result != null && result.isNotEmpty) {
      _addPart(NotificationTemplateHelper.typeCustom, customText: result);
    }
  }

  Future<void> _openConfigDialog(int index) async {
    final lang =
        Provider.of<SettingsProvider>(context, listen: false).languageCode;
    final part = _parts[index];
    final type = part['type'] ?? '';

    final canLabel = NotificationTemplateHelper.hasLabelOption(type);
    final canFormat = NotificationTemplateHelper.hasFormatOption(type);
    final isCustom = type == NotificationTemplateHelper.typeCustom;

    bool showLabel = NotificationTemplateHelper.getShowLabel(part);
    String format = NotificationTemplateHelper.getFormat(part);
    final textController = TextEditingController(text: part['text'] ?? '');
    final typeColor = NotificationTemplateHelper.colorForType(type);

    final result = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).viewInsets.bottom,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: typeColor.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                _iconForType(type),
                                color: typeColor,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              getText(lang, 'notif_part_settings'),
                              style: const TextStyle(
                                  fontSize: 18, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1),
                      if (canLabel)
                        SwitchListTile(
                          title: Text(getText(lang, 'notif_show_label')),
                          subtitle:
                              Text(getText(lang, 'notif_show_label_desc')),
                          value: showLabel,
                          onChanged: (v) => setSheetState(() => showLabel = v),
                        ),
                      if (canFormat)
                        ListTile(
                          title: Text(getText(lang, 'notif_format')),
                          subtitle: DropdownButton<String>(
                            value: format,
                            isExpanded: true,
                            underline: const SizedBox(),
                            onChanged: (v) {
                              if (v != null) setSheetState(() => format = v);
                            },
                            items: NotificationTemplateHelper.formatOptions
                                .map((f) {
                              return DropdownMenuItem(
                                value: f,
                                child: Text(
                                  getText(lang,
                                      NotificationTemplateHelper
                                          .getFormatLabelKey(f)),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      if (isCustom)
                        Padding(
                          padding: const EdgeInsets.all(16),
                          child: TextField(
                            controller: textController,
                            maxLines: 3,
                            maxLength: 120,
                            decoration: InputDecoration(
                              labelText: getText(
                                  lang, 'notif_part_custom'),
                              hintText:
                                  getText(lang, 'notif_custom_text_hint'),
                              border: const OutlineInputBorder(),
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextButton(
                                onPressed: () =>
                                    Navigator.pop(sheetContext),
                                child: Text(getText(lang, 'cancel')),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ElevatedButton(
                                onPressed: () {
                                  final updated =
                                      Map<String, String>.from(part);
                                  if (canLabel) {
                                    updated['showLabel'] =
                                        showLabel ? 'true' : 'false';
                                  }
                                  if (canFormat) updated['format'] = format;
                                  if (isCustom) {
                                    updated['text'] =
                                        textController.text.trim();
                                  }
                                  updated.remove('color');
                                  Navigator.pop(sheetContext, updated);
                                },
                                child: Text(getText(lang, 'save')),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (result != null) {
      setState(() => _parts[index] = result);
      _save();
    }
  }

  Future<void> _resetToDefault() async {
    final lang =
        Provider.of<SettingsProvider>(context, listen: false).languageCode;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(getText(lang, 'notif_reset_title')),
          content: Text(getText(lang, 'notif_reset_desc')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(getText(lang, 'cancel')),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(getText(lang, 'notif_reset_default')),
            ),
          ],
        );
      },
    );

    if (confirm == true) {
      setState(() {
        _parts = ReminderWidget.defaultTemplate();
        _separatorMode = NotificationTemplateHelper.separatorCustom;
        _customSeparator = ' – ';
        _customSepController.text = ' – ';
        _useAppAccent = true;
        _customColor = null;
        _fontFamily = 'sans';
        _titleColor = null;
        _itemColor = null;
        _cornerRadius = 16;
      });
      await _save();
      if (mounted) {
        showOnlySnackBar(
          context,
          SnackBar(content: Text(getText(lang, 'widget_saved'))),
        );
      }
    }
  }

  IconData _iconForType(String type) {
    switch (type) {
      case NotificationTemplateHelper.typeName:
        return Icons.label_important;
      case NotificationTemplateHelper.typeBuyDate:
        return Icons.shopping_bag;
      case NotificationTemplateHelper.typeExpiryDate:
        return Icons.event_busy;
      case NotificationTemplateHelper.typeDaysLeft:
        return Icons.hourglass_bottom;
      case NotificationTemplateHelper.typeStore:
        return Icons.storefront;
      case NotificationTemplateHelper.typePrice:
        return Icons.attach_money;
      case NotificationTemplateHelper.typeDuration:
        return Icons.timer;
      case NotificationTemplateHelper.typeCategory:
        return Icons.category;
      case NotificationTemplateHelper.typeRemarks:
        return Icons.notes;
      case NotificationTemplateHelper.typeCustom:
        return Icons.text_fields;
      default:
        return Icons.circle;
    }
  }

  List<Map<String, String>> _dummyDevices(String lang) {
    final now = DateTime.now();
    String fmt(DateTime d) =>
        '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
    return [
      for (var i = 0; i < 3; i++)
        {
          'name': '${getText(lang, 'notif_sample_name')} ${i + 1}',
          'kaufDatum': fmt(now.subtract(const Duration(days: 365))),
          'ablaufDatum': fmt(now.add(Duration(days: [12, 45, 0][i]))),
          'woGekauft': getText(lang, 'notif_sample_store'),
          'preis': '1199',
          'waehrung': '€',
          'kategorie': 'electronics',
          'bemerkung': getText(lang, 'notif_sample_remarks'),
        },
    ];
  }

  String _renderDummyRow(SettingsProvider settings, String lang,
      Map<String, String> dummy) {
    return NotificationTemplateHelper.buildBody(
      langCode: lang,
      template: _parts,
      produktName: dummy['name'] ?? '',
      ablaufDatumStr: dummy['ablaufDatum'] ?? '',
      gerat: dummy,
      currencySymbol: settings.currencySymbol,
      referenceDate: DateTime.now(),
      separator: _separator,
    );
  }

  String _renderPartPreview(SettingsProvider settings, String lang,
      Map<String, String> part) {
    final dummy = _dummyDevices(lang).first;
    final rendered = NotificationTemplateHelper.renderPart(
      langCode: lang,
      part: part,
      gerat: dummy,
      currencySymbol: settings.currencySymbol,
      referenceDate: DateTime.now(),
    );
    return rendered.isEmpty ? '—' : rendered;
  }

  Widget _buildSectionTitle(String text, SettingsProvider settings) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.bold,
        color: settings.appButtonColor,
      ),
    );
  }

  Color? _effectiveAccent(SettingsProvider settings) =>
      _useAppAccent ? settings.accentColor : _customColor;

  Widget _buildWidgetPreview(SettingsProvider settings, String lang) {
    final rows = _dummyDevices(lang)
        .map((dummy) => _renderDummyRow(settings, lang, dummy))
        .where((row) => row.trim().isNotEmpty)
        .toList();

    final accent = _effectiveAccent(settings);
    final baseColor = accent ?? const Color(0xFF1E1E1E);
    // Transparency comes only from the color's alpha channel.
    final background = baseColor.withValues(alpha: baseColor.a);
    final foreground = _titleColor ??
        (accent == null ? Colors.white : SettingsProvider.contrastColor(accent));
    final subForeground = _itemColor ?? foreground.withValues(alpha: 0.85);
    final String? previewFontFamily = switch (_fontFamily) {
      'serif' => 'serif',
      'mono' => 'monospace',
      _ => null,
    };
    // Padding so the text is not clipped at large corner radii.
    final previewPadding = _cornerRadius * 0.75 + 4 > 12
        ? (_cornerRadius * 0.75 + 4).roundToDouble()
        : 12.0;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(previewPadding),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(_cornerRadius),
        border: Border.all(
          color: settings.appButtonColor.withValues(alpha: 0.25),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            getText(lang, 'widget_title'),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              fontFamily: previewFontFamily,
              color: foreground,
            ),
          ),
          const SizedBox(height: 6),
          if (rows.isEmpty)
            Text(
              getText(lang, 'widget_empty'),
              style: TextStyle(
                  fontSize: 12,
                  fontFamily: previewFontFamily,
                  color: subForeground),
            )
          else
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  row,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12,
                      fontFamily: previewFontFamily,
                      color: subForeground),
                ),
              ),
        ],
      ),
    );
  }

  Widget _buildSeparatorSelector(SettingsProvider settings, String lang) {
    final options = <String, String>{
      NotificationTemplateHelper.separatorDot:
          '${getText(lang, 'notif_sep_dot')} (•)',
      NotificationTemplateHelper.separatorComma:
          '${getText(lang, 'notif_sep_comma')} (,)',
      NotificationTemplateHelper.separatorCustom:
          getText(lang, 'notif_part_custom'),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: options.entries.map((entry) {
            return ChoiceChip(
              label: Text(entry.value),
              selected: _separatorMode == entry.key,
              selectedColor: settings.appButtonColor.withValues(alpha: 0.2),
              onSelected: (_) => _setSeparatorMode(entry.key),
            );
          }).toList(),
        ),
        if (_separatorMode == NotificationTemplateHelper.separatorCustom) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _customSepController,
            maxLength: NotificationTemplateHelper.maxSeparatorLength,
            onChanged: _onCustomSeparatorChanged,
            decoration: InputDecoration(
              labelText: getText(lang, 'notif_sep_custom_label'),
              helperText: getText(lang, 'notif_sep_custom_helper'),
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCustomColorTile(SettingsProvider settings, String lang) {
    final custom = _customColor;
    return ListTile(
      leading: Icon(Icons.color_lens, color: settings.appButtonColor),
      title: Text(getText(lang, 'widget_custom_color')),
      subtitle: Text(
        custom == null
            ? getText(lang, 'custom_color_none')
            : '${_hexOf(custom)} · ${getText(lang, 'widget_custom_color_desc')}',
      ),
      trailing: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: custom ?? Colors.grey.shade700,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.grey.shade500),
        ),
      ),
      onTap: () => _openWidgetColorPicker(settings, lang),
    );
  }

  Future<void> _openTextColorPicker(
      SettingsProvider settings, String lang,
      {required bool isTitle}) async {
    final current = isTitle ? _titleColor : _itemColor;
    final result = await showAppColorPicker(
      context,
      lang: lang,
      initialColor:
          current ?? _effectiveAccent(settings) ?? Colors.blueAccent,
      allowAlpha: true,
      allowClear: true,
    );
    if (result == null || !mounted) return;
    setState(() {
      if (result.cleared) {
        if (isTitle) {
          _titleColor = null;
        } else {
          _itemColor = null;
        }
      } else if (result.color != null) {
        if (isTitle) {
          _titleColor = result.color;
        } else {
          _itemColor = result.color;
        }
      }
    });
    await _save();
  }

  Widget _buildTextColorTile(
      SettingsProvider settings, String lang, String titleKey, Color? value,
      VoidCallback onTap) {
    final subtitle = value == null
        ? getText(lang, 'widget_color_auto')
        : value.a < 1.0
            ? '${_hexOf(value)} · ${(value.a * 100).round()}%'
            : _hexOf(value);
    return ListTile(
      leading: Icon(Icons.color_lens, color: settings.appButtonColor),
      title: Text(getText(lang, titleKey)),
      subtitle: Text(subtitle),
      trailing: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: value ?? Colors.grey.shade700,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.grey.shade500),
        ),
      ),
      onTap: onTap,
    );
  }

  Widget _buildFontSelector(SettingsProvider settings, String lang) {
    Widget chip(String id, String label) => ChoiceChip(
          label: Text(label),
          selected: _fontFamily == id,
          selectedColor: settings.appButtonColor.withValues(alpha: 0.2),
          onSelected: (_) {
            setState(() => _fontFamily = id);
            _save();
          },
        );
    return ListTile(
      leading:
          Icon(Icons.font_download, color: settings.appButtonColor),
      title: Text(getText(lang, 'widget_font')),
      subtitle: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          chip('sans', getText(lang, 'widget_font_sans')),
          chip('serif', getText(lang, 'widget_font_serif')),
          chip('mono', getText(lang, 'widget_font_mono')),
        ],
      ),
    );
  }

  Widget _buildInstanceSelector(SettingsProvider settings, String lang) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ChoiceChip(
          label: Text(getText(lang, 'widget_instance_default')),
          selected: _selectedInstanceId == null,
          selectedColor: settings.appButtonColor.withValues(alpha: 0.2),
          onSelected: (_) => _selectInstance(null),
        ),
        for (final id in _widgetIds)
          ChoiceChip(
            label: Text('${getText(lang, 'widget_instance')} $id'),
            selected: _selectedInstanceId == id,
            selectedColor: settings.appButtonColor.withValues(alpha: 0.2),
            onSelected: (_) => _selectInstance(id),
          ),
      ],
    );
  }

  Future<void> _saveWithFeedback(String lang) async {
    // Explicit save: persists the current editor state and re-runs the
    // widget update every time it is pressed (auto-save on change
    // stays as is).
    await _save();
    if (!mounted) return;
    showOnlySnackBar(
      context,
      SnackBar(content: Text(getText(lang, 'widget_saved'))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = Provider.of<SettingsProvider>(context);
    final lang = settings.languageCode;

    return Scaffold(
      appBar: AppBar(title: Text(getText(lang, 'widget_settings'))),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: ElevatedButton.icon(
            onPressed: !_loaded ? null : () => _saveWithFeedback(lang),
            icon: const Icon(Icons.save),
            label: Text(getText(lang, 'save')),
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 800),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_widgetIds.isNotEmpty) ...[
                          _buildInstanceSelector(settings, lang),
                          const SizedBox(height: 16),
                        ],
                        _buildSectionTitle(
                            getText(lang, 'widget_preview'), settings),
                        const SizedBox(height: 8),
                        _buildWidgetPreview(settings, lang),
                        const SizedBox(height: 8),
                        SwitchListTile(
                          secondary: Icon(Icons.palette,
                              color: settings.appButtonColor),
                          title: Text(getText(lang, 'use_app_accent')),
                          subtitle: Text(
                              getText(lang, 'use_app_accent_widget_desc')),
                          value: _useAppAccent,
                          onChanged: (value) {
                            setState(() => _useAppAccent = value);
                            _save();
                          },
                        ),
                        if (!_useAppAccent)
                          _buildCustomColorTile(settings, lang),
                        ListTile(
                          leading: Icon(Icons.rounded_corner,
                              color: settings.appButtonColor),
                          title:
                              Text(getText(lang, 'widget_corner_radius')),
                          subtitle: Slider(
                            value: _cornerRadius.clamp(0, 48).toDouble(),
                            min: 0,
                            max: 48,
                            divisions: 48,
                            label: '${_cornerRadius.round()} dp',
                            onChanged: (v) =>
                                setState(() => _cornerRadius = v),
                            onChangeEnd: (_) => _save(),
                          ),
                          trailing: Text('${_cornerRadius.round()} dp'),
                        ),
                        _buildFontSelector(settings, lang),
                        _buildTextColorTile(
                            settings,
                            lang,
                            'widget_title_color',
                            _titleColor,
                            () => _openTextColorPicker(settings, lang,
                                isTitle: true)),
                        _buildTextColorTile(
                            settings,
                            lang,
                            'widget_item_color',
                            _itemColor,
                            () => _openTextColorPicker(settings, lang,
                                isTitle: false)),
                        const SizedBox(height: 24),
                        Row(
                          children: [
                            _buildSectionTitle(
                                getText(lang, 'notif_template_parts'), settings),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 9, vertical: 3),
                              decoration: BoxDecoration(
                                color: settings.appButtonColor
                                    .withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${_parts.length}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: settings.appButtonColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          getText(lang, 'notif_template_hint'),
                          style: TextStyle(
                              fontSize: 13, color: Colors.grey[600]),
                        ),
                        const SizedBox(height: 10),
                        if (_parts.isEmpty)
                          Card(
                            elevation: 2,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14)),
                            child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Center(
                                child: Text(
                                  getText(lang, 'widget_template_empty_hint'),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: Colors.grey[600]),
                                ),
                              ),
                            ),
                          )
                        else
                          ReorderableListView(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            buildDefaultDragHandles: false,
                            onReorderItem: _reorderItem,
                            children: List.generate(_parts.length, (index) {
                              final part = _parts[index];
                              final type = part['type'] ?? '';
                              final isMandatory = type ==
                                  NotificationTemplateHelper.typeName;
                              final hasSettings =
                                  NotificationTemplateHelper.hasAnySettings(
                                      type);
                              final label = getText(
                                  lang,
                                  NotificationTemplateHelper
                                      .getLabelKeyForType(type));
                              final customText = part['text'] ?? '';
                              final previewText =
                                  _renderPartPreview(settings, lang, part);
                              final typeColor =
                                  NotificationTemplateHelper.colorForType(type);

                              return Container(
                                key: ValueKey('widget_part_$index'),
                                margin:
                                    const EdgeInsets.symmetric(vertical: 4),
                                decoration: BoxDecoration(
                                  color: Theme.of(context).cardColor,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border(
                                    left: BorderSide(
                                        color: typeColor, width: 4),
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black
                                          .withValues(alpha: 0.03),
                                      blurRadius: 4,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Material(
                                  type: MaterialType.transparency,
                                  borderRadius: BorderRadius.circular(10),
                                  clipBehavior: Clip.antiAlias,
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.only(
                                        left: 10, right: 4, top: 4, bottom: 4),
                                    leading: Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: typeColor.withValues(
                                            alpha: 0.14),
                                        borderRadius:
                                            BorderRadius.circular(10),
                                      ),
                                      child: Icon(
                                        _iconForType(type),
                                        color: typeColor,
                                        size: 22,
                                      ),
                                    ),
                                    title: Text(
                                      type ==
                                              NotificationTemplateHelper
                                                  .typeCustom
                                          ? '$label: "$customText"'
                                          : label,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600),
                                    ),
                                    subtitle: SizedBox(
                                      width: double.infinity,
                                      child: Text(
                                        previewText,
                                        textAlign: TextAlign.left,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: typeColor.withValues(
                                              alpha: 0.8),
                                          height: 1.3,
                                        ),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    onTap: hasSettings
                                        ? () => _openConfigDialog(index)
                                        : () {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(getText(
                                                    lang, 'notif_no_options')),
                                                duration: const Duration(
                                                    seconds: 2),
                                              ),
                                            );
                                          },
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          visualDensity:
                                              VisualDensity.compact,
                                          tooltip: getText(
                                              lang, 'notif_move_up'),
                                          icon: Icon(
                                            Icons.arrow_upward,
                                            size: 20,
                                            color: index > 0
                                                ? settings.appButtonColor
                                                : Colors.grey.shade400,
                                          ),
                                          onPressed: index > 0
                                              ? () => _moveUp(index)
                                              : null,
                                        ),
                                        IconButton(
                                          visualDensity:
                                              VisualDensity.compact,
                                          tooltip: getText(
                                              lang, 'notif_move_down'),
                                          icon: Icon(
                                            Icons.arrow_downward,
                                            size: 20,
                                            color: index <
                                                    _parts.length - 1
                                                ? settings.appButtonColor
                                                : Colors.grey.shade400,
                                          ),
                                          onPressed: index < _parts.length - 1
                                              ? () => _moveDown(index)
                                              : null,
                                        ),
                                        if (isMandatory)
                                          Tooltip(
                                            message: getText(lang,
                                                'notif_part_mandatory_hint'),
                                            child: const Padding(
                                              padding: EdgeInsets.symmetric(
                                                  horizontal: 6),
                                              child: Icon(
                                                Icons.lock,
                                                size: 18,
                                                color: Colors.grey,
                                              ),
                                            ),
                                          )
                                        else
                                          IconButton(
                                            visualDensity:
                                                VisualDensity.compact,
                                            tooltip: getText(lang, 'delete'),
                                            icon: const Icon(
                                              Icons.delete_outline,
                                              color: Colors.redAccent,
                                              size: 20,
                                            ),
                                            onPressed: () =>
                                                _removePart(index),
                                          ),
                                        ReorderableDragStartListener(
                                          index: index,
                                          child: const Padding(
                                            padding: EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 8),
                                            child: Icon(
                                              Icons.drag_handle,
                                              size: 22,
                                              color: Colors.grey,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _showAddPartSheet,
                            icon: Icon(Icons.add,
                                color: settings.appButtonColor),
                            label: Text(
                              getText(lang, 'notif_add_part'),
                              style: TextStyle(
                                  color: settings.appButtonColor,
                                  fontWeight: FontWeight.bold),
                            ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 48),
                              side: BorderSide(
                                  color: settings.appButtonColor),
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        _buildSectionTitle(
                            getText(lang, 'notif_sep_title'), settings),
                        const SizedBox(height: 6),
                        Text(
                          getText(lang, 'widget_sep_desc'),
                          style: TextStyle(
                              fontSize: 13, color: Colors.grey[600]),
                        ),
                        const SizedBox(height: 10),
                        _buildSeparatorSelector(settings, lang),
                        const SizedBox(height: 24),
                        Center(
                          child: TextButton.icon(
                            onPressed: _resetToDefault,
                            icon: const Icon(Icons.restart_alt,
                                color: Colors.grey),
                            label: Text(
                              getText(lang, 'notif_reset_default'),
                              style: const TextStyle(color: Colors.grey),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
