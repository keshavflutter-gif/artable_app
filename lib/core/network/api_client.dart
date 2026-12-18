import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:artable_app/features/auth/data/models/login_response.dart';
import 'api_config.dart';
import 'api_exception.dart';
import 'api_session_callbacks.dart';
import 'network_utils.dart';
import 'loggers/achievements_api_debug_logger.dart';
import 'loggers/auth_api_debug_logger.dart';
import 'loggers/categories_api_debug_logger.dart';
import 'loggers/challenge_detail_api_debug_logger.dart';
import 'loggers/change_password_api_debug_logger.dart';
import 'loggers/edit_profile_api_debug_logger.dart';
import 'loggers/forgot_password_api_debug_logger.dart';
import 'loggers/home_api_debug_logger.dart';
import 'loggers/leaderboard_api_debug_logger.dart';
import 'loggers/login_api_debug_logger.dart';
import 'loggers/logout_api_debug_logger.dart';
import 'loggers/register_api_debug_logger.dart';
import 'loggers/resend_otp_api_debug_logger.dart';
import 'loggers/reset_password_api_debug_logger.dart';
import 'loggers/rewards_api_debug_logger.dart';
import 'loggers/stats_api_debug_logger.dart';
import 'loggers/token_verify_api_debug_logger.dart';
import 'loggers/trending_videos_api_debug_logger.dart';
import 'loggers/create_video_api_debug_logger.dart';
import 'loggers/user_detail_api_debug_logger.dart';
import 'loggers/verify_otp_api_debug_logger.dart';
import 'loggers/winners_api_debug_logger.dart';
import 'loggers/profile_api_debug_logger.dart';
import 'loggers/studio_filters_api_debug_logger.dart';

class ApiClient {
  ApiClient({
    http.Client? client,
    String? baseUrl,
    this.sessionCallbacks,
  })  : _client = client ?? http.Client(),
        _baseUrl = baseUrl ?? ApiConfig.baseUrl;

  final http.Client _client;
  final String _baseUrl;
  final ApiSessionCallbacks? sessionCallbacks;

  Future<String?>? _refreshInProgress;

  /// Last [generate-session] outcome — used to avoid logging out on network blips.
  _SessionRefreshOutcome _lastRefreshOutcome = _SessionRefreshOutcome.none;

  Future<Map<String, dynamic>> get(
    String path, {
    Map<String, String>? headers,
  }) {
    return _executeWithAuthRetry(
      path: path,
      headers: headers,
      send: (requestHeaders) {
        final uri = Uri.parse('$_baseUrl$path');
        return _client.get(uri, headers: requestHeaders);
      },
    );
  }

  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) {
    return _executeWithAuthRetry(
      path: path,
      body: body,
      headers: headers,
      send: (requestHeaders) {
        final uri = Uri.parse('$_baseUrl$path');
        return _client.post(
          uri,
          headers: requestHeaders,
          body: jsonEncode(body ?? {}),
        );
      },
    );
  }

  Future<Map<String, dynamic>> put(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) {
    return _executeWithAuthRetry(
      path: path,
      body: body,
      headers: headers,
      send: (requestHeaders) {
        final uri = Uri.parse('$_baseUrl$path');
        return _client.put(
          uri,
          headers: requestHeaders,
          body: jsonEncode(body ?? {}),
        );
      },
    );
  }

  Future<Map<String, dynamic>> delete(
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) {
    return _executeWithAuthRetry(
      path: path,
      body: body,
      headers: headers,
      send: (requestHeaders) {
        final uri = Uri.parse('$_baseUrl$path');
        return _client.delete(
          uri,
          headers: requestHeaders,
          body: body != null ? jsonEncode(body) : null,
        );
      },
    );
  }

  Future<Map<String, dynamic>> getPresignedUrl({
    required String fileName,
    required String fileType,
    required String folder,
    Map<String, String>? headers,
  }) async {
    final body = <String, dynamic>{
      'fileName': fileName,
      'fileType': fileType,
      'folder': folder,
    };
    return post(
      '/file-upload/presigned-url',
      body: body,
      headers: headers,
    );
  }

  Future<bool> uploadFileToPresignedUrl({
    required String uploadUrl,
    required List<int> bytes,
    required String contentType,
  }) async {
    try {
      final uri = Uri.parse(uploadUrl);
      final response = await _client.put(
        uri,
        headers: {
          'Content-Type': contentType,
        },
        body: bytes,
      );
      final isSuccess = response.statusCode >= 200 && response.statusCode < 300;
      if (!isSuccess) {
        debugPrint(
            '=== STORAGE UPLOAD === Video PUT status: ${response.statusCode}, body: ${response.body}');
      } else {
        debugPrint(
            '=== STORAGE UPLOAD === Video PUT status: ${response.statusCode} completed');
      }
      return isSuccess;
    } catch (e) {
      debugPrint('=== STORAGE UPLOAD === Video PUT upload error: $e');
      return false;
    }
  }

  Future<bool> uploadStreamToPresignedUrl({
    required String uploadUrl,
    required Stream<List<int>> byteStream,
    required int contentLength,
    required String contentType,
    void Function(int sent, int total)? onProgress,
  }) async {
    try {
      final request = http.StreamedRequest('PUT', Uri.parse(uploadUrl));
      request.headers['Content-Type'] = contentType;
      request.contentLength = contentLength;

      var sent = 0;
      final sub = byteStream.listen(
        (chunk) {
          sent += chunk.length;
          request.sink.add(chunk);
          final reported = sent > contentLength ? contentLength : sent;
          onProgress?.call(reported, contentLength);
        },
        onError: (Object e, StackTrace st) {
          request.sink.addError(e, st);
        },
        onDone: () {
          request.sink.close();
        },
        cancelOnError: true,
      );

      final response = await _client.send(request);
      await sub.cancel();
      await response.stream.drain<void>();
      final isSuccess = response.statusCode >= 200 && response.statusCode < 300;
      if (!isSuccess) {
        debugPrint(
            '=== STORAGE UPLOAD === Video PUT status: ${response.statusCode}');
      } else {
        debugPrint(
            '=== STORAGE UPLOAD === Video PUT status: ${response.statusCode} completed');
      }
      return isSuccess;
    } catch (e) {
      debugPrint('=== STORAGE UPLOAD === Video PUT upload error: $e');
      return false;
    }
  }


  Future<Map<String, dynamic>> _executeWithAuthRetry({
    required String path,
    required Future<http.Response> Function(Map<String, String> headers) send,
    Map<String, dynamic>? body,
    Map<String, String>? headers,
    bool hasRetried = false,
  }) async {
    var requestHeaders = {
      'Content-Type': 'application/json',
      ...?headers,
    };

    if (!hasRetried &&
        sessionCallbacks != null &&
        !_isAuthPublicPath(path) &&
        _hasAuthorization(requestHeaders)) {
      final currentToken = _bearerFromHeaders(requestHeaders);
      if (_isJwtExpired(currentToken)) {
        debugPrint('[SESSION_REFRESH] Access token expired. Refreshing before $path');
        final newSessionToken = await _refreshSessionToken();
        if (newSessionToken != null && newSessionToken.isNotEmpty) {
          requestHeaders = await _headersWithRefreshedTokens(requestHeaders, newSessionToken);
        }
      }
    }

    _logRequest(
      method: _methodForPath(path, body),
      path: path,
      headers: requestHeaders,
      body: body,
    );

    try {
      final response = await send(requestHeaders);
      _logResponse(path, response);

      if (_shouldRefreshSession(
        path: path,
        statusCode: response.statusCode,
        headers: requestHeaders,
        hasRetried: hasRetried,
        responseBody: response.body,
      )) {
        final newSessionToken = await _refreshSessionToken();
        if (newSessionToken == null || newSessionToken.isEmpty) {
          // Only force logout when the refresh token itself was rejected.
          // Network / server errors must not clear a still-valid local session.
          if (_lastRefreshOutcome == _SessionRefreshOutcome.unauthorized) {
            await sessionCallbacks!.onRefreshFailed();
          }
          return _decodeResponse(response);
        }

        final retryHeaders = await _headersWithRefreshedTokens(
          requestHeaders,
          newSessionToken,
        );

        final retryResponse = await send(retryHeaders);
        _logResponse(path, retryResponse);
        return _decodeResponse(retryResponse);
      }

      return _decodeResponse(response);
    } on TimeoutException catch (e) {
      debugPrint('=== API REQUEST TIMEOUT === Path: $path === $e');
      throw ApiException(NetworkUtils.timeoutMessage);
    } on SocketException catch (e) {
      debugPrint('=== API SOCKET ERROR === Path: $path === $e');
      throw ApiException(NetworkUtils.messageForTransportError(e));
    } on http.ClientException catch (e) {
      debugPrint('=== API CLIENT ERROR === Path: $path === $e');
      throw ApiException(NetworkUtils.messageForTransportError(e));
    } catch (e) {
      if (e is ApiException) rethrow;
      debugPrint('=== API REQUEST ERROR === Path: $path');
      debugPrint('=== Error Type: ${e.runtimeType} ===');
      debugPrint('=== Error Detail: $e ===');
      // Do not always blame Wi‑Fi — server may be down while device is online.
      throw ApiException(NetworkUtils.messageForTransportError(e));
    }
  }

  bool _isAuthPublicPath(String path) {
    return path == '/auth/login' ||
        path == '/auth/register' ||
        path == '/auth/verify-otp' ||
        path == '/auth/resend-otp' ||
        path == '/auth/forgot-password' ||
        path == '/auth/social-login' ||
        path == '/auth/generate-session' ||
        path.startsWith('/auth/reset-password');
  }

  bool _hasAuthorization(Map<String, String> headers) {
    return headers.keys.any((k) => k.toLowerCase() == 'authorization');
  }

  String? _bearerFromHeaders(Map<String, String> headers) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() != 'authorization') continue;
      final value = entry.value.trim();
      if (value.toLowerCase().startsWith('bearer ')) {
        return value.substring(7).trim();
      }
      return value;
    }
    return null;
  }

  bool _isJwtExpired(String? token, {Duration skew = const Duration(seconds: 30)}) {
    if (token == null || token.isEmpty) return false;
    try {
      final parts = token.split('.');
      if (parts.length < 2) return false;
      final payloadString = utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
      final payload = jsonDecode(payloadString);
      if (payload is! Map || payload['exp'] is! num) return false;
      final expiry = DateTime.fromMillisecondsSinceEpoch(
        (payload['exp'] as num).toInt() * 1000,
        isUtc: true,
      );
      return DateTime.now().toUtc().isAfter(expiry.subtract(skew));
    } catch (_) {
      return false;
    }
  }

  bool _isInvalidTokenResponse(int statusCode, String? responseBody) {
    if (statusCode != 401 && statusCode != 403) return false;
    final body = (responseBody ?? '').toLowerCase();

    // Business validation errors can also be 401 (e.g. change-password with a
    // wrong current password returns "Invalid Old Password"). Those must NOT
    // trigger session refresh / forced logout.
    if (body.contains('invalid old password') ||
        body.contains('old password') ||
        body.contains('current password') ||
        body.contains('incorrect password') ||
        body.contains('wrong password')) {
      return false;
    }

    if (statusCode == 401) {
      if (body.isEmpty) return true;
      return body.contains('invalid token') ||
          body.contains('token expired') ||
          body.contains('expired token') ||
          body.contains('jwt') ||
          body.contains('unauthorized') ||
          body.contains('no token') ||
          body.contains('authentication');
    }

    return body.contains('invalid token') ||
        body.contains('token expired') ||
        body.contains('expired token') ||
        body.contains('jwt expired') ||
        body.contains('jwt malformed') ||
        body.contains('unauthorized');
  }

  Future<Map<String, String>> _headersWithRefreshedTokens(
    Map<String, String> current,
    String newSessionToken,
  ) async {
    final refreshedRefreshToken = await sessionCallbacks?.getRefreshToken();
    return {
      ...current,
      'Authorization': 'Bearer $newSessionToken',
      if (refreshedRefreshToken != null && refreshedRefreshToken.isNotEmpty)
        'Refresh-Token': refreshedRefreshToken,
    };
  }

  bool _shouldRefreshSession({
    required String path,
    required int statusCode,
    required Map<String, String> headers,
    required bool hasRetried,
    String? responseBody,
  }) {
    if (hasRetried || sessionCallbacks == null) return false;
    if (_isAuthPublicPath(path)) return false;
    if (!_hasAuthorization(headers)) return false;
    return _isInvalidTokenResponse(statusCode, responseBody);
  }

  Future<String?> _refreshSessionToken() {
    return _refreshInProgress ??= _performSessionRefresh().whenComplete(() {
      _refreshInProgress = null;
    });
  }

  /// Refreshes the access JWT when expired so cold starts keep the user on home.
  Future<String?> ensureValidSession() async {
    if (sessionCallbacks == null) return null;
    final token = await sessionCallbacks!.getSessionToken();
    if (token == null || token.isEmpty || token == 'design_preview') {
      return token;
    }
    if (!_isJwtExpired(token)) return token;
    return _refreshSessionToken();
  }

  Future<String?> _performSessionRefresh() async {
    final callbacks = sessionCallbacks;
    if (callbacks == null) {
      _lastRefreshOutcome = _SessionRefreshOutcome.invalidResponse;
      return null;
    }

    final sessionToken = await callbacks.getSessionToken();
    final refreshToken = await callbacks.getRefreshToken();
    if (refreshToken == null ||
        refreshToken.isEmpty ||
        refreshToken == 'design_preview') {
      debugPrint('[SESSION_REFRESH] No valid refreshToken available in storage.');
      _lastRefreshOutcome = _SessionRefreshOutcome.unauthorized;
      return null;
    }

    // Access token reused as refresh (legacy bug) cannot renew the session.
    if (refreshToken == sessionToken || _isJwtExpired(refreshToken)) {
      debugPrint(
        '[SESSION_REFRESH] Refresh token missing/expired/corrupt. Re-login required.',
      );
      _lastRefreshOutcome = _SessionRefreshOutcome.unauthorized;
      return null;
    }

    final uri = Uri.parse('$_baseUrl/auth/generate-session');
    final accessToken = sessionToken?.trim();
    final refreshHeaders = {
      'Content-Type': 'application/json',
      // Prefer Refresh-Token; Authorization is optional. Sending a still-valid
      // access token is fine; expired access is omitted (Refresh-Token alone works).
      if (accessToken != null &&
          accessToken.isNotEmpty &&
          !_isJwtExpired(accessToken))
        'Authorization': 'Bearer $accessToken',
      'Refresh-Token': refreshToken,
      'x-refresh-token': refreshToken,
    };
    final refreshBody = jsonEncode({
      'refreshToken': refreshToken,
      'refresh_token': refreshToken,
    });

    debugPrint('=== GENERATE SESSION (TOKEN REFRESH) REQUEST ===');
    debugPrint('URL: $uri');
    debugPrint('Headers: $refreshHeaders');

    try {
      final response = await _client.post(
        uri,
        headers: refreshHeaders,
        body: refreshBody,
      );

      debugPrint('=== GENERATE SESSION (TOKEN REFRESH) RESPONSE ===');
      debugPrint('Status Code: ${response.statusCode}');
      debugPrint('Response: ${response.body}');

      if (response.statusCode < 200 || response.statusCode >= 300) {
        debugPrint(
          '[SESSION_REFRESH] Generate-session returned HTTP ${response.statusCode}',
        );
        _lastRefreshOutcome = (response.statusCode == 401 ||
                response.statusCode == 403)
            ? _SessionRefreshOutcome.unauthorized
            : _SessionRefreshOutcome.invalidResponse;
        return null;
      }

      Map<String, dynamic>? decoded;
      if (response.body.isNotEmpty) {
        final raw = jsonDecode(response.body);
        if (raw is Map<String, dynamic>) {
          decoded = raw;
        } else if (raw is Map) {
          decoded = Map<String, dynamic>.from(raw);
        }
      }

      if (decoded == null) {
        _lastRefreshOutcome = _SessionRefreshOutcome.invalidResponse;
        return null;
      }

      final sessionResponse = LoginResponse.fromJson(decoded);
      if (sessionResponse.sessionToken.isEmpty) {
        _lastRefreshOutcome = _SessionRefreshOutcome.invalidResponse;
        return null;
      }

      final incomingRefresh = sessionResponse.refreshToken.trim();
      final shouldPersistRefresh = incomingRefresh.isNotEmpty &&
          incomingRefresh != sessionResponse.sessionToken;

      await callbacks.updateSessionTokens(
        sessionToken: sessionResponse.sessionToken,
        refreshToken: shouldPersistRefresh ? incomingRefresh : null,
      );

      _lastRefreshOutcome = _SessionRefreshOutcome.success;
      debugPrint('[SESSION_REFRESH] Tokens refreshed successfully!');
      return sessionResponse.sessionToken;
    } on TimeoutException catch (e) {
      debugPrint('[SESSION_REFRESH] Timeout: $e');
      _lastRefreshOutcome = _SessionRefreshOutcome.network;
      return null;
    } on SocketException catch (e) {
      debugPrint('[SESSION_REFRESH] Socket error: $e');
      _lastRefreshOutcome = _SessionRefreshOutcome.network;
      return null;
    } on http.ClientException catch (e) {
      debugPrint('[SESSION_REFRESH] Client error: $e');
      _lastRefreshOutcome = _SessionRefreshOutcome.network;
      return null;
    } catch (e) {
      debugPrint('[SESSION_REFRESH] Unexpected error: $e');
      _lastRefreshOutcome = _SessionRefreshOutcome.network;
      return null;
    }
  }

  void _logRequest({
    required String method,
    required String path,
    required Map<String, String> headers,
    Map<String, dynamic>? body,
  }) {
    final fullUrl = '$_baseUrl$path';

    if (path == '/auth/login') {
      AuthApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
        apiLabel: 'LOGIN',
      );
      return;
    }
    if (path == '/auth/social-login') {
      AuthApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
        apiLabel: 'SOCIAL LOGIN',
      );
      return;
    }
    if (path == '/auth/register') {
      AuthApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
        apiLabel: 'REGISTER',
      );
      return;
    }
    if (path == '/auth/verify-otp') {
      AuthApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
        apiLabel: 'VERIFY OTP',
      );
      return;
    }
    if (path == '/auth/resend-otp') {
      AuthApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
        apiLabel: 'RESEND OTP',
      );
      return;
    }
    if (path == '/auth/forgot-password') {
      AuthApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
        apiLabel: 'FORGOT PASSWORD',
      );
      return;
    }
    if (path == '/auth/reset-password/token-verify') {
      AuthApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
        apiLabel: 'TOKEN VERIFY',
      );
      return;
    }
    if (path == '/auth/reset-password') {
      AuthApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
        apiLabel: 'RESET PASSWORD',
      );
      return;
    }
    if (path == '/auth/logout') {
      AuthApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
        apiLabel: 'LOGOUT',
      );
      return;
    }
    if (path.startsWith('/user/')) {
      AuthApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
        apiLabel: 'GET USER DETAIL',
      );
      return;
    }
    if (path == '/user') {
      AuthApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
        apiLabel: 'UPDATE PROFILE',
      );
      return;
    }
    if (path.startsWith('/app/categories')) {
      CategoriesApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
      );
      return;
    }
    if (path.startsWith('/app/challenges')) {
      ChallengeDetailApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
      );
      return;
    }
    if (path.startsWith('/app/videos/trending')) {
      TrendingVideosApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
      );
      return;
    }
    if (path.startsWith('/app/studio')) {
      StudioFiltersApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
      );
      return;
    }
    if (path == '/app/videos' && method.toUpperCase() == 'POST') {
      CreateVideoApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
        body: body,
      );
      return;
    }
    if (path.startsWith('/app/leaderboard')) {
      LeaderboardApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
      );
      return;
    }
    if (path.startsWith('/app/rewards')) {
      RewardsApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
      );
      return;
    }
    if (path.startsWith('/app/profile')) {
      ProfileApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
      );
      return;
    }
    if (path.startsWith('/app/winners')) {
      WinnersApiDebugLogger.logRequest(
        method: method,
        url: fullUrl,
        headers: headers,
      );
      return;
    }

    AuthApiDebugLogger.logRequest(
      method: method,
      url: fullUrl,
      headers: headers,
      body: body,
      apiLabel: path.replaceAll('/', ' ').trim().toUpperCase(),
    );
  }

  String _methodForPath(String path, Map<String, dynamic>? body) {
    if (path == '/auth/login' ||
        path == '/auth/social-login' ||
        path == '/auth/register' ||
        path == '/auth/verify-otp' ||
        path == '/auth/resend-otp' ||
        path == '/auth/forgot-password' ||
        path == '/auth/reset-password/token-verify' ||
        path == '/auth/reset-password' ||
        path == '/auth/logout') {
      return 'POST';
    }
    if (path == '/user' && body != null) {
      return 'PUT';
    }
    if (body != null) {
      return 'POST';
    }
    return 'GET';
  }

  void _logResponse(String path, http.Response response) {
    final fullUrl = '$_baseUrl$path';

    if (path == '/auth/login') {
      Map<String, dynamic>? responseData;
      if (response.body.isNotEmpty) {
        try {
          final raw = jsonDecode(response.body);
          if (raw is Map<String, dynamic>) {
            responseData = raw;
          } else if (raw is Map) {
            responseData = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
      }
      AuthApiDebugLogger.logResponse(
        apiLabel: 'LOGIN',
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
      LoginApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
    } else if (path == '/auth/social-login') {
      Map<String, dynamic>? responseData;
      if (response.body.isNotEmpty) {
        try {
          final raw = jsonDecode(response.body);
          if (raw is Map<String, dynamic>) {
            responseData = raw;
          } else if (raw is Map) {
            responseData = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
      }
      AuthApiDebugLogger.logResponse(
        apiLabel: 'SOCIAL LOGIN',
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
    } else if (path == '/auth/register') {
      Map<String, dynamic>? responseData;
      if (response.body.isNotEmpty) {
        try {
          final raw = jsonDecode(response.body);
          if (raw is Map<String, dynamic>) {
            responseData = raw;
          } else if (raw is Map) {
            responseData = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
      }
      AuthApiDebugLogger.logResponse(
        apiLabel: 'REGISTER',
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
      RegisterApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
    } else if (path == '/auth/verify-otp') {
      Map<String, dynamic>? responseData;
      if (response.body.isNotEmpty) {
        try {
          final raw = jsonDecode(response.body);
          if (raw is Map<String, dynamic>) {
            responseData = raw;
          } else if (raw is Map) {
            responseData = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
      }
      AuthApiDebugLogger.logResponse(
        apiLabel: 'VERIFY OTP',
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
      VerifyOtpApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
    } else if (path == '/auth/resend-otp') {
      Map<String, dynamic>? responseData;
      if (response.body.isNotEmpty) {
        try {
          final raw = jsonDecode(response.body);
          if (raw is Map<String, dynamic>) {
            responseData = raw;
          } else if (raw is Map) {
            responseData = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
      }
      AuthApiDebugLogger.logResponse(
        apiLabel: 'RESEND OTP',
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
      ResendOtpApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
    } else if (path == '/auth/forgot-password') {
      Map<String, dynamic>? responseData;
      if (response.body.isNotEmpty) {
        try {
          final raw = jsonDecode(response.body);
          if (raw is Map<String, dynamic>) {
            responseData = raw;
          } else if (raw is Map) {
            responseData = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
      }
      AuthApiDebugLogger.logResponse(
        apiLabel: 'FORGOT PASSWORD',
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
      ForgotPasswordApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
    } else if (path == '/auth/reset-password/token-verify') {
      Map<String, dynamic>? responseData;
      if (response.body.isNotEmpty) {
        try {
          final raw = jsonDecode(response.body);
          if (raw is Map<String, dynamic>) {
            responseData = raw;
          } else if (raw is Map) {
            responseData = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
      }
      AuthApiDebugLogger.logResponse(
        apiLabel: 'TOKEN VERIFY',
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
      TokenVerifyApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
    } else if (path == '/auth/reset-password') {
      Map<String, dynamic>? responseData;
      if (response.body.isNotEmpty) {
        try {
          final raw = jsonDecode(response.body);
          if (raw is Map<String, dynamic>) {
            responseData = raw;
          } else if (raw is Map) {
            responseData = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
      }
      AuthApiDebugLogger.logResponse(
        apiLabel: 'RESET PASSWORD',
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
      ResetPasswordApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
    } else if (path == '/auth/logout') {
      Map<String, dynamic>? responseData;
      if (response.body.isNotEmpty) {
        try {
          final raw = jsonDecode(response.body);
          if (raw is Map<String, dynamic>) {
            responseData = raw;
          } else if (raw is Map) {
            responseData = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
      }
      AuthApiDebugLogger.logResponse(
        apiLabel: 'LOGOUT',
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
      LogoutApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
    } else if (path == '/user/change-password') {
      Map<String, dynamic>? responseData;
      if (response.body.isNotEmpty) {
        try {
          final raw = jsonDecode(response.body);
          if (raw is Map<String, dynamic>) {
            responseData = raw;
          } else if (raw is Map) {
            responseData = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
      }
      AuthApiDebugLogger.logResponse(
        apiLabel: 'CHANGE PASSWORD',
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
      ChangePasswordApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
    } else if (path.startsWith('/user/')) {
      Map<String, dynamic>? responseData;
      if (response.body.isNotEmpty) {
        try {
          final raw = jsonDecode(response.body);
          if (raw is Map<String, dynamic>) {
            responseData = raw;
          } else if (raw is Map) {
            responseData = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
      }
      AuthApiDebugLogger.logResponse(
        apiLabel: 'GET USER DETAIL',
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
      UserDetailApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
        responseData: responseData,
      );
    } else if (path == '/user') {
      AuthApiDebugLogger.logResponse(
        apiLabel: 'UPDATE PROFILE',
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
      EditProfileApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else if (path == '/app/home') {
      HomeApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else if (path == '/app/profile/achievements') {
      AchievementsApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else if (path == '/app/profile/stats') {
      StatsApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else if (path == '/app/profile') {
      ProfileApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else if (path.startsWith('/app/categories')) {
      CategoriesApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else if (path.startsWith('/app/challenges')) {
      ChallengeDetailApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else if (path.startsWith('/app/videos/trending')) {
      TrendingVideosApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else if (path.startsWith('/app/studio')) {
      StudioFiltersApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else if (path == '/app/videos') {
      CreateVideoApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else if (path.startsWith('/app/leaderboard')) {
      LeaderboardApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else if (path.startsWith('/app/rewards')) {
      RewardsApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else if (path.startsWith('/app/winners')) {
      WinnersApiDebugLogger.logResponse(
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    } else {
      AuthApiDebugLogger.logResponse(
        apiLabel: path.replaceAll('/', ' ').trim().toUpperCase(),
        statusCode: response.statusCode,
        responseBody: response.body,
        url: fullUrl,
      );
    }
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    Map<String, dynamic>? decoded;
    if (response.body.isNotEmpty) {
      final raw = jsonDecode(response.body);
      if (raw is Map<String, dynamic>) {
        decoded = raw;
      } else if (raw is Map) {
        decoded = Map<String, dynamic>.from(raw);
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return decoded ?? {};
    }

    final message = _extractErrorMessage(decoded) ??
        'Request failed with status ${response.statusCode}';
    throw ApiException(
      message,
      statusCode: response.statusCode,
      data: decoded,
    );
  }

  String? _extractErrorMessage(Map<String, dynamic>? decoded) {
    if (decoded == null) return null;

    // 1. Check details array first (e.g. Zod / Prisma / validation errors: [{"path": "password", "message": "password must be min 8 char"}])
    final details = decoded['details'];
    if (details is List && details.isNotEmpty) {
      final messages = <String>[];
      for (final item in details) {
        if (item is String && item.trim().isNotEmpty) {
          messages.add(item.trim());
        } else if (item is Map) {
          final m = item['message'] ?? item['msg'] ?? item['error'];
          if (m is String && m.trim().isNotEmpty) {
            messages.add(m.trim());
          }
        }
      }
      if (messages.isNotEmpty) {
        return messages.join(', ');
      }
    }

    // 2. Check errors array (e.g. [{"field": "email", "message": "..."}])
    final errors = decoded['errors'];
    if (errors is List && errors.isNotEmpty) {
      final messages = <String>[];
      for (final item in errors) {
        if (item is String && item.trim().isNotEmpty) {
          messages.add(item.trim());
        } else if (item is Map) {
          final m = item['message'] ?? item['msg'] ?? item['error'];
          if (m is String && m.trim().isNotEmpty) {
            messages.add(m.trim());
          }
        }
      }
      if (messages.isNotEmpty) {
        return messages.join(', ');
      }
    }

    // 3. Check error string
    final error = decoded['error'];
    if (error is String) {
      final trimmed = error.trim();
      final lower = trimmed.toLowerCase();
      if (trimmed.isNotEmpty &&
          lower != 'null' &&
          lower != 'undefined') {
        return trimmed;
      }
    }

    // 4. Check main message string
    final message = decoded['message'];
    if (message is String) {
      final trimmed = message.trim();
      final lower = trimmed.toLowerCase();
      if (trimmed.isNotEmpty &&
          lower != 'null' &&
          lower != 'undefined') {
        return trimmed;
      }
    }

    return null;
  }
}

enum _SessionRefreshOutcome {
  none,
  success,
  network,
  unauthorized,
  invalidResponse,
}