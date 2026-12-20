import 'dart:ffi' show Abi;
import 'dart:io';

/// True, wenn die App auf Android mit arm64-v8a läuft.
bool get isAndroidArm64 =>
    Platform.isAndroid && Abi.current() == Abi.androidArm64;

/// Kurzform der aktuellen ABI für APK-Dateinamen (z. B. „arm64").
String? get currentAbiKeyword {
  if (!Platform.isAndroid) return null;
  switch (Abi.current()) {
    case Abi.androidArm64:
      return 'arm64';
    case Abi.androidArm:
      return 'armeabi';
    case Abi.androidX64:
      return 'x86_64';
    case Abi.androidIA32:
      return 'x86';
    default:
      return null;
  }
}
