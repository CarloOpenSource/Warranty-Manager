import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:package_info_plus/package_info_plus.dart';

import 'Helpers/abi_helper.dart';
import 'Helpers/connectivity_helper.dart';

/// Eine APK-Datei aus einem GitHub-Release.
class UpdateApkAsset {
  final String name;
  final String url;
  final int size;
  final String? sha256;

  const UpdateApkAsset({
    required this.name,
    required this.url,
    required this.size,
    this.sha256,
  });
}

class UpdateInfo {
  final String version;
  final String tag;
  final bool isBeta;
  final String releaseUrl;
  final String? apkUrl;
  final String? apkName;
  final int apkSize;
  final String? apkSha256;

  /// Build-Nummer aus dem Release-Namen/Tag (falls angegeben, z. B. „+24").
  final int? buildNumber;
  final String notes;

  const UpdateInfo({
    required this.version,
    required this.tag,
    required this.isBeta,
    required this.releaseUrl,
    this.apkUrl,
    this.apkName,
    this.apkSize = 0,
    this.apkSha256,
    this.buildNumber,
    this.notes = '',
  });

  /// Größe des Downloads in MB, z. B. „64.6 MB".
  String get apkSizeLabel =>
      apkSize <= 0 ? '' : '${(apkSize / 1024 / 1024).toStringAsFixed(1)} MB';
}

enum ApkDownloadError {
  none,
  noCompatibleAsset,
  http,
  sizeMismatch,
  checksumMismatch,
  storage,
  canceled,
}

class ApkDownloadResult {
  final String? path;
  final ApkDownloadError error;

  const ApkDownloadResult.success(String this.path)
      : error = ApkDownloadError.none;

  const ApkDownloadResult.failure(this.error) : path = null;

  bool get isSuccess => path != null;
}

/// Prüft auf GitHub Releases nach Updates – nur wenn online und nur, wenn
/// der Nutzer es in den Einstellungen erlaubt hat.
class UpdateService {
  UpdateService._();

  static const String repo = 'CarloOpenSource/Warranty-Manager';

  static UpdateInfo? latest;

  static bool get hasUpdate => latest != null;

  static String get releasePageUrl => 'https://github.com/$repo/releases';

  /// Prüft die GitHub-API. [includeBeta] schließt Pre-Releases ein.
  static Future<UpdateInfo?> check({required bool includeBeta}) async {
    if (kIsWeb) return null;
    if (!await isOnline()) return null;
    final client = HttpClient();
    try {
      final uri =
          Uri.parse('https://api.github.com/repos/$repo/releases?per_page=15');
      final request = await client.getUrl(uri);
      request.headers.set('User-Agent', 'GarantieManager');
      request.headers.set('Accept', 'application/vnd.github+json');
      final response = await request.close();
      if (response.statusCode != 200) return null;
      final body = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);

      final release = decoded is List
          ? selectRelease(
              decoded
                  .whereType<Map>()
                  .map((e) => e.cast<String, dynamic>())
                  .toList(),
              includeBeta: includeBeta,
            )
          : null;
      if (release == null) return null;

      final tag = (release['tag_name'] ?? '').toString();
      final releaseName = (release['name'] ?? '').toString();
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = packageInfo.version;
      final currentVersionCode = int.tryParse(packageInfo.buildNumber) ?? 0;
      final currentBuild =
          buildNumberFromVersionCode(currentVersionCode);
      final latestBuild =
          parseBuildNumber(tag) ?? parseBuildNumber(releaseName);

      if (!isNewer(
        tag,
        currentVersion,
        latestBuild: latestBuild,
        currentBuild: currentBuild,
      )) {
        latest = null;
        return null;
      }

      final assets = <UpdateApkAsset>[];
      for (final asset in (release['assets'] as List? ?? const [])) {
        final name = (asset['name'] ?? '').toString();
        final url = asset['browser_download_url']?.toString();
        if (!name.toLowerCase().endsWith('.apk') || url == null) continue;
        assets.add(UpdateApkAsset(
          name: name,
          url: url,
          size: (asset['size'] as num?)?.toInt() ?? 0,
          sha256: _sha256FromDigest(asset['digest']),
        ));
      }

      final selected =
          selectApkAsset(abi: currentProcessAbi, assets: assets);

      final info = UpdateInfo(
        version: tag.replaceAll(RegExp(r'^[vV]'), ''),
        tag: tag,
        isBeta: release['prerelease'] == true ||
            tag.toLowerCase().contains('beta'),
        releaseUrl: (release['html_url'] ?? releasePageUrl).toString(),
        apkUrl: selected?.url,
        apkName: selected?.name,
        apkSize: selected?.size ?? 0,
        apkSha256: selected?.sha256,
        buildNumber: latestBuild,
        notes: (release['body'] ?? '').toString(),
      );
      latest = info;
      return info;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Wählt den neuesten passenden App-Release aus der GitHub-Liste.
  ///
  /// Releases ohne APK-Assets (z. B. die OCR-Modelle) werden ignoriert.
  /// [includeBeta] false → nur stabile Releases (kein Pre-Release und kein
  /// Beta/Alpha/RC-Tag); true → auch Vorabversionen (neueste zuerst).
  static Map<String, dynamic>? selectRelease(
    List<Map<String, dynamic>> releases, {
    required bool includeBeta,
  }) {
    for (final release in releases) {
      if (release['draft'] == true) continue;
      final tag = (release['tag_name'] ?? '').toString();
      if (!includeBeta &&
          (release['prerelease'] == true || _betaIndex(tag) != 999)) {
        continue;
      }
      final hasApk = (release['assets'] as List? ?? const []).any((asset) {
        final name = asset is Map ? (asset['name'] ?? '').toString() : '';
        return name.toLowerCase().endsWith('.apk');
      });
      if (!hasApk) continue;
      return release;
    }
    return null;
  }

  /// Wählt aus den Release-Assets die zur Prozess-ABI passende APK.
  ///
  /// Reihenfolge: exakt passende ABI → zweite kompatible ABI (z. B. arm64 →
  /// armeabi-v7a) → Universal-APK nur für arm64. Nie eine inkompatible APK.
  static UpdateApkAsset? selectApkAsset({
    required ProcessAbi abi,
    required List<UpdateApkAsset> assets,
  }) {
    if (assets.isEmpty || abi == ProcessAbi.unknown) return null;
    final byName = <String, UpdateApkAsset>{
      for (final a in assets) a.name.toLowerCase(): a,
    };

    UpdateApkAsset? find(ProcessAbi candidate) {
      final exact = candidate.apkAssetName;
      if (exact != null) {
        final hit = byName[exact.toLowerCase()];
        if (hit != null) return hit;
      }
      // Ältere Release-Namen: über Namensbestandteile suchen.
      for (final keyword in abiKeywords(candidate)) {
        for (final asset in assets) {
          final name = asset.name.toLowerCase();
          if (name.endsWith('.apk') && name.contains(keyword)) return asset;
        }
      }
      return null;
    }

    for (final candidate in abi.compatibleAbis) {
      final hit = find(candidate);
      if (hit != null) return hit;
    }
    // Universal-APK nur, wenn kein ABI-Asset vorhanden ist und arm64 läuft.
    // Ältere Releases haben genau eine APK ohne ABI im Namen – sie wird wie
    // die Universal-APK behandelt (nur arm64, nie für andere ABIs).
    if (abi.isArm64) {
      final universal = byName['app-release.apk'];
      if (universal != null) return universal;
      if (assets.length == 1 && !_looksAbiSpecific(assets.first.name)) {
        return assets.first;
      }
    }
    return null;
  }

  static bool _looksAbiSpecific(String name) {
    final lower = name.toLowerCase();
    for (final abi in ProcessAbi.values) {
      for (final keyword in abiKeywords(abi)) {
        if (lower.contains(keyword)) return true;
      }
    }
    return false;
  }

  /// Namensbestandteile der ABI-APKs (Flutter-Standard: `app-<abi>-release.apk`).
  static List<String> abiKeywords(ProcessAbi abi) {
    switch (abi) {
      case ProcessAbi.arm64V8a:
        return const ['arm64-v8a', 'arm64', 'aarch64'];
      case ProcessAbi.armeabiV7a:
        return const ['armeabi-v7a', 'armeabi', 'armv7'];
      case ProcessAbi.x86_64:
        return const ['x86_64'];
      case ProcessAbi.x86:
        return const ['x86'];
      case ProcessAbi.unknown:
        return const [];
    }
  }

  /// Build-Nummer aus dem versionCode.
  ///
  /// Split-APKs haben ABI-Offsets (armeabi +1000, arm64 +2000, x86_64 +4000).
  /// Der Offset wird herausgerechnet – 2023 → 23. Setzt Build-Nummern
  /// kleiner als 1000 voraus (Flutter-Standard).
  static int buildNumberFromVersionCode(int versionCode) {
    if (versionCode <= 0) return 0;
    return versionCode % 1000;
  }

  /// Liest eine Build-Nummer aus Tag/Release-Name, z. B. „V1.5.0+24",
  /// „V1.5.0 build 24" oder „V1.5.0 (24)". Sonst null.
  static int? parseBuildNumber(String text) {
    final lower = text.toLowerCase();
    final match =
        RegExp(r'(?:\+|build[ ._-]*|\()\s*(\d{1,4})\s*\)?').firstMatch(lower);
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  static String? _sha256FromDigest(Object? digest) {
    final value = digest?.toString().toLowerCase().trim() ?? '';
    if (!value.startsWith('sha256:')) return null;
    final hash = value.substring(7);
    return RegExp(r'^[0-9a-f]{64}$').hasMatch(hash) ? hash : null;
  }

  /// Vergleicht z. B. „v1.5.0" mit „1.4.0" (Suffixe wie -beta zählen nicht
  /// als neuer als die stabile Basisversion).
  ///
  /// Sind Version und Beta-Index gleich, entscheidet die Build-Nummer
  /// (falls auf beiden Seiten bekannt).
  static bool isNewer(
    String latestTag,
    String currentVersion, {
    int? latestBuild,
    int? currentBuild,
  }) {
    final l = _parse(latestTag);
    final c = _parse(currentVersion);
    for (var i = 0; i < 3; i++) {
      if (l[i] != c[i]) return l[i] > c[i];
    }
    // Gleiche Basisversion: Beta-Index vergleichen. So werden auch neue
    // Beta-Versionen erkannt (V1.4Beta3 > V1.4Beta2), eine Beta aber nie
    // gegenüber derselben stabilen Version angeboten.
    final latestBeta = _betaIndex(latestTag);
    final currentBeta = _betaIndex(currentVersion);
    if (latestBeta != currentBeta) return latestBeta > currentBeta;
    if (latestBuild != null && currentBuild != null) {
      return latestBuild > currentBuild;
    }
    return false;
  }

  /// Index einer Vorabversion ("V1.4Beta2" → 2). Stabile Version = 999.
  static int _betaIndex(String version) {
    final lower = version.toLowerCase();
    final m = RegExp(r'(?:beta|alpha|rc|pre)[ .\-_]*(\d+)').firstMatch(lower);
    if (m != null) return int.tryParse(m.group(1)!) ?? 0;
    if (RegExp(r'beta|alpha|rc|pre|dev').hasMatch(lower)) return 0;
    return 999;
  }

  static List<int> _parse(String version) {
    // Suffixe wie "Beta2", "-rc1", "alpha" abschneiden: V1.4Beta2 ist 1.4.0,
    // nicht 1.4.2 – die Zahl hinter "Beta" ist keine Patch-Version.
    final base = version
        .toLowerCase()
        .split(RegExp(r'beta|alpha|rc|pre|dev|hotfix'))
        .first;
    final nums = RegExp(r'\d+')
        .allMatches(base)
        .take(3)
        .map((m) => int.parse(m.group(0)!))
        .toList();
    while (nums.length < 3) {
      nums.add(0);
    }
    return nums;
  }

  /// Lädt die passende APK in einen Temp-Ordner. [onProgress] liefert 0..1.
  ///
  /// Nach dem Download werden Dateigröße und (falls im Release vorhanden)
  /// die SHA-256-Prüfsumme kontrolliert, bevor die Installation startet.
  static Future<ApkDownloadResult> downloadApk(
    UpdateInfo info, {
    void Function(double)? onProgress,
    bool Function()? isCanceled,
  }) async {
    final url = info.apkUrl;
    if (url == null) {
      return const ApkDownloadResult.failure(
          ApkDownloadError.noCompatibleAsset);
    }
    if (kIsWeb) {
      return const ApkDownloadResult.failure(ApkDownloadError.http);
    }
    final client = HttpClient();
    File? file;
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('User-Agent', 'GarantieManager');
      request.followRedirects = true;
      final response = await request.close();
      if (response.statusCode != 200) {
        return const ApkDownloadResult.failure(ApkDownloadError.http);
      }
      final total = response.contentLength;
      final dir = Directory.systemTemp.createTempSync('update_');
      file = File(
          '${dir.path}/${info.apkName ?? 'garantiemanager-${info.version}.apk'}');
      final sink = file.openWrite();
      var received = 0;
      var canceled = false;
      try {
        await for (final chunk in response) {
          if (isCanceled?.call() ?? false) {
            canceled = true;
            break;
          }
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) onProgress?.call(received / total);
        }
      } finally {
        await sink.close();
      }
      if (canceled) {
        await _deleteQuietly(file);
        return const ApkDownloadResult.failure(ApkDownloadError.canceled);
      }

      if (info.apkSize > 0 && await file.length() != info.apkSize) {
        await _deleteQuietly(file);
        return const ApkDownloadResult.failure(
            ApkDownloadError.sizeMismatch);
      }
      // SHA-256 prüfen (GitHub liefert den Asset-Digest).
      final expected = info.apkSha256;
      if (expected != null && expected.isNotEmpty) {
        final digest = await sha256.bind(file.openRead()).first;
        if (digest.toString().toLowerCase() != expected.toLowerCase()) {
          await _deleteQuietly(file);
          return const ApkDownloadResult.failure(
              ApkDownloadError.checksumMismatch);
        }
      }
      return ApkDownloadResult.success(file.path);
    } on FileSystemException {
      if (file != null) await _deleteQuietly(file);
      return const ApkDownloadResult.failure(ApkDownloadError.storage);
    } catch (_) {
      if (file != null) await _deleteQuietly(file);
      return const ApkDownloadResult.failure(ApkDownloadError.http);
    } finally {
      client.close();
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Löscht heruntergeladene Update-APKs früherer Sitzungen.
  ///
  /// Es werden ausschliesslich die eigenen `update_*`-Ordner im Temp-
  /// Verzeichnis entfernt – keine anderen temporären Dateien (Erinnerungen,
  /// Bilder, OCR-Debug usw.) werden angefasst.
  static Future<void> cleanupDownloadedApks() async {
    if (kIsWeb) return;
    try {
      final temp = Directory.systemTemp;
      if (!await temp.exists()) return;
      await for (final entity in temp.list()) {
        if (entity is! Directory) continue;
        final name = entity.uri.pathSegments
            .where((s) => s.isNotEmpty)
            .last;
        if (!name.startsWith('update_')) continue;
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }
}
