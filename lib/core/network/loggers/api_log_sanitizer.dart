import 'dart:convert';

class ApiLogSanitizer {
  ApiLogSanitizer._();

  static const _exactSensitiveKeys = {
    'password',
    'authorization',
    'cookie',
    'setcookie',
    'secret',
    'apikey',
  };

  static bool isSensitiveKey(String key) {
    final normalized = key.toLowerCase().replaceAll(RegExp(r'[-_\s]'), '');
    return _exactSensitiveKeys.contains(normalized) ||
        normalized.contains('token');
  }

  static Map<String, String> maskHeaders(Map<String, String> headers) {
    return headers.map((key, value) {
      if (isSensitiveKey(key)) {
        return MapEntry(key, '***MASKED***');
      }
      return MapEntry(key, value);
    });
  }

  static Map<String, dynamic> maskMap(Map<String, dynamic> map) {
    return Map<String, dynamic>.from(
      map.map((key, value) => MapEntry(key, _maskEntry(key, value))),
    );
  }

  static String maskJsonString(String body) {
    if (body.isEmpty) return body;
    try {
      final decoded = jsonDecode(body);
      return const JsonEncoder.withIndent('  ').convert(maskValue(decoded));
    } catch (_) {
      return body;
    }
  }

  static dynamic _maskEntry(String key, dynamic value) {
    if (isSensitiveKey(key)) {
      return '***MASKED***';
    }
    return maskValue(value);
  }

  static dynamic maskValue(dynamic value) {
    if (value is Map) {
      return maskMap(Map<String, dynamic>.from(value));
    }
    if (value is List) {
      return value.map(maskValue).toList();
    }
    return value;
  }
}

