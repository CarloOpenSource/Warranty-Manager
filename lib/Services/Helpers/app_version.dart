import 'package:package_info_plus/package_info_plus.dart';

/// Anzeige-Version für Einstellungen und Update-Bereich.
///
/// Standard: `V1.4.0`. Ist die installierte Version eine Vorabversion
/// (Format `1.4.0-Beta.3+24`), wird sie vollständig inkl. Build-Nummer
/// angezeigt: `V1.4.0-Beta.3+24`.
String displayVersion(PackageInfo info) {
  final version = info.version;
  final build = info.buildNumber;
  if (RegExp(r'beta|alpha|rc', caseSensitive: false).hasMatch(version)) {
    return 'V$version${build.isEmpty ? '' : '+$build'}';
  }
  return 'V$version';
}
