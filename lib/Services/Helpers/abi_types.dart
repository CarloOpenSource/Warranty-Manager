/// ABI, in der der laufende Prozess tatsächlich ausgeführt wird.
///
/// Wichtig: Das ist nicht zwangsläufig die beste ABI des Geräts. Ein
/// arm64-Gerät kann die App auch als 32-bit-Prozess (armeabi-v7a) ausführen,
/// wenn nur die 32-bit-APK installiert ist.
enum ProcessAbi {
  arm64V8a,
  armeabiV7a,
  x86_64,
  x86,
  unknown,
}

extension ProcessAbiInfo on ProcessAbi {
  bool get isArm64 => this == ProcessAbi.arm64V8a;

  /// Flutter-Standardname der passenden Release-APK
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

  /// Kompatible ABIs in absteigender Priorität.
  ///
  /// Ein arm64-Prozess kann – wenn das Gerät 32-bit unterstützt – auch die
  /// armeabi-v7a-APK installieren. Umgekehrt ist eine arm64-APK auf einem
  /// 32-bit-Prozess nie kompatibel.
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

/// Wandelt den nativen String (`"arm64-v8a"`, `"armeabi-v7a"`, …) um.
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
