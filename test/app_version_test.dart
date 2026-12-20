import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/Helpers/app_version.dart';
import 'package:package_info_plus/package_info_plus.dart';

PackageInfo _info(String version, String build) => PackageInfo(
      appName: 'Garantie Manager',
      packageName: 'com.warrantymanager.ch2026',
      version: version,
      buildNumber: build,
    );

void main() {
  test('stabile Version', () {
    final info = _info('1.4.0', '23');
    expect(displayVersion(info), 'V1.4.0');
    expect(displayBuildNumber(info), '23');
    expect(displayVersionWithBuild(info), 'V1.4.0 · Build 23');
  });

  test('Beta-Version: lesbarer Name mit Build-Nummer', () {
    final info = _info('1.4.0-beta.4', '2034');
    expect(displayVersion(info), 'V1.4.0 Beta 4');
    // ABI-Offset (+2000) wird nicht angezeigt.
    expect(displayBuildNumber(info), '34');
    expect(displayVersionWithBuild(info), 'V1.4.0 Beta 4 · Build 34');
  });

  test('andere Beta-Schreibweisen werden erkannt', () {
    expect(displayVersion(_info('1.4.0-Beta.2', '1023')), 'V1.4.0 Beta 2');
    expect(displayVersion(_info('1.4.0Beta4', '24')), 'V1.4.0 Beta 4');
    expect(displayVersion(_info('2.0.0-rc.1', '25')), 'V2.0.0 RC 1');
  });

  test('32-bit-Split: Build-Nummer ohne Offset', () {
    expect(displayBuildNumber(_info('1.4.0', '1025')), '25');
    expect(displayBuildNumber(_info('1.4.0', '4025')), '25');
  });

  test('Build-Nummer folgt der pubspec (+N)', () {
    // 1.4.0+25 → Build 25 (arm64-Split: versionCode 2025)
    expect(displayVersionWithBuild(_info('1.4.0', '2025')),
        'V1.4.0 · Build 25');
  });
}
