import 'package:flutter_test/flutter_test.dart';
import 'package:dukenyi/models/userrole.dart';
import 'package:dukenyi/neon/neon_api.dart';

void main() {
  test('developer access survives the cached session round trip', () {
    final session = NeonSession.fromProfile({
      'userId': 'developer-1',
      'email': 'dev@example.test',
      'role': 'owner',
      'shopId': 'shop-developer-1',
      'isDeveloper': true,
    });

    expect(session.isDeveloper, isTrue);
    expect(session.role, UserRole.owner);

    final restored = NeonSession.fromJson(session.toJson());
    expect(restored.isDeveloper, isTrue);
    expect(restored.shopId, session.shopId);
  });

  test('developer access is off when the profile does not grant it', () {
    final session = NeonSession.fromProfile({
      'userId': 'customer-1',
      'email': 'owner@example.test',
      'role': 'owner',
      'shopId': 'shop-customer-1',
    });

    expect(session.isDeveloper, isFalse);
  });
}
