import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../Helpers/abi_helper.dart';
import '../Helpers/connectivity_helper.dart';
import 'ocr_manifest_signature.dart';

/// Eine einzelne Datei eines Modell-Pakets.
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

/// Ein Modell-Paket (z. B. „Basis + Latein").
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

  /// Größe in MB, z. B. „12.9 MB".
  String get sizeLabel => '${(totalSize / 1024 / 1024).toStringAsFixed(1)} MB';
}

/// Das Manifest (als Release-Asset veröffentlicht).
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

/// Modell fehlt beim Scannen.
class OcrModelMissingException implements Exception {
  final String fileName;
  const OcrModelMissingException(this.fileName);

  @override
  String toString() => 'OCR model missing: $fileName';
}

/// Download wurde vom Nutzer abgebrochen.
class OcrDownloadCanceled implements Exception {
  const OcrDownloadCanceled();
}

/// Keine Internetverbindung beim Download.
class OcrNoInternetException implements Exception {
  const OcrNoInternetException();
}

/// Prüfsumme der heruntergeladenen Datei stimmt nicht.
class OcrChecksumException implements Exception {
  final String fileName;
  const OcrChecksumException(this.fileName);
}

/// Download war unvollständig (Dateien fehlen oder haben die falsche Größe).
class OcrIncompleteException implements Exception {
  const OcrIncompleteException();
}

/// Schreibfehler / zu wenig Speicherplatz.
class OcrStorageException implements Exception {
  final Object cause;
  const OcrStorageException(this.cause);
}

/// HTTP-Fehler beim Download.
class OcrHttpException implements Exception {
  final int statusCode;
  const OcrHttpException(this.statusCode);
}

/// Metadaten eines installierten Pakets (Version + Dateien).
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

/// Verwaltet die separat heruntergeladenen OCR-Modelle im internen Speicher.
class OcrModelManager {
  OcrModelManager._();

  /// Manifest als GitHub-Release-Asset (zusammen mit den Modelldateien).
  static const String manifestUrl =
      'https://github.com/CarloOpenSource/Warranty-Manager/releases/download/ocr-models-v1/ocr_models.json';

  /// Detached Ed25519-Signatur des Manifests (Release-Asset).
  static const String manifestSignatureUrl =
      'https://github.com/CarloOpenSource/Warranty-Manager/releases/download/ocr-models-v1/ocr_models.json.sig';

  /// Öffentlicher Signaturschlüssel (privat liegt er bei den Release-Daten,
  /// erzeugt mit tool/ocr_models/sign_manifest.dart). Leer = Prüfung aus.
  static const String manifestPublicKey =
      'rnJ5m4boSRSZyEkLcTmnlJo4QCyeuNNhWBdH2Ihh7WQ=';

  static const String basePackageId = 'base_latin';
  static const String multilingualPackageId = 'multilingual';

  /// Dateien, die für die Basis-Erkennung immer gebraucht werden.
  static const List<String> baseRequiredFiles = [
    'det.onnx',
    'latin_rec.onnx',
    'latin_ppocr_keys_utf8.txt',
  ];

  /// Wird bei jeder Änderung an den Modelldateien erhöht – die OCR-Engine
  /// erkennt daran, dass ihre gecachten Modelle ungültig sind.
  static int modelsRevision = 0;

  static OcrModelManifest? _manifest;
  static Directory? _dir;
  static final Map<String, InstalledOcrPackage> _installed = {};

  /// OCR wird nur auf arm64 (Android) und iOS unterstützt.
  ///
  /// Entscheidend ist die ABI des laufenden Prozesses – ein arm64-Gerät kann
  /// die App als 32-bit-Prozess ausführen, dann fehlen die OCR-Bibliotheken.
  static bool get supportsOcr {
    if (kIsWeb) return false;
    if (Platform.isAndroid) return currentProcessAbi.isArm64;
    if (Platform.isIOS) return true;
    // Windows/Linux/macOS: kein OCR-Plugin vorhanden.
    return false;
  }

  /// Wie [supportsOcr], prüft zusätzlich, ob die nativen OCR-Bibliotheken in
  /// dieser APK wirklich geladen werden können (Probe-Load in try/catch).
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

  /// Pfad einer installierten Datei oder null.
  static Future<String?> filePath(String name) async {
    final dir = await modelsDir();
    final file = File(path.join(dir.path, name));
    return file.existsSync() ? file.path : null;
  }

  /// Pfad einer benötigten Datei – wirft [OcrModelMissingException].
  static Future<String> requireFile(String name) async {
    final p = await filePath(name);
    if (p == null) throw OcrModelMissingException(name);
    return p;
  }


  /// Lädt das Manifest (mit lokalem Cache für Offline-Fälle).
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
      final request = await client.getUrl(Uri.parse(manifestUrl));
      request.headers.set('User-Agent', 'GarantieManager');
      request.followRedirects = true;
      final response = await request.close();
      if (response.statusCode != 200) return _manifest;
      final body = await response.transform(utf8.decoder).join();
      // Signatur prüfen, bevor das Manifest akzeptiert und gecacht wird.
      if (!await _verifyManifest(body, client)) return _manifest;
      final manifest = OcrModelManifest.parse(body);
      await cacheFile.writeAsString(body);
      return _manifest = manifest;
    } catch (_) {
      return _manifest;
    } finally {
      client.close();
    }
  }

  /// Prüft die Ed25519-Signatur des Manifests (Release-Asset `.sig`).
  static Future<bool> _verifyManifest(String body, HttpClient client) async {
    if (manifestPublicKey.isEmpty) return true;
    try {
      final request = await client.getUrl(Uri.parse(manifestSignatureUrl));
      request.headers.set('User-Agent', 'GarantieManager');
      request.followRedirects = true;
      final response = await request.close();
      if (response.statusCode != 200) return false;
      final signature = (await response.transform(utf8.decoder).join()).trim();
      return await verifyManifestSignature(
        manifestBytes: utf8.encode(body),
        signatureBase64: signature,
        publicKeyBase64: manifestPublicKey,
      );
    } catch (_) {
      return false;
    }
  }


  /// Alle Dateien eines Pakets vorhanden (Größe geprüft – die Prüfsumme
  /// wurde beim Download bereits verifiziert)?
  static Future<bool> isPackageInstalled(OcrModelPackage p) async {
    if (p.files.isEmpty) return false;
    for (final f in p.files) {
      final pth = await filePath(f.name);
      if (pth == null) return false;
      if (await File(pth).length() != f.size) return false;
    }
    return true;
  }

  /// Installierte Größe eines Pakets in Bytes.
  static Future<int> installedSize(OcrModelPackage p) async {
    var sum = 0;
    for (final f in p.files) {
      final pth = await filePath(f.name);
      if (pth != null) sum += await File(pth).length();
    }
    return sum;
  }

  /// Ist überhaupt ein Basismodell installiert?
  static Future<bool> hasBaseModels() async {
    for (final name in baseRequiredFiles) {
      if (await filePath(name) == null) return false;
    }
    return true;
  }

  /// Ist das mehrsprachige Erkennungsmodell installiert?
  static Future<bool> hasMultilingualModel() async {
    if (await filePath('rec.onnx') == null) return false;
    if (await filePath('ppocr_keys_v5_utf8.txt') == null) return false;
    return true;
  }

  /// Gesamter Speicherplatz aller OCR-Modelldateien.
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

  /// Version eines installierten Pakets (aus den Metadaten), sonst null.
  static Future<String?> installedVersion(OcrModelPackage p) async {
    if (!await isPackageInstalled(p)) return null;
    final meta = await _installedMetadata();
    return meta[p.id]?.version;
  }

  /// Muss das installierte Paket aktualisiert werden?
  ///
  /// Vergleicht Version und Datei-Prüfsummen aus dem Manifest mit den
  /// Metadaten des installierten Pakets. Ohne Metadaten (z. B. nach
  /// Migration aus der alten APK) wird kein Update gemeldet.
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


  /// Prüft die installierten Dateien gegen die Manifest-Prüfsummen.
  /// Gibt die Namen beschädigter oder fehlender Dateien zurück.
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

  /// Löscht einzelne Dateien eines Pakets (z. B. beschädigte).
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

  /// Löscht alle Dateien eines Pakets.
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

  /// Löscht alle heruntergeladenen OCR-Modelle.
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


  /// Lädt alle Dateien eines Pakets mit Fortschritt und SHA-256-Prüfung.
  ///
  /// Jede Datei wird zuerst als `.part` geschrieben, geprüft und erst nach
  /// erfolgreicher Prüfung umbenannt. Ein Abbruch löscht die temporäre Datei;
  /// ein erneuter Aufruf lädt nur fehlende Dateien.
  static Future<void> downloadPackage(
    OcrModelPackage p, {
    required void Function(double progress) onProgress,
    bool Function()? isCanceled,
  }) async {
    if (!await isOnline()) throw const OcrNoInternetException();

    final dir = await modelsDir();
    final total = p.files.fold<int>(0, (sum, f) => sum + f.size);
    if (total <= 0) return;

    // Speicherplatz vorab prüfen (20 MB Reserve für Metadaten/Temp-Dateien).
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
        final request = await client.getUrl(Uri.parse(f.url));
        request.headers.set('User-Agent', 'GarantieManager');
        request.followRedirects = true;
        final response = await request.close();
        if (response.statusCode != 200) {
          throw OcrHttpException(response.statusCode);
        }
        final sink = temp.openWrite();
        var received = 0;
        try {
          await for (final chunk in response) {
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

        // Prüfsumme: erst nach erfolgreicher Prüfung umbenennen.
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

  /// Lädt nur fehlende oder veraltete Dateien eines Pakets (Update).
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

  /// Pakete mit verfügbaren Updates (installiert + Manifest neuer).
  static Future<List<OcrModelPackage>> availableUpdates() async {
    final manifest = await fetchManifest();
    if (manifest == null) return const [];
    final result = <OcrModelPackage>[];
    for (final p in manifest.packages) {
      if (await needsUpdate(p)) result.add(p);
    }
    return result;
  }


  /// Übernimmt Modelle, die eine frühere App-Version aus den APK-Assets in
  /// den Dokumente-Ordner (`paddle/`) entpackt hat. Danach wird der alte
  /// Ordner aufgeräumt. Gibt true zurück, wenn etwas übernommen wurde.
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
