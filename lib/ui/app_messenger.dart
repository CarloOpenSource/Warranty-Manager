import 'package:flutter/material.dart';

/// Global access to the ScaffoldMessenger – allows error messages
/// even when the triggering screen is no longer mounted.
final GlobalKey<ScaffoldMessengerState> appMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// Shows exactly one SnackBar (replaces existing/queued messages).
void showGlobalSnackBar(String message) {
  final messenger = appMessengerKey.currentState;
  if (messenger == null) return;
  messenger
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(message)));
}
