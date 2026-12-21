import 'abi_types.dart';

/// Web: keine native ABI – OCR ist dort nicht verfügbar.
ProcessAbi get currentProcessAbi => ProcessAbi.unknown;

bool get isAndroidArm64 => false;

Future<ProcessAbi> detectProcessAbi() async => ProcessAbi.unknown;

Future<bool> probeNativeOcrLibraries() async => false;

Future<int> apkVersionCode(String path) async => -1;

Future<int> freeDiskSpace() async => -1;
