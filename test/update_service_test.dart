import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/update_service.dart';

void main() {
  test('Versionsvergleich', () {
    expect(UpdateService.isNewer('v1.5.0', '1.4.0'), isTrue);
    expect(UpdateService.isNewer('1.4.1', '1.4.0'), isTrue);
    expect(UpdateService.isNewer('v1.4.0', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('v1.4.0-beta.2', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('V1.4Beta2', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('V1.4Beta1', '1.4.0'), isFalse);
    // Neue Beta-Versionen werden erkannt, wenn die installierte Version
    // ebenfalls eine Beta ist (Beta-Index im Versionsnamen).
    expect(UpdateService.isNewer('V1.4Beta3', '1.4.0-beta.2'), isTrue);
    expect(UpdateService.isNewer('V1.4Beta2', '1.4.0-beta.1'), isTrue);
    expect(UpdateService.isNewer('V1.4Beta2', '1.4.0-beta.2'), isFalse);
    // Stabile Version ist neuer als dieselbe Basis-Beta.
    expect(UpdateService.isNewer('V1.4.0', '1.4.0-beta.2'), isTrue);
    expect(UpdateService.isNewer('V1.4.0', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('V1.4.1', '1.4.0'), isTrue);
    expect(UpdateService.isNewer('v1.3.9', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('V2.0', '1.4.0'), isTrue);
    expect(UpdateService.isNewer('latest', '1.4.0'), isFalse);
  });
}
