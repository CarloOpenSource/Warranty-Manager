// ABI detection for Android – replaced by a harmless variant on web,
// because dart:ffi and MethodChannels are not available there.
export 'abi_types.dart';
export 'abi_helper_io.dart' if (dart.library.html) 'abi_helper_web.dart';
