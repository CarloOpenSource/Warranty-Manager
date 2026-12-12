import 'package:flutter/material.dart';

/// Globaler Zugriff auf den ScaffoldMessenger – ermöglicht Fehlermeldungen
/// auch dann, wenn der auslösende Screen nicht mehr mounted ist.
final GlobalKey<ScaffoldMessengerState> appMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// Zeigt genau eine SnackBar an (ersetzt vorhandene/queued Meldungen).
void showGlobalSnackBar(String message) {
  final messenger = appMessengerKey.currentState;
  if (messenger == null) return;
  messenger
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(message)));
}
