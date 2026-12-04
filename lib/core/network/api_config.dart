class ApiConfig {
  ApiConfig._();

  /// Single source of truth for the backend domain.
  ///
  /// Override at build time without editing code:
  /// `flutter build apk --dart-define=API_BASE_URL=https://api.yourdomain.com`
  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://server.keshavinfotechdemo2.com:3055',
  );
}
