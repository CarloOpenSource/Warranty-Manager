import 'dart:convert';

/// Decodes a stored device list (the `gerate_liste` prefs value: a
/// JSON array of flat string maps).
///
/// Returns null when [raw] is missing or unreadable, so callers can
/// fall back to a backup copy instead of treating the list as empty.
List<Map<String, String>>? decodeDeviceList(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final dynamic decoded = jsonDecode(raw);
    if (decoded is! List) return null;
    return decoded
        .whereType<Map>()
        .map((item) => Map<String, String>.from(item
            .map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''))))
        .toList();
  } catch (_) {
    return null;
  }
}
