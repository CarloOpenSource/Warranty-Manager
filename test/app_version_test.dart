import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/Helpers/app_version.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  test('stabile Version: nur V + Version', () {
    final info = PackageInfo(
      appName: 'Garantie Manager',
      packageName: 'com.warrantymanager.ch2026',
      version: '1.4.0',
      buildNumber: '23',
    );
    expect(displayVersion(info), 'V1.4.0');
  });

  test('Beta-Version: vollständig mit Build-Nummer', () {
    final info = PackageInfo(
      appName: 'Garantie Manager',
      packageName: 'com.warrantymanager.ch2026',
      version: '1.4.0-beta.3',
      buildNumber: '24',
    );
    expect(displayVersion(info), 'V1.4.0-beta.3+24');
  });

  test('Beta-Schreibweise groß (Beta.2) wird erkannt', () {
    final info = PackageInfo(
      appName: 'Garantie Manager',
      packageName: 'com.warrantymanager.ch2026',
      version: '1.4.0-Beta.2',
      buildNumber: '23',
    );
    expect(displayVersion(info), 'V1.4.0-Beta.2+23');
  });
}
