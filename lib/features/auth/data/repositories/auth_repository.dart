import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:artable_app/core/constants/api_constants.dart';
import 'package:artable_app/core/network/api_auth_headers.dart';
import 'package:artable_app/core/network/api_client.dart';
import 'package:artable_app/core/network/api_exception.dart';
import 'package:artable_app/core/network/api_session_callbacks_factory.dart';
import 'package:artable_app/core/storage/auth_storage_service.dart';
import '../models/change_password_request.dart';
import '../models/change_password_response.dart';
import '../models/forgot_password_request.dart';
import '../models/forgot_password_response.dart';
import '../models/login_request.dart';
import '../models/login_response.dart';
import '../models/logout_response.dart';
import '../models/register_request.dart';
import '../models/register_response.dart';
import '../models/resend_otp_request.dart';
import '../models/resend_otp_response.dart';
import '../models/reset_password_request.dart';
import '../models/reset_password_response.dart';
import '../models/social_login_request.dart';
import '../models/token_verify_request.dart';
import '../models/token_verify_response.dart';
import '../models/update_profile_request.dart';
import '../models/user_info.dart';
import '../models/verify_otp_request.dart';
import '../models/verify_otp_response.dart';

class AuthRepository {
  AuthRepository({
    ApiClient? apiClient,
    AuthStorageService? storageService,
    void Function({
      required String sessionToken,
      String? refreshToken,
    })? onTokensRefreshed,
    Future<void> Function()? onSessionRefreshFailed,
  }) : _storageService = storageService ?? AuthStorageService() {
    _apiClient = apiClient ??
        ApiClient(
          sessionCallbacks: createApiSessionCallbacks(
            storage: _storageService,
            onTokensRefreshed: onTokensRefreshed,
            onSessionRefreshFailed: onSessionRefreshFailed,
          ),
        );
  }

  late final ApiClient _apiClient;
  final AuthStorageService _storageService;

  Future<String> uploadFile(
    String filePath, {
    required String folder,
    String? sessionToken,
    String? refreshToken,
  }) async {
    var clean = filePath.trim();
    if (clean.startsWith('file://')) {
      clean = clean.replaceFirst('file://', '');
    }

    final file = File(clean);
    if (!await file.exists()) {
      throw Exception('Local file does not exist at $clean');
    }

    final fileSize = await file.length();
    if (fileSize <= 0) {
      throw Exception('File size is 0 bytes');
    }

    final rawName = file.path.split(Platform.pathSeparator).last;
    final ext = rawName.contains('.') ? rawName.split('.').last.toLowerCase() : 'jpg';
    final fileType = ext == 'png' ? 'image/png' : 'image/jpeg';
    final fileName = rawName.isNotEmpty
        ? rawName
        : 'image_${DateTime.now().millisecondsSinceEpoch}.$ext';

    final effectiveToken = (sessionToken != null && sessionToken.trim().isNotEmpty)
        ? sessionToken.trim()
        : await _storageService.getSessionToken();
    final effectiveRefresh = (refreshToken != null && refreshToken.trim().isNotEmpty)
        ? refreshToken.trim()
        : await _storageService.getRefreshToken();

    final headers = ApiAuthHeaders.authenticated(
      sessionToken: effectiveToken,
      refreshToken: effectiveRefresh,
    );

    debugPrint('=== PRESIGNED URL === Requesting presigned URL for $folder: $fileName');

    final presignedRes = await _apiClient.getPresignedUrl(
      fileName: fileName,
      fileType: fileType,
      folder: folder,
      headers: headers.isNotEmpty ? headers : null,
    );

    if (presignedRes['success'] != true || presignedRes['data'] is! Map) {
      final msg = presignedRes['message']?.toString() ??
          'Failed to get presigned upload URL';
      debugPrint('=== PRESIGNED URL ERROR === $msg');
      throw Exception(msg);
    }

    final data = Map<String, dynamic>.from(presignedRes['data'] as Map);
    final uploadUrl = data['uploadUrl']?.toString();
    final fileUrl = data['fileUrl']?.toString();
    final contentType = data['contentType']?.toString() ?? fileType;

    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw Exception('Presigned URL response missing uploadUrl');
    }
    if (fileUrl == null || fileUrl.isEmpty) {
      throw Exception('Presigned URL response missing fileUrl');
    }

    debugPrint('=== STORAGE UPLOAD === Uploading $fileSize bytes to $uploadUrl');
    final bytes = await file.readAsBytes();

    final uploadSuccess = await _apiClient.uploadFileToPresignedUrl(
      uploadUrl: uploadUrl,
      bytes: bytes,
      contentType: contentType,
    );

    if (!uploadSuccess) {
      throw Exception('Storage PUT upload failed for $fileName');
    }

    debugPrint('=== STORAGE UPLOAD SUCCESS === File uploaded successfully: $fileUrl');
    return fileUrl;
  }

  Future<LoginResponse> login(LoginRequest request) async {
    final data = await _apiClient.post('/auth/login', body: request.toJson());
    final response = LoginResponse.fromJson(data);

    if (response.sessionToken.isEmpty ||
        response.refreshToken.isEmpty ||
        response.refreshToken == response.sessionToken) {
      throw ApiException(
        'Login response did not include valid session and refresh tokens.',
      );
    }

    await _storageService.saveSession(
      sessionToken: response.sessionToken,
      refreshToken: response.refreshToken,
      userId: response.userInfo?.id,
      displayName: response.userInfo?.displayName,
      authProvider: 'EMAIL',
    );
    await _persistUserProfile(response.userInfo);

    return response;
  }

  Future<LoginResponse> socialLogin(SocialLoginRequest request) async {
    final data = await _apiClient.post(
      ApiConstants.socialLogin,
      body: request.toJson(),
    );
    final response = LoginResponse.fromJson(data);

    if (response.sessionToken.isEmpty ||
        response.refreshToken.isEmpty ||
        response.refreshToken == response.sessionToken) {
      throw ApiException(
        'Social login response did not include session tokens.',
      );
    }

    await _storageService.saveSession(
      sessionToken: response.sessionToken,
      refreshToken: response.refreshToken,
      userId: response.userInfo?.id,
      displayName: response.userInfo?.displayName,
      authProvider: request.provider.toUpperCase(),
    );
    await _persistUserProfile(response.userInfo);

    return response;
  }

  Future<void> saveSocialSession({
    required String sessionToken,
    required String refreshToken,
    required String userId,
    required String displayName,
  }) async {
    await _storageService.saveSession(
      sessionToken: sessionToken,
      refreshToken: refreshToken,
      userId: userId,
      displayName: displayName,
    );
  }

  Future<UserInfo> getUserDetails({
    required String userId,
    required String sessionToken,
    required String refreshToken,
  }) async {
    String? sToken = sessionToken;
    String? rToken = refreshToken;
    if (sToken.isEmpty || rToken.isEmpty) {
      sToken = await _storageService.getSessionToken();
      rToken = await _storageService.getRefreshToken();
    }

    final headers = (sToken != null && sToken.isNotEmpty && rToken != null && rToken.isNotEmpty)
        ? ApiAuthHeaders.authenticated(
            sessionToken: sToken,
            refreshToken: rToken,
          )
        : null;

    final String path = userId.isNotEmpty ? '/user/$userId' : '/user';
    final data = await _apiClient.get(path, headers: headers);

    if (data['data'] == null && data['user'] == null && data['id'] == null && data['_id'] == null) {
      throw Exception('User details not found for ID: $userId');
    }

    final userInfo = UserInfo.fromApiResponse(data);
    final savedUserId = await _storageService.getUserId();
    if (userId.isEmpty || userId == savedUserId) {
      await _persistUserProfile(userInfo);
    }
    return userInfo;
  }

  Future<UserInfo> updateProfile({
    required UpdateProfileRequest request,
    required String sessionToken,
    required String refreshToken,
  }) async {
    final data = await _apiClient.put(
      '/user',
      body: request.toJson(),
      headers: ApiAuthHeaders.authenticated(
        sessionToken: sessionToken,
        refreshToken: refreshToken,
      ),
    );

    final updatedUser = UserInfo.fromApiResponse(data);
    await _persistUserProfile(updatedUser);
    return updatedUser;
  }

  Future<void> _persistUserProfile(UserInfo? userInfo) async {
    if (userInfo == null) return;

    await _storageService.saveProfileDetails(
      displayName: userInfo.displayName,
      firstName: userInfo.firstName,
      middleName: userInfo.middleName,
      lastName: userInfo.lastName,
      phoneNumber: userInfo.phoneNumber,
      gender: userInfo.gender,
      dob: userInfo.dob,
      username: userInfo.username,
      bio: userInfo.bio,
      category: userInfo.category,
      socialLinks: userInfo.socialLinks,
    );
  }

  Future<void> persistLocalProfileDetails({
    String? displayName,
    String? firstName,
    String? middleName,
    String? lastName,
    String? bio,
    String? username,
    String? category,
    List<Map<String, dynamic>>? socialLinks,
  }) {
    return _storageService.saveProfileDetails(
      displayName: displayName,
      firstName: firstName,
      middleName: middleName,
      lastName: lastName,
      bio: bio,
      username: username,
      category: category,
      socialLinks: socialLinks,
    );
  }

  Future<RegisterResponse> register(RegisterRequest request) async {
    final data = await _apiClient.post('/auth/register', body: request.toJson());
    return RegisterResponse.fromJson(data);
  }

  Future<VerifyOtpResponse> verifyOtp(VerifyOtpRequest request) async {
    final data = await _apiClient.post('/auth/verify-otp', body: request.toJson());
    final response = VerifyOtpResponse.fromJson(data);

    if (response.success && response.hasSession) {
      await _storageService.saveSession(
        sessionToken: response.sessionToken,
        refreshToken: response.refreshToken,
        userId: response.userInfo?.id,
        displayName: response.userInfo?.displayName,
        authProvider: 'EMAIL',
      );
      await _persistUserProfile(response.userInfo);
    }

    return response;
  }

  Future<ResendOtpResponse> resendOtp(ResendOtpRequest request) async {
    final data = await _apiClient.post('/auth/resend-otp', body: request.toJson());
    return ResendOtpResponse.fromJson(data);
  }

  Future<ForgotPasswordResponse> forgotPassword(ForgotPasswordRequest request) async {
    final data = await _apiClient.post('/auth/forgot-password', body: request.toJson());
    return ForgotPasswordResponse.fromJson(data);
  }

  Future<Map<String, dynamic>> verifyForgotPasswordOtp({
    required String email,
    required String otp,
  }) async {
    return _apiClient.post(
      ApiConstants.forgotPasswordVerifyOtp,
      body: {
        'email': email.trim(),
        'otp': otp.trim(),
      },
    );
  }

  Future<TokenVerifyResponse> verifyResetToken(TokenVerifyRequest request) async {
    final data = await _apiClient.post(
      '/auth/reset-password/token-verify',
      body: request.toJson(),
    );
    return TokenVerifyResponse.fromJson(data);
  }

  Future<ResetPasswordResponse> resetPassword(ResetPasswordRequest request) async {
    final data = await _apiClient.post(
      '/auth/reset-password',
      body: request.toJson(),
    );
    return ResetPasswordResponse.fromJson(data);
  }

  Future<ChangePasswordResponse> changePassword({
    required ChangePasswordRequest request,
    required String sessionToken,
    required String refreshToken,
  }) async {
    final data = await _apiClient.post(
      '/user/change-password',
      body: request.toJson(),
      headers: ApiAuthHeaders.authenticated(
        sessionToken: sessionToken,
        refreshToken: refreshToken,
      ),
    );
    return ChangePasswordResponse.fromJson(data);
  }

  Future<LogoutResponse> logout({
    String? sessionToken,
    String? refreshToken,
  }) async {
    final effectiveSessionToken =
        (sessionToken != null && sessionToken.isNotEmpty)
            ? sessionToken
            : await _storageService.getSessionToken();
    final effectiveRefreshToken =
        (refreshToken != null && refreshToken.isNotEmpty)
            ? refreshToken
            : await _storageService.getRefreshToken();

    try {
      if (effectiveSessionToken != null && effectiveSessionToken.isNotEmpty) {
        final data = await _apiClient.post(
          ApiConstants.logout,
          headers: ApiAuthHeaders.authenticated(
            sessionToken: effectiveSessionToken,
            refreshToken: effectiveRefreshToken ?? '',
          ),
        );
        return LogoutResponse.fromJson(data);
      }
      return const LogoutResponse(
        success: true,
        message: 'Logged out successfully',
      );
    } finally {
      await clearStoredSession();
    }
  }

  Future<Map<String, dynamic>> deleteAccount({
    String? password,
    String? reason,
    required String sessionToken,
    required String refreshToken,
  }) async {
    final headers = ApiAuthHeaders.authenticated(
      sessionToken: sessionToken,
      refreshToken: refreshToken,
    );

    final body = <String, dynamic>{
      if (password != null && password.isNotEmpty) 'password': password,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    };

    try {
      final data = await _apiClient.delete(
        '/auth/delete-account',
        body: body,
        headers: headers,
      );
      return data;
    } finally {
      await clearStoredSession();
    }
  }

  Future<void> clearStoredSession() => _storageService.clearSession();

  /// Renews the access JWT when expired so reopen-after-idle stays logged in.
  Future<String?> ensureValidSession() => _apiClient.ensureValidSession();

  Future<StoredAuthSession?> loadStoredSession() async {
    final sessionToken = await _storageService.getSessionToken();
    final refreshToken = await _storageService.getRefreshToken();
    final userId = await _storageService.getUserId();
    final profileDetails = await _storageService.getProfileDetails();
    final authProvider = await _storageService.getAuthProvider();

    if (sessionToken == null ||
        sessionToken.isEmpty ||
        refreshToken == null ||
        refreshToken.isEmpty) {
      return null;
    }

    return StoredAuthSession(
      sessionToken: sessionToken,
      refreshToken: refreshToken,
      userId: userId,
      displayName: profileDetails?.displayName,
      profileDetails: profileDetails,
      authProvider: authProvider,
    );
  }
}

class StoredAuthSession {
  const StoredAuthSession({
    required this.sessionToken,
    required this.refreshToken,
    this.userId,
    this.displayName,
    this.profileDetails,
    this.authProvider,
  });

  final String sessionToken;
  final String refreshToken;
  final String? userId;
  final String? displayName;
  final StoredProfileDetails? profileDetails;
  final String? authProvider;
}
