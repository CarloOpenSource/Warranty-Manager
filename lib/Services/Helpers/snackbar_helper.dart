import 'package:flutter/material.dart';

/// Shows a SnackBar without building up a queue.
///
/// With rapidly repeated actions (spam), `showSnackBar` would otherwise
/// play back dozens of messages one after another. Instead, the
/// current/queued message is discarded here and only the newest one is
/// shown – the user is guaranteed to see exactly one message.
void showOnlySnackBar(BuildContext context, SnackBar snackBar) {
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..clearSnackBars()
    ..showSnackBar(snackBar);
}
