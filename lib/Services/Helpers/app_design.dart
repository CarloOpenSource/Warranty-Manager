import 'package:flutter/material.dart';

/// Einheitliches Design für Karten, Kacheln und Buttons in der gesamten App.
/// Wird von Add-Screen, GroupedCard, Expiry-Screen und dem globalen Theme genutzt.
class AppDesign {
  AppDesign._();

  /// Einheitlicher Eckenradius für Karten/Kacheln.
  static const double radius = 14.0;
  static const BorderRadius borderRadius =
      BorderRadius.all(Radius.circular(radius));

  /// Einheitlicher Eckenradius für Felder und kleinere Elemente.
  static const double fieldRadius = 8.0;

  /// Karten-/Kachel-Dekoration mit dezentem Rahmen und weichem Schatten
  /// (funktioniert in Light- und Dark-Mode).
  static BoxDecoration tileDecoration(BuildContext context, {Color? color}) {
    return BoxDecoration(
      color: color ?? Theme.of(context).cardColor,
      borderRadius: borderRadius,
      border: Border.all(
        color: Theme.of(context).dividerColor.withValues(alpha: 0.15),
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.05),
          blurRadius: 10,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }
}
