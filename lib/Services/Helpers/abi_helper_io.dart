import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;

import 'abi_types.dart';

const MethodChannel _abiChannel =
    MethodChannel('com.warrantymanager.ch2026/abi');

ProcessAbi _current = _deviceAbi();
bool _detected = false;
bool? _nativeLibsAvailable;

/// Fallback ohne MethodChannel: ABI, für die der Prozess gebaut wurde.
/// Das ist die Geräte-/Prozess-ABI aus Sicht von dart:ffi.
ProcessAbi _deviceAbi() {
  if (!Platform.isAndroid) return ProcessAbi.unknown;
  switch (Abi.current()) {
    case Abi.androidArm64:
      return ProcessAbi.arm64V8a;
    case Abi.androidArm:
      return ProcessAbi.armeabiV7a;
    case Abi.androidX64:
      return ProcessAbi.x86_64;
    case Abi.androidIA32:
      return ProcessAbi.x86;
    default:
      return ProcessAbi.unknown;
  }
}

/// Zuletzt erkannte Prozess-ABI (synchron, nach [detectProcessAbi]).
ProcessAbi get currentProcessAbi => _current;

/// True, wenn der laufende Prozess arm64-v8a ist.
bool get isAndroidArm64 => Platform.isAndroid && _current.isArm64;

/// Ermittelt die ABI des laufenden Prozesses über den nativen Kanal
/// (primaryCpuAbi) – mit Fallback auf die Geräte-ABI über dart:ffi.
Future<ProcessAbi> detectProcessAbi() async {
  if (_detected) return _current;
  if (Platform.isAndroid) {
    try {
      final value = await _abiChannel.invokeMethod<String>('getProcessAbi');
      final parsed = parseProcessAbi(value);
      if (parsed != ProcessAbi.unknown) _current = parsed;
    } catch (_) {
      // Fallback: Geräte-ABI aus dart:ffi.
    }
  } else {
    _current = ProcessAbi.unknown;
  }
  _detected = true;
  return _current;
}

/// Lädt testweise die nativen OCR-Bibliotheken (libNative.so inkl. seiner
/// Abhängigkeiten wie libonnxruntime.so). Gibt false zurück, wenn sie in
/// dieser APK/ABI fehlen – OCR wird dann nicht angeboten.
Future<bool> probeNativeOcrLibraries() async {
  final cached = _nativeLibsAvailable;
  if (cached != null) return cached;
  if (!Platform.isAndroid) return _nativeLibsAvailable = false;
  try {
    final ok = await _abiChannel.invokeMethod<bool>('probeOcrLibraries');
    return _nativeLibsAvailable = ok == true;
  } catch (_) {
    return _nativeLibsAvailable = false;
  }
}

/// Liest den versionCode einer heruntergeladenen APK-Datei (oder -1).
Future<int> apkVersionCode(String path) async {
  if (!Platform.isAndroid) return -1;
  try {
    final value = await _abiChannel.invokeMethod<int>(
      'getApkVersionCode',
      <String, String>{'path': path},
    );
    return value ?? -1;
  } catch (_) {
    return -1;
  }
}

/// Freier Speicherplatz im App-Datenverzeichnis in Bytes (-1 = unbekannt).
Future<int> freeDiskSpace() async {
  if (!Platform.isAndroid) return -1;
  try {
    final value = await _abiChannel.invokeMethod<int>('getFreeSpace');
    return value ?? -1;
  } catch (_) {
    return -1;
  }
}
