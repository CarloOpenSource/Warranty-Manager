import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;

import 'abi_types.dart';

const MethodChannel _abiChannel =
    MethodChannel('com.warrantymanager.ch2026/abi');

ProcessAbi _current = _deviceAbi();
bool _detected = false;
bool? _nativeLibsAvailable;

/// Fallback without MethodChannel: ABI the process was built for.
/// This is the device/process ABI as seen by dart:ffi.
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

/// Last detected process ABI (synchronous, after [detectProcessAbi]).
ProcessAbi get currentProcessAbi => _current;

/// True if the running process is arm64-v8a.
bool get isAndroidArm64 => Platform.isAndroid && _current.isArm64;

/// Determines the running process's ABI via the native channel
/// (primaryCpuAbi) – with fallback to the device ABI via dart:ffi.
Future<ProcessAbi> detectProcessAbi() async {
  if (_detected) return _current;
  if (Platform.isAndroid) {
    try {
      final value = await _abiChannel.invokeMethod<String>('getProcessAbi');
      final parsed = parseProcessAbi(value);
      if (parsed != ProcessAbi.unknown) _current = parsed;
    } catch (_) {
      // Fallback: device ABI from dart:ffi.
    }
  } else {
    _current = ProcessAbi.unknown;
  }
  _detected = true;
  return _current;
}

/// Test-loads the native OCR libraries (libNative.so including its
/// dependencies such as libonnxruntime.so). Returns false if they are
/// missing from this APK/ABI – OCR is then not offered.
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

/// Reads the versionCode of a downloaded APK file (or -1).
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

/// Reads the versionName of a downloaded APK file (or null).
Future<String?> apkVersionName(String path) async {
  if (!Platform.isAndroid) return null;
  try {
    final value = await _abiChannel.invokeMethod<String>(
      'getApkVersionName',
      <String, String>{'path': path},
    );
    return value;
  } catch (_) {
    return null;
  }
}

/// Free disk space in the app data directory in bytes (-1 = unknown).
Future<int> freeDiskSpace() async {
  if (!Platform.isAndroid) return -1;
  try {
    final value = await _abiChannel.invokeMethod<int>('getFreeSpace');
    return value ?? -1;
  } catch (_) {
    return -1;
  }
}
