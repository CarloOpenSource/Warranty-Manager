import 'package:flutter/foundation.dart';

/// Central error logging.
///
/// Replaces silent `catch (_)` blocks at critical spots (saving,
/// imports, downloads) so failures are at least visible in the log
/// instead of disappearing completely. debugPrint is stripped in
/// release builds, so this never leaks into user-facing output.
void appLogError(String context, Object error, [StackTrace? stackTrace]) {
  debugPrint('[AppError][$context] $error');
  if (stackTrace != null) {
    debugPrint('$stackTrace');
  }
}
