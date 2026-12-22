import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// Provides a simple, self-written image cropping editor.
///
/// Since the app does not use an external native plugin for cropping,
/// the crop is determined manually as a rectangle (in the image's pixel
/// coordinates) and applied to the file with the `image` package
/// (already available as a transitive dependency).
class BildCropHelper {
  BildCropHelper();

  /// Performs a crop on the file [quelle].
  ///
  /// [crop] specifies the rectangle in the coordinate system of
  /// [quelle]. The output is saved as a new file in the app
  /// documents folder and its path is returned.
  Future<String> cropFile({
    required String quelle,
    required Rect crop,
    int? maxWidth,
    int? maxHeight,
  }) async {
    final File quellDatei = File(quelle);
    if (!await quellDatei.exists()) {
      throw FileSystemException('Quelldatei existiert nicht', quelle);
    }

    final Uint8List bytes = await quellDatei.readAsBytes();
    final img.Image? original = img.decodeImage(bytes);
    if (original == null) {
      throw FileSystemException('Bild nicht decodierbar', quelle);
    }

    int x = crop.left.floor().clamp(0, original.width);
    int y = crop.top.floor().clamp(0, original.height);
    int w = crop.width.floor().clamp(1, original.width - x);
    int h = crop.height.floor().clamp(1, original.height - y);

    final img.Image clipped = img.copyCrop(original, x: x, y: y, width: w, height: h);

    // Optionally scale down to a maximum size (saves memory).
    img.Image result = clipped;
    if (maxWidth != null && result.width > maxWidth) {
      result = img.copyResize(result, width: maxWidth);
    }
    if (maxHeight != null && result.height > maxHeight) {
      result = img.copyResize(result, height: maxHeight);
    }

    final Directory appDocDir = await getApplicationDocumentsDirectory();
    final String dateiName =
        'crop_${DateTime.now().millisecondsSinceEpoch}_${path.basename(quelle)}';
    final String zielPfad = path.join(appDocDir.path, dateiName);
    final File zielDatei = File(zielPfad);

    final Uint8List outBytes;
    final String ext = path.extension(quelle).toLowerCase();
    if (ext == '.png' || ext == '') {
      outBytes = Uint8List.fromList(img.encodePng(result));
    } else {
      outBytes = Uint8List.fromList(img.encodeJpg(result, quality: 90));
    }

    await zielDatei.writeAsBytes(outBytes);
    return zielPfad;
  }

  /// Returns the natural image size as [Size] (null on error).
  Future<Size?> getFileSize(String pfad) async {
    try {
      final File datei = File(pfad);
      if (!await datei.exists()) return null;
      final Uint8List bytes = await datei.readAsBytes();
      final img.Image? image = img.decodeImage(bytes);
      if (image == null) return null;
      return Size(image.width.toDouble(), image.height.toDouble());
    } catch (_) {
      return null;
    }
  }
}