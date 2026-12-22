import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('alle registrierten Lizenz-Assets existieren und sind deklariert',
      () {
    final source =
        File('lib/services/settings_provider.dart').readAsStringSync();
    final registered = RegExp(r"assets/licenses/[A-Za-z0-9_\-]+\.txt")
        .allMatches(source)
        .map((m) => m.group(0)!)
        .toSet();
    expect(registered, isNotEmpty);

    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec.contains('assets/licenses/'), isTrue,
        reason: 'assets/licenses/ muss in pubspec.yaml stehen');

    for (final asset in registered) {
      final file = File(asset);
      expect(file.existsSync(), isTrue, reason: '$asset fehlt');
      expect(file.lengthSync(), greaterThan(0), reason: '$asset ist leer');
    }
  });

  test('Tesseract und Leptonica sind nirgends mehr referenziert', () {
    final offenders = <String>[];
    for (final dir in ['lib', 'assets', 'test', 'tool']) {
      final d = Directory(dir);
      if (!d.existsSync()) continue;
      for (final f in d.listSync(recursive: true).whereType<File>()) {
        if (!RegExp(r'\.(dart|txt|json|yaml|md)$').hasMatch(f.path)) continue;
        // Die Prüfung selbst enthält die Suchbegriffe – auslassen.
        if (f.path.endsWith('licenses_test.dart')) continue;
        final content = f.readAsStringSync();
        if (RegExp(r'tesseract|leptonica', caseSensitive: false)
            .hasMatch(content)) {
          offenders.add(f.path);
        }
      }
    }
    final pubspec = File('pubspec.yaml').readAsStringSync();
    if (RegExp(r'tesseract|leptonica', caseSensitive: false).hasMatch(pubspec)) {
      offenders.add('pubspec.yaml');
    }
    expect(offenders, isEmpty, reason: 'Noch referenziert in: $offenders');
  });
}
