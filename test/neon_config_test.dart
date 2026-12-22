import 'package:flutter_test/flutter_test.dart';

import 'package:dukenyi/neon/neon_config.dart';

void main() {
  test('production Neon endpoints are configured for release builds', () {
    expect(NeonConfig.isConfigured, isTrue);
    expect(Uri.parse(NeonConfig.authBaseUrl).scheme, 'https');
    expect(Uri.parse(NeonConfig.apiBaseUrl).scheme, 'https');
    expect(NeonConfig.authBaseUrl, endsWith('/neondb/auth'));
    expect(NeonConfig.apiBaseUrl, isNot(endsWith('/')));
  });
}
