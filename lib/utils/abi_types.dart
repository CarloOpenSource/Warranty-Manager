/// ABI under which the current process is actually running.
///
/// Important: this is not necessarily the device's best ABI. An
/// arm64 device can still run the app as a 32-bit process (armeabi-v7a)
/// if only the 32-bit APK is installed.
enum ProcessAbi {
  arm64V8a,
  armeabiV7a,
  x86_64,
  x86,
  unknown,
}

extension ProcessAbiInfo on ProcessAbi {
  bool get isArm64 => this == ProcessAbi.arm64V8a;

  /// Flutter's default name of the matching release APK
  /// (`flutter build apk --release --split-per-abi`).
  String? get apkAssetName {
    switch (this) {
      case ProcessAbi.arm64V8a:
        return 'app-arm64-v8a-release.apk';
      case ProcessAbi.armeabiV7a:
        return 'app-armeabi-v7a-release.apk';
      case ProcessAbi.x86_64:
        return 'app-x86_64-release.apk';
      case ProcessAbi.x86:
      case ProcessAbi.unknown:
        return null;
    }
  }

  /// Compatible ABIs in descending priority order.
  ///
  /// An arm64 process can – if the device supports 32-bit – also install
  /// the armeabi-v7a APK. Conversely, an arm64 APK is never compatible
  /// with a 32-bit process.
  List<ProcessAbi> get compatibleAbis {
    switch (this) {
      case ProcessAbi.arm64V8a:
        return const [ProcessAbi.arm64V8a, ProcessAbi.armeabiV7a];
      case ProcessAbi.armeabiV7a:
        return const [ProcessAbi.armeabiV7a];
      case ProcessAbi.x86_64:
        return const [ProcessAbi.x86_64, ProcessAbi.x86];
      case ProcessAbi.x86:
        return const [ProcessAbi.x86];
      case ProcessAbi.unknown:
        return const [];
    }
  }
}

/// Converts the native string (`"arm64-v8a"`, `"armeabi-v7a"`, …) to an enum value.
ProcessAbi parseProcessAbi(String? value) {
  switch (value?.toLowerCase()) {
    case 'arm64-v8a':
    case 'arm64':
    case 'aarch64':
      return ProcessAbi.arm64V8a;
    case 'armeabi-v7a':
    case 'armeabi':
    case 'armv7':
      return ProcessAbi.armeabiV7a;
    case 'x86_64':
      return ProcessAbi.x86_64;
    case 'x86':
      return ProcessAbi.x86;
    default:
      return ProcessAbi.unknown;
  }
}
