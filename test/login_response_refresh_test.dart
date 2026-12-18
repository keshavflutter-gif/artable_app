import 'package:artable_app/features/auth/data/models/login_response.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('generate-session style payload does not invent a refresh token', () {
    final response = LoginResponse.fromJson({
      'success': true,
      'message': 'Successful',
      'sessionToken': 'access_only_token',
    });

    expect(response.sessionToken, 'access_only_token');
    expect(response.refreshToken, isEmpty);
  });

  test('login payload keeps distinct refresh token', () {
    final response = LoginResponse.fromJson({
      'success': true,
      'sessionToken': 'access_token',
      'refreshToken': 'refresh_token_30d',
    });

    expect(response.sessionToken, 'access_token');
    expect(response.refreshToken, 'refresh_token_30d');
  });
}
