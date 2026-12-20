import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:package_info_plus/package_info_plus.dart';

import 'Helpers/abi_helper.dart';
import 'Helpers/connectivity_helper.dart';

/// Eine gefundene neue Version.
class UpdateInfo {
  final String version;
  final String tag;
  final bool isBeta;
  final String releaseUrl;
  final String? apkUrl;
  final String notes;

  const UpdateInfo({
    required this.version,
    required this.tag,
    required this.isBeta,
    required this.releaseUrl,
    this.apkUrl,
    this.notes = '',
  });
}

/// Prüft auf GitHub Releases nach Updates – nur wenn online und nur, wenn
/// der Nutzer es in den Einstellungen erlaubt hat.
class UpdateService {
  UpdateService._();

  static const String repo = 'CarloOpenSource/Warranty-Manager';

  static UpdateInfo? latest;

  static bool get hasUpdate => latest != null;

  /// Prüft die GitHub-API. [includeBeta] schließt Pre-Releases ein.
  static Future<UpdateInfo?> check({required bool includeBeta}) async {
    if (kIsWeb) return null;
    if (!await isOnline()) return null;
    final client = HttpClient();
    try {
      final uri = includeBeta
          ? Uri.parse('https://api.github.com/repos/$repo/releases?per_page=15')
          : Uri.parse('https://api.github.com/repos/$repo/releases/latest');
      final request = await client.getUrl(uri);
      request.headers.set('User-Agent', 'GarantieManager');
      request.headers.set('Accept', 'application/vnd.github+json');
      final response = await request.close();
      if (response.statusCode != 200) return null;
      final body = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);

      Map<String, dynamic>? release;
      if (includeBeta) {
        for (final r in decoded as List) {
          if (r is Map && r['draft'] != true) {
            release = r.cast<String, dynamic>();
            break;
          }
        }
      } else if (decoded is Map<String, dynamic>) {
        release = decoded;
      }
      if (release == null) return null;

      final tag = (release['tag_name'] ?? '').toString();
      final current = (await PackageInfo.fromPlatform()).version;
      if (!isNewer(tag, current)) {
        latest = null;
        return null;
      }

      String? apkUrl;
      final apkAssets = <String, String>{};
      for (final asset in (release['assets'] as List? ?? const [])) {
        final name = (asset['name'] ?? '').toString();
        final url = asset['browser_download_url']?.toString();
        if (name.endsWith('.apk') && url != null) {
          apkAssets[name.toLowerCase()] = url;
          apkUrl ??= url;
        }
      }
      // Pro ABI veröffentlichte APKs: passendes Asset bevorzugen, damit auf
      // armeabi-v7a/x86_64 nicht versehentlich die arm64-APK geladen wird.
      if (apkAssets.length > 1) {
        final abi = _currentAbiKeyword();
        if (abi != null) {
          for (final entry in apkAssets.entries) {
            if (entry.key.contains(abi)) {
              apkUrl = entry.value;
              break;
            }
          }
        }
      }

      final info = UpdateInfo(
        version: tag.replaceAll(RegExp(r'^[vV]'), ''),
        tag: tag,
        isBeta: release['prerelease'] == true ||
            tag.toLowerCase().contains('beta'),
        releaseUrl: (release['html_url'] ?? 'https://github.com/$repo/releases')
            .toString(),
        apkUrl: apkUrl,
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

  /// Vergleichs-String für ABI-spezifische APK-Namen (z. B. „arm64").
  static String? _currentAbiKeyword() {
    if (kIsWeb) return null;
    return currentAbiKeyword;
  }

  /// Vergleicht z. B. „v1.5.0" mit „1.4.0" (Suffixe wie -beta zählen nicht
  /// als neuer als die stabile Basisversion).
  static bool isNewer(String latestTag, String currentVersion) {
    final l = _parse(latestTag);
    final c = _parse(currentVersion);
    for (var i = 0; i < 3; i++) {
      if (l[i] != c[i]) return l[i] > c[i];
    }
    // Gleiche Basisversion: Beta-Index vergleichen. So werden auch neue
    // Beta-Versionen erkannt (V1.4Beta3 > V1.4Beta2), eine Beta aber nie
    // gegenüber derselben stabilen Version angeboten.
    return _betaIndex(latestTag) > _betaIndex(currentVersion);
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

  /// Lädt die APK in einen Temp-Ordner. [onProgress] liefert 0..1.
  static Future<String?> downloadApk(UpdateInfo info,
      {void Function(double)? onProgress}) async {
    final url = info.apkUrl;
    if (url == null || kIsWeb) return null;
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('User-Agent', 'GarantieManager');
      request.followRedirects = true;
      final response = await request.close();
      if (response.statusCode != 200) return null;
      final total = response.contentLength;
      final dir = Directory.systemTemp.createTempSync('update_');
      final file = File('${dir.path}/garantiemanager-${info.version}.apk');
      final sink = file.openWrite();
      var received = 0;
      await for (final chunk in response) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) onProgress?.call(received / total);
      }
      await sink.close();
      return file.path;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }
}
