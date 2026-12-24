import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:garantiemanager/utils/reminder_widget.dart';

/// Non-destructive maintenance around app start.
///
/// Everything here only frees space, moves data to safer storage or
/// repairs broken files – no feature is restricted or removed:
///
/// 1. [recoverCachePhotos] – moves photos that are still referenced from
///    the cache directory into the permanent documents folder. Runs early
///    (before any screen loads the device list), because the cache
///    cleanup below deletes stale cache files.
/// 2. [runBackground] (background, once per start):
///    a. deletes temporary files older than 24 h and OCR debug sessions
///       older than 7 days,
///    b. validates the widget data files and repairs corrupt ones – the
///       native widget reader parses `widget_config.json` without error
///       handling, a broken file would crash the widget provider,
///    c. converts fully opaque PNG photos to JPEG (quality 95) in place,
///       but only when the result is actually smaller. All readers
///       decode images by content (magic bytes), so file names and
///       stored paths stay valid.
class StartupMaintenance {
  StartupMaintenance._();

  static bool _backgroundStarted = false;

  /// Cache files that are referenced by the device list but could not be
  /// moved – they must survive the cache cleanup.
  static final Set<String> _protectedCachePaths = <String>{};

  // ---------------------------------------------------------------------
  // Phase 1: storage recovery. Runs before the device list is loaded,
  // usually a no-op – it only works when a stored photo path still
  // points into the cache directory (image picker fallback on save).
  // ---------------------------------------------------------------------
  static Future<void> recoverCachePhotos() async {
    try {
      final cacheDir = await getTemporaryDirectory();
      final docDir = await getApplicationDocumentsDirectory();
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('gerate_liste');
      if (raw == null || raw.isEmpty) return;

      final List<dynamic> entries;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! List) return;
        entries = decoded;
      } catch (_) {
        return;
      }

      var changed = false;
      for (final entry in entries) {
        if (entry is! Map) continue;

        // Receipt photos and tile selections: comma-separated paths.
        for (final field in ['bildPfade', 'kachelPfade']) {
          final value = entry[field]?.toString() ?? '';
          if (value.isEmpty) continue;
          var fieldChanged = false;
          final repaired = <String>[];
          for (final p in value.split(',')) {
            final moved = await _relocateCacheFile(p, cacheDir, docDir);
            if (moved != p) fieldChanged = true;
            repaired.add(moved);
          }
          if (fieldChanged) {
            entry[field] = repaired.join(',');
            changed = true;
          }
        }

        // Edited photo copies: {originalPath: {edited: path, count: n}}.
        final rawBearb = entry['bildBearbeitungen']?.toString() ?? '';
        if (rawBearb.isEmpty) continue;
        try {
          final decoded = jsonDecode(rawBearb);
          if (decoded is! Map) continue;
          var bearbChanged = false;
          final rewritten = <String, dynamic>{};
          for (final key in decoded.keys) {
            final oldKey = key.toString();
            final newKey = await _relocateCacheFile(oldKey, cacheDir, docDir);
            if (newKey != oldKey) bearbChanged = true;
            final value = decoded[key];
            if (value is Map) {
              final map = value.map((k, v) => MapEntry(k.toString(), v));
              final edited = map['edited']?.toString() ?? '';
              if (edited.isNotEmpty) {
                final newEdited =
                    await _relocateCacheFile(edited, cacheDir, docDir);
                if (newEdited != edited) {
                  map['edited'] = newEdited;
                  bearbChanged = true;
                }
              }
              rewritten[newKey] = map;
            } else {
              rewritten[newKey] = value;
            }
          }
          if (bearbChanged) {
            entry['bildBearbeitungen'] = jsonEncode(rewritten);
            changed = true;
          }
        } catch (_) {
          // A malformed entry is left untouched (handled elsewhere).
        }
      }

      if (changed) {
        await prefs.setString('gerate_liste', jsonEncode(entries));
        debugPrint('[StartupMaintenance] recovered cached photo paths');
      }
    } catch (_) {
      // Maintenance must never interfere with the app start.
    }
  }

  /// Moves a photo that still points into the cache directory into the
  /// documents directory. Returns the path that should be stored – the
  /// input unchanged when the file is not in the cache. When a move is
  /// impossible the original path is protected from the cache cleanup
  /// instead, so the photo can never be lost.
  static Future<String> _relocateCacheFile(
    String p,
    Directory cacheDir,
    Directory docDir,
  ) async {
    final trimmed = p.trim();
    final cachePrefix = '${cacheDir.path}${Platform.pathSeparator}';
    if (trimmed.isEmpty || !trimmed.startsWith(cachePrefix)) return p;
    try {
      final source = File(trimmed);
      final fileName = path.basename(trimmed);
      if (fileName.isEmpty) return p;

      var targetPath = path.join(docDir.path, fileName);

      if (!await source.exists()) {
        // Already moved in an earlier run – prefer the documents copy.
        if (await File(targetPath).exists()) return targetPath;
        return p;
      }

      if (await File(targetPath).exists()) {
        if (await File(targetPath).length() == await source.length()) {
          // Same name and size → almost certainly the same photo.
          try {
            await source.delete();
          } catch (_) {}
          return targetPath;
        }
        // Name clash with a different file → keep both.
        targetPath = path.join(
          docDir.path,
          '${DateTime.now().millisecondsSinceEpoch}_$fileName',
        );
      }

      try {
        await source.rename(targetPath);
      } catch (_) {
        // Rename can fail across devices – copy and delete instead.
        await source.copy(targetPath);
        await source.delete();
      }
      return targetPath;
    } catch (_) {
      // Could not move → keep the path and protect it from cleanup.
      _protectedCachePaths.add(path.normalize(trimmed));
      return p;
    }
  }

  // ---------------------------------------------------------------------
  // Phase 2: background tasks, started once per app start.
  // ---------------------------------------------------------------------

  /// Starts the background maintenance. Safe to call repeatedly; only
  /// the first call does anything. Never throws, never blocks the UI.
  static void runBackground() {
    if (_backgroundStarted) return;
    _backgroundStarted = true;
    unawaited(_runBackgroundTasks());
  }

  static Future<void> _runBackgroundTasks() async {
    try {
      final deleted = await cleanStaleTemp();
      final repaired = await validateDataFiles();
      final saved = await compressOpaquePngs();
      debugPrint('[StartupMaintenance] done: deleted=$deleted, '
          'repaired=$repaired, saved=$saved bytes');
    } catch (_) {
      // Maintenance must never crash the app.
    }
  }

  /// Deletes temporary files older than [age] inside [dir] and returns
  /// the number of deleted entries. Protected cache files (photos that
  /// could not be relocated) are never touched.
  static Future<int> _deleteOlderThan(Directory dir, Duration age) async {
    var deleted = 0;
    try {
      if (!await dir.exists()) return 0;
      final cutoff = DateTime.now().subtract(age);
      await for (final entity in dir.list(followLinks: false)) {
        try {
          if (_isProtected(entity.path)) continue;
          final stat = await entity.stat();
          if (!stat.modified.isBefore(cutoff)) continue;
          if (entity is Directory) {
            await entity.delete(recursive: true);
          } else {
            await entity.delete();
          }
          deleted++;
        } catch (_) {
          // Files that vanish or are locked are simply skipped.
        }
      }
    } catch (_) {}
    return deleted;
  }

  /// True when [entityPath] is a protected cache file or a directory
  /// containing one.
  static bool _isProtected(String entityPath) {
    if (_protectedCachePaths.isEmpty) return false;
    final normalized = path.normalize(entityPath);
    for (final protected in _protectedCachePaths) {
      if (protected == normalized ||
          protected.startsWith('$normalized${Platform.pathSeparator}')) {
        return true;
      }
    }
    return false;
  }

  /// Removes stale temporary data: cache entries older than 24 h (photo
  /// picker leftovers, OCR intermediates, crashed export staging) and
  /// OCR debug sessions older than 7 days. Returns the number of
  /// deleted entries.
  static Future<int> cleanStaleTemp() async {
    var deleted = 0;
    try {
      final cacheDir = await getTemporaryDirectory();
      deleted += await _deleteOlderThan(cacheDir, const Duration(hours: 24));
    } catch (_) {}

    // OCR debug sessions are kept for a week so they stay available
    // for troubleshooting.
    try {
      final docDir = await getApplicationDocumentsDirectory();
      deleted += await _deleteOlderThan(
        Directory(path.join(docDir.path, 'ocr_debug')),
        const Duration(days: 7),
      );
    } catch (_) {}
    return deleted;
  }

  // ---------------------------------------------------------------------
  // Phase 3: widget data validation.
  // ---------------------------------------------------------------------

  /// Validates `widget_config.json` and all `reminder_widget*.json`
  /// files. Unreadable files are backed up as `.corrupt` and replaced
  /// with a valid structure. Returns the number of repaired files.
  static Future<int> validateDataFiles() async {
    var repaired = 0;
    try {
      final supportDir = await getApplicationSupportDirectory();
      final prefs = await SharedPreferences.getInstance();

      // Widget builder configuration – the native reader parses this
      // file without error handling, so it must always be valid JSON.
      final configFile =
          File(path.join(supportDir.path, ReminderWidget.configFileName));
      if (await _validateWidgetConfig(configFile)) repaired++;

      // Per-instance widget data files (accent + rows).
      final dataPattern = RegExp(r'^reminder_widget(_\d+)?\.json$');
      await for (final entity in supportDir.list(followLinks: false)) {
        if (entity is! File) continue;
        if (!dataPattern.hasMatch(path.basename(entity.path))) continue;
        if (await _validateWidgetData(entity, prefs)) repaired++;
      }

      // Re-render all rows when anything had to be rewritten.
      if (repaired > 0) {
        try {
          await ReminderWidget.refreshFromStorage();
        } catch (_) {}
      }
    } catch (_) {}
    return repaired;
  }

  static Future<bool> _validateWidgetConfig(File file) async {
    try {
      if (!await file.exists()) return false;
      final raw = await file.readAsString();

      dynamic decoded;
      var parseOk = false;
      try {
        decoded = jsonDecode(raw);
        parseOk = decoded is Map;
      } catch (_) {}

      if (parseOk) {
        final map = Map<String, dynamic>.from(decoded as Map);
        if (map['default'] is Map) return false; // well-formed
        // Structurally broken (no usable default entry) → normalize
        // through the official parser; instance entries are kept where
        // possible.
        await file.writeAsString(
            jsonEncode(WidgetConfigFile.fromJson(map).toJson()));
        return true;
      }

      // Unreadable → keep the broken content as evidence and start over
      // with the standard configuration.
      await _backupCorrupt(file, raw);
      final fresh =
          WidgetConfigFile(defaultConfig: WidgetInstanceConfig.standard());
      await file.writeAsString(jsonEncode(fresh.toJson()));
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _validateWidgetData(
    File file,
    SharedPreferences prefs,
  ) async {
    try {
      final raw = await file.readAsString();

      dynamic decoded;
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        decoded = null;
      }

      if (decoded is Map) {
        final accent = decoded['accent'];
        final rowsOk = decoded['rows'] is List;
        if (rowsOk && (accent == null || accent is num)) return false;
      } else if (decoded is List) {
        // Legacy format (bare row array) – the native reader accepts
        // it, so it is left alone.
        return false;
      }

      // Corrupt or structurally broken → back up and rewrite with the
      // current accent color; validateDataFiles() restores the rows
      // right afterwards via refreshFromStorage().
      await _backupCorrupt(file, raw);
      await file.writeAsString(jsonEncode({
        'accent': prefs.getInt('accent_color'),
        'rows': <String>[],
      }));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Keeps the broken content of [file] next to it as `.corrupt`.
  /// Writing the backup first (instead of renaming) guarantees that the
  /// original file is never left missing.
  static Future<void> _backupCorrupt(File file, String raw) async {
    try {
      await File('${file.path}.corrupt').writeAsString(raw, flush: true);
    } catch (_) {}
  }

  // ---------------------------------------------------------------------
  // Phase 4: photo compression.
  // ---------------------------------------------------------------------

  /// Converts fully opaque PNG photos in the documents directory to
  /// JPEG (quality 95) in place – only when the result is actually
  /// smaller. Files that contain transparency, files that are not real
  /// PNGs (already converted ones keep their `.png` name) and OCR debug
  /// images are skipped. Heavy work runs in an isolate; returns the
  /// total number of bytes saved.
  static Future<int> compressOpaquePngs() async {
    try {
      final docDir = await getApplicationDocumentsDirectory();
      final pngs = <String>[];
      await for (final entity
          in docDir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        if (!path.basename(entity.path).toLowerCase().endsWith('.png')) {
          continue;
        }
        // OCR debug images are removed by the age-based cleanup instead.
        if (path.split(entity.path).contains('ocr_debug')) continue;
        pngs.add(entity.path);
      }
      if (pngs.isEmpty) return 0;
      return await Isolate.run(() => _compressBatch(pngs));
    } catch (_) {
      return 0;
    }
  }

  /// Converts fully opaque PNGs to JPEG in place when that saves space.
  /// Runs inside an isolate; returns the total number of bytes saved.
  static int _compressBatch(List<String> paths) {
    var saved = 0;
    for (final p in paths) {
      try {
        final file = File(p);
        final bytes = file.readAsBytesSync();
        if (bytes.length < 64) continue;
        // Only process files that really contain PNG data – converted
        // files keep their .png name and are skipped from here on.
        if (bytes.length < 4 ||
            bytes[0] != 0x89 ||
            bytes[1] != 0x50 ||
            bytes[2] != 0x4E ||
            bytes[3] != 0x47) {
          continue;
        }
        final decoded = img.decodeImage(bytes);
        if (decoded == null) continue;
        if (!_isFullyOpaque(decoded)) continue; // keep transparency
        final jpg = img.encodeJpg(decoded, quality: 95);
        if (jpg.length >= bytes.length) continue; // no gain → keep original
        file.writeAsBytesSync(jpg, flush: true);
        saved += bytes.length - jpg.length;
      } catch (_) {
        // Unreadable files are left untouched.
      }
    }
    return saved;
  }

  /// True when the image has no pixel with alpha < 255 – such images
  /// can be stored as JPEG without any visual change.
  static bool _isFullyOpaque(img.Image im) {
    final data = im.data;
    if (data == null) return false;

    // Palette images carry their alpha channel (if any) in the palette.
    final palette = data.palette;
    if (palette != null) {
      if (palette.numChannels < 4) return true; // no alpha possible
      return _scanAlphaPixels(im);
    }

    final nc = data.numChannels;
    if (nc == 1 || nc == 3) return true; // no alpha channel in the data

    if (data is img.ImageDataUint8 && (nc == 2 || nc == 4)) {
      // Fast path: stride scan over the raw bytes.
      final raw = data.data;
      final rowStride = data.rowStride;
      final width = data.width;
      for (int y = 0; y < data.height; y++) {
        final row = y * rowStride;
        for (int x = 0; x < width; x++) {
          if (raw[row + x * nc + nc - 1] != 255) return false;
        }
      }
      return true;
    }
    return _scanAlphaPixels(im);
  }

  static bool _scanAlphaPixels(img.Image im) {
    for (int y = 0; y < im.height; y++) {
      for (int x = 0; x < im.width; x++) {
        if (im.getPixel(x, y).a < 255) return false;
      }
    }
    return true;
  }
}
