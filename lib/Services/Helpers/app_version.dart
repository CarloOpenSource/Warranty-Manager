import 'package:package_info_plus/package_info_plus.dart';

/// Display version for the settings and update section, e.g.
/// “V1.4.0” or “V1.4.0 Beta 4”.
String displayVersion(PackageInfo info) {
  return 'V${_normalizeVersionName(info.version)}';
}

/// Build number for display.
///
/// Split APKs carry ABI offsets in the versionCode (+1000/+2000/+4000) –
/// only the base build is shown (versionCode % 1000).
String displayBuildNumber(PackageInfo info) {
  final code = int.tryParse(info.buildNumber);
  if (code == null || code <= 0) return info.buildNumber;
  return (code % 1000).toString();
}

/// “V1.4.0 Beta 4 · Build 34”
String displayVersionWithBuild(PackageInfo info) =>
    '${displayVersion(info)} · Build ${displayBuildNumber(info)}';

/// `1.4.0-beta.4` / `1.4.0-Beta.4` / `1.4.0Beta4` → `1.4.0 Beta 4`.
String _normalizeVersionName(String version) {
  final match = RegExp(r'^(.*?)[-_. ]?(beta|alpha|rc)[-_. ]?(\d+)$',
          caseSensitive: false)
      .firstMatch(version.trim());
  if (match == null) return version;
  final base = match.group(1)!.replaceAll(RegExp(r'[-_. ]+$'), '');
  final label = switch (match.group(2)!.toLowerCase()) {
    'beta' => 'Beta',
    'alpha' => 'Alpha',
    _ => 'RC',
  };
  return '$base $label ${match.group(3)}';
}
