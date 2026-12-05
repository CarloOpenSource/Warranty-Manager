import 'package:flutter/material.dart';

/// Zeigt eine SnackBar an, ohne eine Warteschlange aufzubauen.
///
/// Bei schnell wiederholten Aktionen (Spam) würde `showSnackBar` sonst
/// dutzende Meldungen nacheinander abspielen. Hier wird stattdessen die
/// aktuelle/queued Meldung verworfen und nur die neueste angezeigt –
/// der Nutzer sieht garantiert genau eine Meldung.
void showOnlySnackBar(BuildContext context, SnackBar snackBar) {
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..clearSnackBars()
    ..showSnackBar(snackBar);
}
