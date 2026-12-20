// ABI-Erkennung für Android – auf Web durch eine harmlose Variante ersetzt,
// weil dart:ffi und MethodChannels dort nicht verfügbar sind.
export 'abi_types.dart';
export 'abi_helper_io.dart' if (dart.library.html) 'abi_helper_web.dart';
