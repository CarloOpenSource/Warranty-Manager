// Prüft, ob alle nativen Bibliotheken einer APK 16-KB-Seiten-kompatibel sind
// (LOAD-Segmente mit Alignment >= 0x4000).
//
// Aufruf: dart run tool/check_16kb.dart [pfad/zur.apk]
// Exit-Code: 0 = alles OK, 1 = mindestens eine Bibliothek nicht kompatibel.
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';

void main(List<String> args) {
  final apkPath = args.isNotEmpty
      ? args[0]
      : 'build/app/outputs/flutter-apk/app-release.apk';
  final file = File(apkPath);
  if (!file.existsSync()) {
    stderr.writeln('APK nicht gefunden: $apkPath');
    exitCode = 2;
    return;
  }

  final archive = ZipDecoder().decodeBytes(file.readAsBytesSync());
  var checked = 0;
  var failed = 0;
  for (final entry in archive) {
    if (!entry.isFile ||
        !entry.name.startsWith('lib/') ||
        !entry.name.endsWith('.so')) {
      continue;
    }
    final bytes = (entry.content as List<int>);
    final minAlign = minLoadAlignment(bytes);
    checked++;
    final ok = minAlign == null || minAlign >= 16384;
    if (!ok) failed++;
    stdout.writeln(
        '${ok ? "OK  " : "FAIL"} ${entry.name} '
        '(min LOAD align: ${minAlign == null ? "?" : "0x${minAlign.toRadixString(16)}"})');
  }
  stdout.writeln('$checked Bibliotheken geprüft, $failed nicht 16-KB-kompatibel.');
  if (failed > 0) exitCode = 1;
}

/// Kleinstes p_align aller PT_LOAD-Program-Header (oder null, wenn kein ELF).
int? minLoadAlignment(List<int> bytes) {
  if (bytes.length < 64 ||
      bytes[0] != 0x7F ||
      bytes[1] != 0x45 ||
      bytes[2] != 0x4C ||
      bytes[3] != 0x46) {
    return null;
  }
  final is64 = bytes[4] == 2;
  final bd = ByteData.sublistView(Uint8List.fromList(bytes));

  final phoff = is64
      ? bd.getUint64(32, Endian.little)
      : bd.getUint32(28, Endian.little);
  final phentsize = is64
      ? bd.getUint16(54, Endian.little)
      : bd.getUint16(42, Endian.little);
  final phnum = is64
      ? bd.getUint16(56, Endian.little)
      : bd.getUint16(44, Endian.little);

  int? minAlign;
  for (var i = 0; i < phnum; i++) {
    final off = phoff + i * phentsize;
    if (off + phentsize > bytes.length) break;
    final type = bd.getUint32(off, Endian.little);
    if (type != 1) continue; // PT_LOAD
    final align = is64
        ? bd.getUint64(off + 48, Endian.little)
        : bd.getUint32(off + 28, Endian.little);
    if (align > 0 && (minAlign == null || align < minAlign)) {
      minAlign = align;
    }
  }
  return minAlign;
}
