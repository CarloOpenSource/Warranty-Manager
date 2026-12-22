import 'package:flutter/material.dart';

const Duration _vorwaertsDauer = Duration(milliseconds: 300);
const Duration _rueckwaertsDauer = Duration(milliseconds: 240);
const Curve _vorwaertsKurve = Curves.fastOutSlowIn;
const Curve _rueckwaertsKurve = Curves.easeInCubic;

/// Consistent, smooth page transition.
///
/// - The new page glides in gently from the right while fading in.
/// - The old page shifts slightly to the left and is dimmed a little.
/// - Each page sits in its own RepaintBoundary. During the transition
///   only the moving layer is repainted, not the whole tree.
/// - Uses only Transform and Opacity, therefore GPU-friendly.
Route<T> smoothRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    opaque: true,
    pageBuilder: (_, _, _) => page,
    transitionDuration: _vorwaertsDauer,
    reverseTransitionDuration: _rueckwaertsDauer,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final eingang = CurvedAnimation(
        parent: animation,
        curve: _vorwaertsKurve,
        reverseCurve: _rueckwaertsKurve,
      );

      final ausgang = CurvedAnimation(
        parent: secondaryAnimation,
        curve: _vorwaertsKurve,
        reverseCurve: _rueckwaertsKurve,
      );

      return RepaintBoundary(
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.06, 0),
            end: Offset.zero,
          ).animate(eingang),
          child: FadeTransition(
            opacity: eingang,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset.zero,
                end: const Offset(-0.03, 0),
              ).animate(ausgang),
              child: FadeTransition(
                opacity: Tween<double>(begin: 1.0, end: 0.9).animate(ausgang),
                child: child,
              ),
            ),
          ),
        ),
      );
    },
  );
}