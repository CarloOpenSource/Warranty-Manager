import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:package_info_plus/package_info_plus.dart';

import 'package:garantiemanager/utils/abi_helper.dart';
import 'package:garantiemanager/utils/connectivity_helper.dart';

/// An APK file from a GitHub release.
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

  /// Build number from the release name/tag (if given, e.g. „+24").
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

  /// Download size in MB, e.g. „64.6 MB".
  String get apkSizeLabel =>
      apkSize <= 0 ? '' : '${(apkSize / 1024 / 1024).toStringAsFixed(1)} MB';
}

enum ApkDownloadError {
  none,
  noCompatibleAsset,
  http,
  sizeMismatch,
  checksumMismatch,
  checksumUnavailable,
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

/// Checks GitHub releases for updates – only when online and only if
/// the user has allowed it in the settings.
class UpdateService {
  UpdateService._();

  static const String repo = 'CarloOpenSource/Warranty-Manager';

  static UpdateInfo? latest;

  /// True when the most recent [check] failed (offline, timeout,
  /// rate limit, server error) – as opposed to "no newer version".
  static bool lastCheckError = false;

  static String? _etag;
  static String? _cachedReleasesBody;

  static bool get hasUpdate => latest != null;

  static String get releasePageUrl => 'https://github.com/$repo/releases';

  /// Queries the GitHub API. [includeBeta] includes pre-releases.
  static Future<UpdateInfo?> check({required bool includeBeta}) async {
    if (kIsWeb) return null;
    lastCheckError = false;
    if (!await isOnline()) {
      lastCheckError = true;
      return null;
    }
    final client = HttpClient();
    try {
      final uri =
          Uri.parse('https://api.github.com/repos/$repo/releases?per_page=15');
      String? body;
      // Retry once on rate limiting / server errors; use ETag caching so
      // repeated checks do not burn through the API rate limit.
      for (var attempt = 0; attempt < 2; attempt++) {
        final request = await client
            .getUrl(uri)
            .timeout(const Duration(seconds: 15));
        request.headers.set('User-Agent', 'GarantieManager');
        request.headers.set('Accept', 'application/vnd.github+json');
        if (_etag != null) request.headers.set('If-None-Match', _etag!);
        final response =
            await request.close().timeout(const Duration(seconds: 15));
        if (response.statusCode == 304 && _cachedReleasesBody != null) {
          body = _cachedReleasesBody;
          break;
        }
        if (response.statusCode != 200) {
          if (attempt == 0 &&
              (response.statusCode == 429 || response.statusCode >= 500)) {
            await response
                .transform(utf8.decoder)
                .join()
                .catchError((_) => '');
            await Future.delayed(const Duration(seconds: 1));
            continue;
          }
          lastCheckError = true;
          return null;
        }
        body = await response
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 15));
        _etag = response.headers.value(HttpHeaders.etagHeader);
        _cachedReleasesBody = body;
        break;
      }
      if (body == null) {
        lastCheckError = true;
        return null;
      }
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
      lastCheckError = true;
      return null;
    } finally {
      client.close();
    }
  }

  /// Selects the highest matching app release from the GitHub list.
  ///
  /// Releases without APK assets (e.g. the OCR models) are ignored.
  /// [includeBeta] false → stable releases only (no pre-release and no
  /// beta/alpha/RC tag); true → pre-release versions are also eligible.
  /// The highest version wins – not merely the first match – so a later
  /// created hotfix release cannot hide a newer version below it.
  static Map<String, dynamic>? selectRelease(
    List<Map<String, dynamic>> releases, {
    required bool includeBeta,
  }) {
    Map<String, dynamic>? best;
    var bestTag = '';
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
      if (best == null || isNewer(tag, bestTag)) {
        best = release;
        bestTag = tag;
      }
    }
    return best;
  }

  /// Selects the APK from the release assets that matches the process ABI.
  ///
  /// Order: exact ABI match → second compatible ABI (e.g. arm64 →
  /// armeabi-v7a) → universal APK only for arm64. Never an incompatible APK.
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
      // Older release names: search by name components.
      for (final keyword in abiKeywords(candidate)) {
        for (final asset in assets) {
          final name = asset.name.toLowerCase();
          // "x86" must not match the x86_64 asset.
          if (candidate == ProcessAbi.x86 &&
              (name.contains('x86_64') || name.contains('x86-64'))) {
            continue;
          }
          if (name.endsWith('.apk') && name.contains(keyword)) return asset;
        }
      }
      return null;
    }

    for (final candidate in abi.compatibleAbis) {
      final hit = find(candidate);
      if (hit != null) return hit;
    }
    // Universal APK only if no ABI-specific asset exists and arm64 is running.
    // Older releases have exactly one APK without an ABI in the name – it is
    // treated like the universal APK (arm64 only, never for other ABIs).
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

  /// Name components of the ABI APKs (Flutter default: `app-<abi>-release.apk`).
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

  /// Build number derived from the versionCode.
  ///
  /// Split APKs have ABI offsets (armeabi +1000, arm64 +2000, x86_64 +4000).
  /// The offset is subtracted – 2023 → 23. Assumes build numbers
  /// smaller than 1000 (Flutter default).
  static int buildNumberFromVersionCode(int versionCode) {
    if (versionCode <= 0) return 0;
    return versionCode % 1000;
  }

  /// Reads a build number from a tag/release name, e.g. „V1.5.0+24",
  /// „V1.5.0 build 24" or „V1.5.0 (24)". Returns null otherwise.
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

  /// Compares e.g. „v1.5.0" with „1.4.0" (suffixes like -beta do not count
  /// as newer than the stable base version).
  ///
  /// If version and beta index are equal, the build number decides
  /// (if known on both sides).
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
    // Same base version: compare the beta index. This way new beta
    // versions are also detected (V1.4Beta3 > V1.4Beta2), while a beta is
    // never offered against the same stable version.
    final latestBeta = _betaIndex(latestTag);
    final currentBeta = _betaIndex(currentVersion);
    if (latestBeta != currentBeta) return latestBeta > currentBeta;
    if (latestBuild != null && currentBuild != null) {
      return latestBuild > currentBuild;
    }
    return false;
  }

  /// Index of a pre-release ("V1.4Beta2" → 2). Stable version = 999.
  static int _betaIndex(String version) {
    final lower = version.toLowerCase();
    final m = RegExp(r'(?:beta|alpha|rc|pre)[ .\-_]*(\d+)').firstMatch(lower);
    if (m != null) return int.tryParse(m.group(1)!) ?? 0;
    if (RegExp(r'beta|alpha|rc|pre|dev').hasMatch(lower)) return 0;
    return 999;
  }

  static List<int> _parse(String version) {
    // Strip suffixes like "Beta2", "-rc1", "alpha": V1.4Beta2 is 1.4.0,
    // not 1.4.2 – the number after "Beta" is not a patch version.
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

  /// Downloads the matching APK into a temp folder. [onProgress] reports 0..1.
  ///
  /// After the download, the file size and (if available in the release)
  /// the SHA-256 checksum are verified before the installation starts.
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
      final request =
          await client.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 30));
      request.headers.set('User-Agent', 'GarantieManager');
      request.followRedirects = true;
      final response =
          await request.close().timeout(const Duration(seconds: 30));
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
        // Abort when the connection stalls (no data for 30 s).
        await for (final chunk
            in response.timeout(const Duration(seconds: 30))) {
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
      // Verify the SHA-256 checksum. The digest is mandatory: without a
      // checksum the download cannot be trusted, so abort instead of
      // installing an unverified APK.
      final expected = info.apkSha256;
      if (expected == null || expected.isEmpty) {
        await _deleteQuietly(file);
        return const ApkDownloadResult.failure(
            ApkDownloadError.checksumUnavailable);
      }
      final digest = await sha256.bind(file.openRead()).first;
      if (digest.toString().toLowerCase() != expected.toLowerCase()) {
        await _deleteQuietly(file);
        return const ApkDownloadResult.failure(
            ApkDownloadError.checksumMismatch);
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

  /// Deletes update APKs downloaded in earlier sessions.
  ///
  /// Only our own `update_*` folders in the temp directory are removed –
  /// no other temporary files (reminders, images, OCR debug etc.) are touched.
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
        // Grace period: a folder from the last hour may hold an APK
        // downloaded just before an app restart – keep it for now.
        try {
          final modified = (await entity.stat()).modified;
          if (DateTime.now().difference(modified) <
              const Duration(hours: 1)) {
            continue;
          }
        } catch (_) {}
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }
}
