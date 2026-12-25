import 'abi_types.dart';

/// Web: no native ABI – OCR is not available there.
ProcessAbi get currentProcessAbi => ProcessAbi.unknown;

bool get isAndroidArm64 => false;

Future<ProcessAbi> detectProcessAbi() async => ProcessAbi.unknown;

Future<bool> probeNativeOcrLibraries() async => false;

Future<int> apkVersionCode(String path) async => -1;

Future<String?> apkVersionName(String path) async => null;

Future<int> freeDiskSpace() async => -1;
