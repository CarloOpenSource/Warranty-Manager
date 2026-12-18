import 'package:flutter_test/flutter_test.dart';
import 'package:garantiemanager/Services/update_service.dart';

void main() {
  test('Versionsvergleich', () {
    expect(UpdateService.isNewer('v1.5.0', '1.4.0'), isTrue);
    expect(UpdateService.isNewer('1.4.1', '1.4.0'), isTrue);
    expect(UpdateService.isNewer('v1.4.0', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('v1.4.0-beta.2', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('v1.3.9', '1.4.0'), isFalse);
    expect(UpdateService.isNewer('V2.0', '1.4.0'), isTrue);
    expect(UpdateService.isNewer('latest', '1.4.0'), isFalse);
  });
}
