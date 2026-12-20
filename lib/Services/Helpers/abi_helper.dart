// ABI-Erkennung für Android – auf Web durch eine harmlose Variante ersetzt,
// weil dart:ffi dort nicht verfügbar ist.
export 'abi_helper_io.dart' if (dart.library.html) 'abi_helper_web.dart';
