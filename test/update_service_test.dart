import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/utils/abi_types.dart';
import 'package:garantiemanager/services/update_service.dart';

UpdateApkAsset _asset(String name, {int size = 1000}) => UpdateApkAsset(
      name: name,
      url: 'https://example.com/$name',
      size: size,
    );

const _arm64Apk = 'app-arm64-v8a-release.apk';
const _v7aApk = 'app-armeabi-v7a-release.apk';
const _x64Apk = 'app-x86_64-release.apk';
const _universalApk = 'app-release.apk';

void main() {
  test('Versionsvergleich', () {
    expect(UpdateService.isNewer('v1.5.0', '1.4.0'), isTrue);
    expect(UpdateService.isNewer('1.4.1', '1.4.0'), isTrue);
    expect(UpdateService.isNewer('v1.4.0', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('v1.4.0-beta.2', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('V1.4Beta2', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('V1.4Beta1', '1.4.0'), isFalse);
    // Neue Beta-Versionen werden erkannt, wenn die installierte Version
    // ebenfalls eine Beta ist (Beta-Index im Versionsnamen).
    expect(UpdateService.isNewer('V1.4Beta3', '1.4.0-beta.2'), isTrue);
    expect(UpdateService.isNewer('V1.4Beta2', '1.4.0-beta.1'), isTrue);
    expect(UpdateService.isNewer('V1.4Beta2', '1.4.0-beta.2'), isFalse);
    // Stabile Version ist neuer als dieselbe Basis-Beta.
    expect(UpdateService.isNewer('V1.4.0', '1.4.0-beta.2'), isTrue);
    expect(UpdateService.isNewer('V1.4.0', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('V1.4.1', '1.4.0'), isTrue);
    expect(UpdateService.isNewer('v1.3.9', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('V2.0', '1.4.0'), isTrue);
    expect(UpdateService.isNewer('latest', '1.4.0'), isFalse);
  });

  test('Build-Nummer: ABI-Offset wird herausgerechnet', () {
    // Universal
    expect(UpdateService.buildNumberFromVersionCode(23), 23);
    // Split-APKs: armeabi +1000, arm64 +2000, x86_64 +4000
    expect(UpdateService.buildNumberFromVersionCode(1023), 23);
    expect(UpdateService.buildNumberFromVersionCode(2023), 23);
    expect(UpdateService.buildNumberFromVersionCode(4023), 23);
    expect(UpdateService.buildNumberFromVersionCode(0), 0);
    expect(UpdateService.buildNumberFromVersionCode(-1), 0);
  });

  test('Build-Nummer aus Release-Tag/-Namen lesen', () {
    expect(UpdateService.parseBuildNumber('V1.5.0+24'), 24);
    expect(UpdateService.parseBuildNumber('V1.5.0 build 24'), 24);
    expect(UpdateService.parseBuildNumber('V1.5.0 (24)'), 24);
    expect(UpdateService.parseBuildNumber('V1.4.0'), isNull);
    expect(UpdateService.parseBuildNumber('V1.4Beta2'), isNull);
  });

  test('Gleiche Version, höhere Build-Nummer ist ein Update', () {
    expect(
        UpdateService.isNewer('V1.4.0', '1.4.0',
            latestBuild: 24, currentBuild: 23),
        isTrue);
    expect(
        UpdateService.isNewer('V1.4.0', '1.4.0',
            latestBuild: 23, currentBuild: 23),
        isFalse);
    expect(
        UpdateService.isNewer('V1.4.0', '1.4.0',
            latestBuild: 22, currentBuild: 23),
        isFalse);
    // Ohne bekannte Remote-Build-Nummer bleibt es beim Versionsvergleich.
    expect(UpdateService.isNewer('V1.4.0', '1.4.0', currentBuild: 23),
        isFalse);
    // Ältere Version mit höherer Build-Nummer bleibt älter.
    expect(
        UpdateService.isNewer('V1.3.9', '1.4.0',
            latestBuild: 99, currentBuild: 23),
        isFalse);
  });

  group('APK-Auswahl nach Prozess-ABI', () {
    final all = [
      _asset(_arm64Apk),
      _asset(_v7aApk),
      _asset(_x64Apk),
      _asset(_universalApk),
    ];

    test('arm64 → arm64-APK', () {
      expect(
          UpdateService.selectApkAsset(abi: ProcessAbi.arm64V8a, assets: all)
              ?.name,
          _arm64Apk);
    });

    test('32-bit-Prozess auf arm64-Gerät → v7a-APK', () {
      expect(
          UpdateService.selectApkAsset(
                  abi: ProcessAbi.armeabiV7a, assets: all)
              ?.name,
          _v7aApk);
    });

    test('x86_64 → x86_64-APK', () {
      expect(
          UpdateService.selectApkAsset(abi: ProcessAbi.x86_64, assets: all)
              ?.name,
          _x64Apk);
    });

    test('arm64 ohne arm64-Asset → v7a als zweite kompatible ABI', () {
      final assets = [_asset(_v7aApk), _asset(_x64Apk)];
      expect(
          UpdateService.selectApkAsset(abi: ProcessAbi.arm64V8a, assets: assets)
              ?.name,
          _v7aApk);
    });

    test('32-bit-Prozess bekommt nie die arm64-APK', () {
      final assets = [_asset(_arm64Apk)];
      expect(
          UpdateService.selectApkAsset(
              abi: ProcessAbi.armeabiV7a, assets: assets),
          isNull);
    });

    test('Universal nur für arm64 und nur ohne ABI-Asset', () {
      expect(
          UpdateService.selectApkAsset(
                  abi: ProcessAbi.arm64V8a, assets: [_asset(_universalApk)])
              ?.name,
          _universalApk);
      expect(
          UpdateService.selectApkAsset(
              abi: ProcessAbi.armeabiV7a, assets: [_asset(_universalApk)]),
          isNull);
      // ABI-Asset vorhanden → Universal wird nicht gewählt.
      expect(
          UpdateService.selectApkAsset(abi: ProcessAbi.arm64V8a, assets: [
            _asset(_universalApk),
            _asset(_arm64Apk),
          ])?.name,
          _arm64Apk);
    });

    test('einzelne generische APK (alte Releases) nur für arm64', () {
      final assets = [_asset('Warranty-Manager-Beta.2.apk')];
      expect(
          UpdateService.selectApkAsset(abi: ProcessAbi.arm64V8a, assets: assets)
              ?.name,
          'Warranty-Manager-Beta.2.apk');
      expect(
          UpdateService.selectApkAsset(
              abi: ProcessAbi.armeabiV7a, assets: assets),
          isNull);
      // Ein einzelnes x86_64-Asset ist keine Universal-APK.
      expect(
          UpdateService.selectApkAsset(
              abi: ProcessAbi.arm64V8a,
              assets: [_asset('Warranty-Manager-x86_64.apk')]),
          isNull);
    });

    test('x86 bekommt nie die x86_64-APK', () {
      expect(
          UpdateService.selectApkAsset(
              abi: ProcessAbi.x86, assets: [_asset(_x64Apk)]),
          isNull);
    });

    test('unbekannte ABI → keine APK', () {
      expect(
          UpdateService.selectApkAsset(abi: ProcessAbi.unknown, assets: all),
          isNull);
    });

    test('keine Assets → keine APK', () {
      expect(
          UpdateService.selectApkAsset(
              abi: ProcessAbi.arm64V8a, assets: const []),
          isNull);
    });

    test('ältere/abweichende Dateinamen werden über Schlüssel gefunden', () {
      final assets = [
        _asset('Warranty-Manager-arm64-v8a.apk'),
        _asset('Warranty-Manager-armeabi-v7a.apk'),
      ];
      expect(
          UpdateService.selectApkAsset(abi: ProcessAbi.arm64V8a, assets: assets)
              ?.name,
          'Warranty-Manager-arm64-v8a.apk');
      expect(
          UpdateService.selectApkAsset(
                  abi: ProcessAbi.armeabiV7a, assets: assets)
              ?.name,
          'Warranty-Manager-armeabi-v7a.apk');
    });
  });

  group('Release-Auswahl (Update-Check)', () {
    Map<String, dynamic> release(
      String tag, {
      bool prerelease = false,
      bool draft = false,
      List<String> assets = const ['app-arm64-v8a-release.apk'],
    }) =>
        {
          'tag_name': tag,
          'prerelease': prerelease,
          'draft': draft,
          'assets': [for (final a in assets) {'name': a}],
        };

    test('OCR-Release ohne APK wird ignoriert (Beta-Kanal)', () {
      final releases = [
        release('ocr-models-v1',
            assets: ['det.onnx', 'ocr_models.json']),
        release('V1.4.0Beta4', prerelease: true),
        release('V1.4.0Beta3', prerelease: true),
      ];
      expect(
          UpdateService.selectRelease(releases, includeBeta: true)
              ?['tag_name'],
          'V1.4.0Beta4');
    });

    test('höchste Version gewinnt, nicht die erste Position', () {
      final releases = [
        release('V1.4.0Beta5', prerelease: true),
        release('V1.4.0Beta4', prerelease: true),
        release('V1.4.0'),
      ];
      // Stable V1.4.0 is newer than the same-base beta.
      expect(
          UpdateService.selectRelease(releases, includeBeta: true)
              ?['tag_name'],
          'V1.4.0');
    });

    test('später erstelltes Hotfix-Release verdeckt keine neuere Version', () {
      final releases = [
        release('V1.3.2'),
        release('V1.4.0'),
      ];
      expect(
          UpdateService.selectRelease(releases, includeBeta: false)
              ?['tag_name'],
          'V1.4.0');
    });

    test('stabiler Kanal ignoriert Pre-Releases und Beta-Tags', () {
      final releases = [
        release('ocr-models-v1', assets: ['det.onnx']),
        release('V1.4.0Beta4', prerelease: true),
        release('V1.4Beta2',
            assets: ['Warranty-Manager-Beta.2.apk']),
        release('V1.3.1', assets: ['Warranty-Manager-V.1.3.1.apk']),
      ];
      expect(
          UpdateService.selectRelease(releases, includeBeta: false)
              ?['tag_name'],
          'V1.3.1');
    });

    test('Drafts und Releases ohne APK werden übersprungen', () {
      final releases = [
        release('V1.5.0', draft: true),
        release('docs-only', assets: ['readme.pdf']),
        release('V1.4.0'),
      ];
      expect(
          UpdateService.selectRelease(releases, includeBeta: true)
              ?['tag_name'],
          'V1.4.0');
    });

    test('kein passendes App-Release → null', () {
      expect(
          UpdateService.selectRelease(
              [release('ocr-models-v1', assets: ['det.onnx'])],
              includeBeta: true),
          isNull);
      expect(UpdateService.selectRelease(const [], includeBeta: false), isNull);
    });
  });
}
