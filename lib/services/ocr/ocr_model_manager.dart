import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'package:garantiemanager/utils/abi_helper.dart';
import 'package:garantiemanager/utils/connectivity_helper.dart';
import 'package:garantiemanager/utils/app_log.dart';
import 'ocr_manifest_signature.dart';

/// A single file of a model package.
class OcrModelFile {
  final String name;
  final int size;
  final String sha256;
  final String url;

  const OcrModelFile({
    required this.name,
    required this.size,
    required this.sha256,
    required this.url,
  });

  factory OcrModelFile.fromJson(Map<String, dynamic> json) => OcrModelFile(
        name: json['name']?.toString() ?? '',
        size: (json['size'] as num?)?.toInt() ?? 0,
        sha256: json['sha256']?.toString().toLowerCase() ?? '',
        url: json['url']?.toString() ?? '',
      );
}

/// A model package (e.g. "Base + Latin").
class OcrModelPackage {
  final String id;
  final String name;
  final List<String> languages;
  final String version;
  final String? requires;
  final List<OcrModelFile> files;

  const OcrModelPackage({
    required this.id,
    required this.name,
    required this.languages,
    required this.version,
    this.requires,
    required this.files,
  });

  factory OcrModelPackage.fromJson(Map<String, dynamic> json) =>
      OcrModelPackage(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        languages: (json['languages'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        version: json['version']?.toString() ?? '1.0.0',
        requires: json['requires']?.toString(),
        files: (json['files'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => OcrModelFile.fromJson(e.cast<String, dynamic>()))
            .toList(),
      );

  int get totalSize => files.fold(0, (sum, f) => sum + f.size);

  /// Size in MB, e.g. "12.9 MB".
  String get sizeLabel => '${(totalSize / 1024 / 1024).toStringAsFixed(1)} MB';
}

/// The manifest (published as a release asset).
class OcrModelManifest {
  final int schema;
  final List<OcrModelPackage> packages;

  const OcrModelManifest({required this.schema, required this.packages});

  factory OcrModelManifest.parse(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return OcrModelManifest(
      schema: (json['schema'] as num?)?.toInt() ?? 1,
      packages: (json['packages'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => OcrModelPackage.fromJson(e.cast<String, dynamic>()))
          .toList(),
    );
  }

  OcrModelPackage? packageById(String id) {
    for (final p in packages) {
      if (p.id == id) return p;
    }
    return null;
  }
}

/// Model missing during scanning.
class OcrModelMissingException implements Exception {
  final String fileName;
  const OcrModelMissingException(this.fileName);

  @override
  String toString() => 'OCR model missing: $fileName';
}

/// Download was canceled by the user.
class OcrDownloadCanceled implements Exception {
  const OcrDownloadCanceled();
}

/// No internet connection during download.
class OcrNoInternetException implements Exception {
  const OcrNoInternetException();
}

/// Checksum of the downloaded file does not match.
class OcrChecksumException implements Exception {
  final String fileName;
  const OcrChecksumException(this.fileName);
}

/// Download was incomplete (files are missing or have the wrong size).
class OcrIncompleteException implements Exception {
  const OcrIncompleteException();
}

/// Write error / not enough storage space.
class OcrStorageException implements Exception {
  final Object cause;
  const OcrStorageException(this.cause);
}

/// HTTP error during download.
class OcrHttpException implements Exception {
  final int statusCode;
  const OcrHttpException(this.statusCode);
}

/// Metadata of an installed package (version + files).
class InstalledOcrPackage {
  final String id;
  final String version;
  final Map<String, String> fileHashes;

  const InstalledOcrPackage({
    required this.id,
    required this.version,
    required this.fileHashes,
  });

  factory InstalledOcrPackage.fromJson(String id, Map<String, dynamic> json) =>
      InstalledOcrPackage(
        id: id,
        version: json['version']?.toString() ?? '',
        fileHashes: (json['files'] as Map? ?? const {}).map(
          (k, v) => MapEntry(k.toString(), v.toString().toLowerCase()),
        ),
      );

  Map<String, dynamic> toJson() => {
        'version': version,
        'files': fileHashes,
      };
}

/// Manages the separately downloaded OCR models in internal storage.
class OcrModelManager {
  OcrModelManager._();

  /// Manifest as a GitHub release asset (together with the model files).
  static const String manifestUrl =
      'https://github.com/CarloOpenSource/Warranty-Manager/releases/download/ocr-models-v1/ocr_models.json';

  /// Detached Ed25519 signature of the manifest (release asset).
  static const String manifestSignatureUrl =
      'https://github.com/CarloOpenSource/Warranty-Manager/releases/download/ocr-models-v1/ocr_models.json.sig';

  /// Public signature key (the private one is kept with the release data,
  /// generated with tool/ocr_models/sign_manifest.dart). Empty = verification off.
  static const String manifestPublicKey =
      'rnJ5m4boSRSZyEkLcTmnlJo4QCyeuNNhWBdH2Ihh7WQ=';

  static const String basePackageId = 'base_latin';
  static const String multilingualPackageId = 'multilingual';

  /// Files that are always needed for base recognition.
  static const List<String> baseRequiredFiles = [
    'det.onnx',
    'latin_rec.onnx',
    'latin_ppocr_keys_utf8.txt',
  ];

  /// Incremented on every change to the model files – the OCR engine
  /// uses this to detect that its cached models are invalid.
  static int modelsRevision = 0;

  static OcrModelManifest? _manifest;
  static Directory? _dir;
  static final Map<String, InstalledOcrPackage> _installed = {};

  /// OCR is only supported on arm64 (Android) and iOS.
  ///
  /// What matters is the ABI of the running process – an arm64 device can
  /// run the app as a 32-bit process, in which case the OCR libraries are missing.
  static bool get supportsOcr {
    if (kIsWeb) return false;
    if (Platform.isAndroid) return currentProcessAbi.isArm64;
    if (Platform.isIOS) return true;
    // Windows/Linux/macOS: no OCR plugin available.
    return false;
  }

  /// Like [supportsOcr], additionally checks whether the native OCR libraries
  /// in this APK can actually be loaded (probe load in try/catch).
  static Future<bool> canRunOcr() async {
    if (!supportsOcr) return false;
    if (!Platform.isAndroid) return true;
    return probeNativeOcrLibraries();
  }

  static Future<Directory> modelsDir() async {
    if (_dir != null) return _dir!;
    final base = await getApplicationSupportDirectory();
    final dir = Directory(path.join(base.path, 'ocr_models'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return _dir = dir;
  }

  /// Path of an installed file or null.
  static Future<String?> filePath(String name) async {
    final dir = await modelsDir();
    final file = File(path.join(dir.path, name));
    return file.existsSync() ? file.path : null;
  }

  /// Path of a required file – throws [OcrModelMissingException].
  static Future<String> requireFile(String name) async {
    final p = await filePath(name);
    if (p == null) throw OcrModelMissingException(name);
    return p;
  }


  /// Loads the manifest (with a local cache for offline cases).
  static Future<OcrModelManifest?> fetchManifest(
      {bool forceRefresh = false}) async {
    if (_manifest != null && !forceRefresh) return _manifest;
    final dir = await modelsDir();
    final cacheFile = File(path.join(dir.path, 'ocr_models.json'));

    if (!forceRefresh && cacheFile.existsSync()) {
      try {
        final cached = OcrModelManifest.parse(cacheFile.readAsStringSync());
        if (cached.packages.isNotEmpty) return _manifest = cached;
      } catch (_) {}
    }
    if (!await isOnline()) return _manifest;

    final client = HttpClient();
    try {
      final request = await client
          .getUrl(Uri.parse(manifestUrl))
          .timeout(const Duration(seconds: 15));
      request.headers.set('User-Agent', 'GarantieManager');
      request.followRedirects = true;
      final response =
          await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return _manifest;
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 15));
      // Verify the signature before the manifest is accepted and cached.
      if (!await _verifyManifest(body, client)) return _manifest;
      final manifest = OcrModelManifest.parse(body);
      await cacheFile.writeAsString(body);
      return _manifest = manifest;
    } catch (e) {
      appLogError('OcrModelManager.fetchManifest', e);
      return _manifest;
    } finally {
      client.close();
    }
  }

  /// Verifies the Ed25519 signature of the manifest (release asset `.sig`).
  static Future<bool> _verifyManifest(String body, HttpClient client) async {
    if (manifestPublicKey.isEmpty) return true;
    try {
      final request = await client
          .getUrl(Uri.parse(manifestSignatureUrl))
          .timeout(const Duration(seconds: 15));
      request.headers.set('User-Agent', 'GarantieManager');
      request.followRedirects = true;
      final response =
          await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return false;
      final signature = (await response
              .transform(utf8.decoder)
              .join()
              .timeout(const Duration(seconds: 15)))
          .trim();
      return await verifyManifestSignature(
        manifestBytes: utf8.encode(body),
        signatureBase64: signature,
        publicKeyBase64: manifestPublicKey,
      );
    } catch (_) {
      return false;
    }
  }


  /// All files of a package present (size checked – the checksum
  /// was already verified during download)?
  static Future<bool> isPackageInstalled(OcrModelPackage p) async {
    if (p.files.isEmpty) return false;
    for (final f in p.files) {
      final pth = await filePath(f.name);
      if (pth == null) return false;
      if (await File(pth).length() != f.size) return false;
    }
    return true;
  }

  /// Installed size of a package in bytes.
  static Future<int> installedSize(OcrModelPackage p) async {
    var sum = 0;
    for (final f in p.files) {
      final pth = await filePath(f.name);
      if (pth != null) sum += await File(pth).length();
    }
    return sum;
  }

  /// Is any base model installed at all?
  static Future<bool> hasBaseModels() async {
    for (final name in baseRequiredFiles) {
      if (await filePath(name) == null) return false;
    }
    return true;
  }

  /// Is the multilingual recognition model installed?
  static Future<bool> hasMultilingualModel() async {
    if (await filePath('rec.onnx') == null) return false;
    if (await filePath('ppocr_keys_v5_utf8.txt') == null) return false;
    return true;
  }

  /// Total disk space of all OCR model files.
  static Future<int> totalInstalledSize() async {
    final dir = await modelsDir();
    var sum = 0;
    try {
      for (final entry in dir.listSync()) {
        if (entry is File && !entry.path.endsWith('.json')) {
          sum += entry.lengthSync();
        }
      }
    } catch (_) {}
    return sum;
  }

  /// Version of an installed package (from the metadata), otherwise null.
  static Future<String?> installedVersion(OcrModelPackage p) async {
    if (!await isPackageInstalled(p)) return null;
    final meta = await _installedMetadata();
    return meta[p.id]?.version;
  }

  /// Does the installed package need to be updated?
  ///
  /// Compares version and file checksums from the manifest with the
  /// metadata of the installed package. Without metadata (e.g. after
  /// migration from the old APK) no update is reported.
  static Future<bool> needsUpdate(OcrModelPackage p) async {
    if (!await isPackageInstalled(p)) return false;
    final meta = await _installedMetadata();
    final installed = meta[p.id];
    if (installed == null) return false;
    if (installed.version != p.version) return true;
    for (final f in p.files) {
      final known = installed.fileHashes[f.name];
      if (known != null && known != f.sha256) return true;
    }
    return false;
  }


  static Future<File> _metaFile() async {
    final dir = await modelsDir();
    return File(path.join(dir.path, 'installed_models.json'));
  }

  static Future<Map<String, InstalledOcrPackage>> _installedMetadata(
      {bool reload = false}) async {
    if (_installed.isNotEmpty && !reload) return _installed;
    _installed.clear();
    try {
      final file = await _metaFile();
      if (file.existsSync()) {
        final json = jsonDecode(file.readAsStringSync());
        final packages = (json is Map ? json['packages'] : null) as Map?;
        if (packages != null) {
          packages.forEach((key, value) {
            if (value is Map) {
              _installed[key.toString()] = InstalledOcrPackage.fromJson(
                  key.toString(), value.cast<String, dynamic>());
            }
          });
        }
      }
    } catch (_) {}
    return _installed;
  }

  static Future<void> _saveMetadata() async {
    try {
      final file = await _metaFile();
      await file.writeAsString(jsonEncode({
        'packages': {
          for (final e in _installed.entries) e.key: e.value.toJson(),
        },
      }));
    } catch (_) {}
  }

  static Future<void> _recordInstalled(OcrModelPackage p) async {
    await _installedMetadata();
    _installed[p.id] = InstalledOcrPackage(
      id: p.id,
      version: p.version,
      fileHashes: {for (final f in p.files) f.name: f.sha256},
    );
    await _saveMetadata();
    modelsRevision++;
  }


  /// Checks the installed files against the manifest checksums.
  /// Returns the names of corrupted or missing files.
  static Future<List<String>> brokenFiles(OcrModelPackage p) async {
    final broken = <String>[];
    for (final f in p.files) {
      final pth = await filePath(f.name);
      if (pth == null) {
        broken.add(f.name);
        continue;
      }
      try {
        final digest = await sha256.bind(File(pth).openRead()).first;
        if (digest.toString().toLowerCase() != f.sha256.toLowerCase()) {
          broken.add(f.name);
        }
      } catch (_) {
        broken.add(f.name);
      }
    }
    return broken;
  }

  /// Deletes individual files of a package (e.g. corrupted ones).
  static Future<void> deleteFiles(
      OcrModelPackage p, List<String> names) async {
    for (final name in names) {
      final pth = await filePath(name);
      if (pth != null) {
        try {
          await File(pth).delete();
        } catch (_) {}
      }
    }
  }

  /// Deletes all files of a package.
  static Future<void> deletePackage(OcrModelPackage p) async {
    for (final f in p.files) {
      final pth = await filePath(f.name);
      if (pth != null) {
        try {
          await File(pth).delete();
        } catch (_) {}
      }
    }
    await _installedMetadata();
    _installed.remove(p.id);
    await _saveMetadata();
    modelsRevision++;
  }

  /// Deletes all downloaded OCR models.
  static Future<void> deleteAll() async {
    final dir = await modelsDir();
    try {
      for (final entry in dir.listSync()) {
        if (entry is File && !entry.path.endsWith('.json')) {
          try {
            entry.deleteSync();
          } catch (_) {}
        }
      }
    } catch (_) {}
    _installed.clear();
    await _saveMetadata();
    modelsRevision++;
  }


  /// Downloads all files of a package with progress and SHA-256 verification.
  ///
  /// Each file is first written as `.part`, verified and only renamed
  /// after successful verification. Canceling deletes the temporary file;
  /// a retry downloads only missing files.
  static Future<void> downloadPackage(
    OcrModelPackage p, {
    required void Function(double progress) onProgress,
    bool Function()? isCanceled,
  }) async {
    if (!await isOnline()) throw const OcrNoInternetException();

    final dir = await modelsDir();
    final total = p.files.fold<int>(0, (sum, f) => sum + f.size);
    if (total <= 0) return;

    // Check free space upfront (20 MB reserve for metadata/temp files).
    final free = await freeDiskSpace();
    if (free > 0 && free < total + 20 * 1024 * 1024) {
      throw OcrStorageException(
          'not enough space: free=$free needed=$total');
    }
    var done = 0;

    for (final f in p.files) {
      if (isCanceled?.call() ?? false) throw const OcrDownloadCanceled();

      final target = File(path.join(dir.path, f.name));
      if (target.existsSync() && target.lengthSync() == f.size) {
        done += f.size;
        onProgress(done / total);
        continue;
      }
      final temp = File('${target.path}.part');
      if (temp.existsSync()) {
        try {
          temp.deleteSync();
        } catch (_) {}
      }

      final client = HttpClient();
      var renamed = false;
      try {
        final request = await client
            .getUrl(Uri.parse(f.url))
            .timeout(const Duration(seconds: 30));
        request.headers.set('User-Agent', 'GarantieManager');
        request.followRedirects = true;
        final response =
            await request.close().timeout(const Duration(seconds: 30));
        if (response.statusCode != 200) {
          throw OcrHttpException(response.statusCode);
        }
        final sink = temp.openWrite();
        var received = 0;
        try {
          // Abort when the connection stalls (no data for 30 s).
          await for (final chunk
              in response.timeout(const Duration(seconds: 30))) {
            if (isCanceled?.call() ?? false) {
              throw const OcrDownloadCanceled();
            }
            sink.add(chunk);
            received += chunk.length;
            onProgress(((done + received) / total).clamp(0.0, 1.0));
          }
        } finally {
          await sink.close();
        }

        // Checksum: only rename after successful verification.
        final digest = await sha256.bind(temp.openRead()).first;
        if (digest.toString().toLowerCase() != f.sha256.toLowerCase()) {
          throw OcrChecksumException(f.name);
        }
        if (target.existsSync()) target.deleteSync();
        temp.renameSync(target.path);
        renamed = true;
        done += f.size;
      } on FileSystemException catch (e) {
        throw OcrStorageException(e);
      } finally {
        client.close();
        if (!renamed && temp.existsSync()) {
          try {
            temp.deleteSync();
          } catch (_) {}
        }
      }
    }

    await _recordInstalled(p);
    onProgress(1.0);
  }

  /// Downloads only missing or outdated files of a package (update).
  static Future<void> updatePackage(
    OcrModelPackage p, {
    required void Function(double progress) onProgress,
    bool Function()? isCanceled,
  }) async {
    final meta = await _installedMetadata(reload: true);
    final installed = meta[p.id];
    if (installed == null) {
      return downloadPackage(p,
          onProgress: onProgress, isCanceled: isCanceled);
    }

    for (final f in p.files) {
      final known = installed.fileHashes[f.name];
      if (known != null && known != f.sha256) {
        final pth = await filePath(f.name);
        if (pth != null) {
          try {
            await File(pth).delete();
          } catch (_) {}
        }
      }
    }
    return downloadPackage(p,
        onProgress: onProgress, isCanceled: isCanceled);
  }

  /// Packages with available updates (installed + manifest newer).
  static Future<List<OcrModelPackage>> availableUpdates() async {
    final manifest = await fetchManifest();
    if (manifest == null) return const [];
    final result = <OcrModelPackage>[];
    for (final p in manifest.packages) {
      if (await needsUpdate(p)) result.add(p);
    }
    return result;
  }


  /// Takes over models that an earlier app version extracted from the APK
  /// assets into the documents folder (`paddle/`). Afterwards the old
  /// folder is cleaned up. Returns true if anything was taken over.
  static Future<bool> migrateLegacyModels() async {
    try {
      if (kIsWeb) return false;
      final documents = await getApplicationDocumentsDirectory();
      final legacy = Directory(path.join(documents.path, 'paddle'));
      if (!legacy.existsSync()) return false;

      final dir = await modelsDir();
      var migrated = false;
      for (final entity in legacy.listSync()) {
        if (entity is! File) continue;
        final name = path.basename(entity.path);
        final target = File(path.join(dir.path, name));
        if (!target.existsSync()) {
          try {
            await entity.copy(target.path);
          } catch (_) {
            continue;
          }
        }
        try {
          await entity.delete();
        } catch (_) {}
        migrated = true;
      }
      try {
        if (legacy.listSync().isEmpty) legacy.deleteSync();
      } catch (_) {}
      if (migrated) modelsRevision++;
      return migrated;
    } catch (_) {
      return false;
    }
  }
}
