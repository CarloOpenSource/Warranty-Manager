import 'package:flutter/material.dart';

/// Consistent design for cards, tiles, and buttons throughout the app.
/// Used by the Add screen, GroupedCard, Expiry screen, and the global theme.
class AppDesign {
  AppDesign._();

  /// Consistent corner radius for cards/tiles.
  static const double radius = 14.0;
  static const BorderRadius borderRadius =
      BorderRadius.all(Radius.circular(radius));

  /// Consistent corner radius for fields and smaller elements.
  static const double fieldRadius = 8.0;

  /// Card/tile decoration with a subtle border and soft shadow
  /// (works in light and dark mode).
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
