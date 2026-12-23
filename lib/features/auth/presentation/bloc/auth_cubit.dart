import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:firebase_auth/firebase_auth.dart' hide UserInfo;
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:crypto/crypto.dart';

import 'package:artable_app/core/network/api_exception.dart';
import 'package:artable_app/core/storage/local_storage.dart';
import 'package:artable_app/core/services/notification_service.dart';
import 'package:artable_app/core/utils/social_links_utils.dart';
import 'package:artable_app/features/auth/data/apple_auth_config.dart';
import 'package:artable_app/features/auth/data/models/change_password_request.dart';
import 'package:artable_app/features/auth/data/models/forgot_password_request.dart';
import 'package:artable_app/features/auth/data/models/forgot_password_response.dart';
import 'package:artable_app/features/auth/data/models/login_request.dart';
import 'package:artable_app/features/auth/data/models/logout_response.dart';
import 'package:artable_app/features/auth/data/models/otp_channel.dart';
import 'package:artable_app/features/auth/data/models/register_request.dart';
import 'package:artable_app/features/auth/data/models/register_response.dart';
import 'package:artable_app/features/auth/data/models/resend_otp_request.dart';
import 'package:artable_app/features/auth/data/models/resend_otp_response.dart';
import 'package:artable_app/features/auth/data/models/reset_password_request.dart';
import 'package:artable_app/features/auth/data/models/reset_password_response.dart';
import 'package:artable_app/features/auth/data/models/social_login_request.dart';
import 'package:artable_app/features/auth/data/models/token_verify_request.dart';
import 'package:artable_app/features/auth/data/models/token_verify_response.dart';
import 'package:artable_app/features/auth/data/models/update_profile_request.dart';
import 'package:artable_app/features/auth/data/models/user_info.dart';
import 'package:artable_app/features/membership/data/repositories/membership_repository.dart';
import 'package:artable_app/features/profile/data/models/follow_response.dart';
import 'package:artable_app/features/profile/data/repositories/profile_repository.dart';
import 'package:artable_app/features/auth/data/models/verify_otp_request.dart';
import 'package:artable_app/features/auth/data/models/verify_otp_response.dart';
import 'package:artable_app/features/auth/data/repositories/auth_repository.dart';
import 'package:artable_app/app/routes/app_router.dart';
import 'package:artable_app/app/routes/app_routes.dart';
import 'package:artable_app/core/auth/auth_gate.dart';
import 'package:artable_app/core/storage/auth_storage_service.dart';
import 'auth_state.dart';

class AuthCubit extends Cubit<AuthState> {
  AuthCubit({AuthRepository? authRepository})
      : super(const AuthState()) {
    _authRepository = authRepository ??
        AuthRepository(
          onTokensRefreshed: applyRefreshedTokens,
          onSessionRefreshFailed: handleSessionRefreshFailed,
        );
    stream.listen((s) {
      if (!AuthGate.instance.initialized) return;
      AuthGate.instance.setLoggedIn(s.isLoggedIn);
    });
  }

  late final AuthRepository _authRepository;
  Future<void>? _initializationFuture;

  // Convenient property getters delegating to state
  Map<String, dynamic> get currentUser => state.currentUser;
  bool get isLoggedIn => state.isLoggedIn;
  String get fullName => state.fullName;
  String get username => state.username;
  String get userName => state.userName;
  String get userInitials => state.userInitials;
  String get bio => state.bio;
  String get category => state.category;
  String get coverUrl => state.coverUrl;
  String get avatarUrl => state.avatarUrl;
  dynamic get socialLinks => state.socialLinks;
  bool get isBlueTick => state.isBlueTick;
  bool get isVerified => state.isVerified;
  String? get sessionToken => state.sessionToken;
  String? get refreshToken => state.refreshToken;
  String? get userId => state.userId;
  String? get pendingEmail => state.pendingEmail;
  String? get pendingPassword => state.pendingPassword;
  String? get pendingVerifyId => state.pendingVerifyId;
  String? get pendingUserId => state.pendingUserId;
  String? get lastRegisteredFullName => state.lastRegisteredFullName;
  bool get isLoading => state.isLoading;
  bool get isVerifyingOtp => state.isVerifyingOtp;
  bool get isResendingOtp => state.isResendingOtp;
  bool get isSendingForgotPassword => state.isSendingForgotPassword;
  bool get isVerifyingResetToken => state.isVerifyingResetToken;
  bool get isResettingPassword => state.isResettingPassword;
  bool? get isResetTokenValid => state.isResetTokenValid;
  String? get resetTokenMessage => state.resetTokenMessage;
  String? get activeResetToken => state.activeResetToken;
  bool get isUpdatingProfile => state.isUpdatingProfile;
  bool get isChangingPassword => state.isChangingPassword;
  bool get isSocialLogin {
    final provider = (state.currentUser['authProvider'] ?? '')
        .toString()
        .trim()
        .toUpperCase();
    if (provider == 'GOOGLE' || provider == 'APPLE') return true;
    if (state.currentUser['hasPassword'] == false) return true;
    return false;
  }
  String? get errorMessage => state.errorMessage;
  Map<String, String> get fieldErrors => state.fieldErrors;

  void applyRefreshedTokens({
    required String sessionToken,
    String? refreshToken,
  }) {
    final nextRefresh = (refreshToken != null &&
            refreshToken.isNotEmpty &&
            refreshToken != sessionToken)
        ? refreshToken
        : state.refreshToken;
    emit(state.copyWith(
      sessionToken: sessionToken,
      refreshToken: nextRefresh,
    ));
  }

  bool _isHandlingRefreshFailure = false;

  Future<void> handleSessionRefreshFailed() async {
    if (_isHandlingRefreshFailure) return;
    _isHandlingRefreshFailure = true;
    try {
      debugPrint('[AUTH_CUBIT] Refresh token expired or session invalid (401). Logging out user...');
      await logout();
      try {
        if (appRouter.canPop()) {
          appRouter.pop();
        }
      } catch (_) {}
      appRouter.go(AppRoutes.login);
    } finally {
      _isHandlingRefreshFailure = false;
    }
  }

  Future<void> initialize() {
    return _initializationFuture ??= _restoreSessionFromStorage();
  }

  Future<void> ensureInitialized() => initialize();

  /// Design-only preview session (no API, no validation).
  void signInForDesignPreview() {
    AuthGate.instance.markInitialized(isLoggedIn: true);
    final updatedUser = Map<String, dynamic>.from(state.currentUser);
    updatedUser['name'] = 'Demo User';
    updatedUser['initials'] = 'DU';
    updatedUser['handle'] = '@demo_user';
    updatedUser['isLoggedIn'] = true;

    emit(state.copyWith(
      sessionToken: 'design_preview',
      refreshToken: 'design_preview',
      userId: 'design_user',
      currentUser: updatedUser,
      clearError: true,
    ));
  }

  DateTime? _lastMembershipRefresh;
  bool _isRefreshingMembership = false;

  /// Loads the signed-in user's membership from `GET /app/membership/me` so
  /// Prime / ad-free status survives app restarts. Throttled unless [force].
  Future<void> refreshMembership({bool force = false}) async {
    if (_isRefreshingMembership || isClosed) return;
    final hasSession = (state.sessionToken?.isNotEmpty ?? false) ||
        (state.refreshToken?.isNotEmpty ?? false);
    if (!hasSession || state.sessionToken == 'design_preview') return;
    final last = _lastMembershipRefresh;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 5)) {
      return;
    }

    _isRefreshingMembership = true;
    try {
      final me = await MembershipRepository(
        onTokensRefreshed: applyRefreshedTokens,
        onSessionRefreshFailed: handleSessionRefreshFailed,
      ).getMyMembership(
        sessionToken: state.sessionToken,
        refreshToken: state.refreshToken,
      );
      // Ignore the result if the user logged out while the request ran.
      if (isClosed || !state.isLoggedIn || me['success'] == false) return;
      _lastMembershipRefresh = DateTime.now();
      applyMembershipStatus(me);
    } catch (e) {
      debugPrint('[AUTH_CUBIT] refreshMembership failed: $e');
    } finally {
      _isRefreshingMembership = false;
    }
  }

  void _clearMembershipFlags(Map<String, dynamic> user) {
    for (final key in const [
      'isPrime',
      'adFree',
      'diamondBadge',
      'membership',
      'plan',
      'membershipExpiresAt',
    ]) {
      user.remove(key);
    }
    _lastMembershipRefresh = null;
  }

  /// Stores Prime flags returned by membership payment verification.
  void applyMembershipStatus(Map<String, dynamic> data) {
    final updatedUser = Map<String, dynamic>.from(state.currentUser);
    final plan = data['plan']?.toString();
    if (plan != null && plan.isNotEmpty) {
      updatedUser['membership'] = plan;
      updatedUser['plan'] = plan;
    }
    final isPrime =
        data['isPrime'] == true || plan?.toUpperCase() == 'PRIME';
    if (data.containsKey('isPrime') || (plan != null && plan.isNotEmpty)) {
      updatedUser['isPrime'] = isPrime;
    }
    if (data.containsKey('adFree')) {
      updatedUser['adFree'] = data['adFree'] == true;
    }
    if (data.containsKey('diamondBadge')) {
      updatedUser['diamondBadge'] = data['diamondBadge'] == true;
    }
    final expiresAt = data['expiresAt']?.toString();
    if (expiresAt != null && expiresAt.isNotEmpty) {
      updatedUser['membershipExpiresAt'] = expiresAt;
    }
    emit(state.copyWith(currentUser: updatedUser));
  }

  /// Design-only local profile update (no API, no validation).
  void applyDesignProfilePreview({
    required String fullName,
    required String username,
    required String bio,
    required String category,
    required String socialLinkUrl,
  }) {
    final updatedUser = Map<String, dynamic>.from(state.currentUser);
    updatedUser['name'] = fullName;
    updatedUser['initials'] = _initialsFromName(fullName);
    final handle = username.startsWith('@') ? username : '@$username';
    updatedUser['handle'] = handle;
    updatedUser['bio'] = bio;
    updatedUser['category'] = category;
    if (socialLinkUrl.isNotEmpty && socialLinkUrl != 'https://') {
      updatedUser['socialLinks'] = [
        {'url': socialLinkUrl},
      ];
    }
    emit(state.copyWith(currentUser: updatedUser));
  }

  Future<void> _restoreSessionFromStorage() async {
    try {
      final storedSession = await _authRepository.loadStoredSession();
      if (storedSession == null) {
        AuthGate.instance.markInitialized(isLoggedIn: false);
        return;
      }

      final updatedUser = Map<String, dynamic>.from(state.currentUser);
      if (storedSession.displayName != null &&
          storedSession.displayName!.isNotEmpty) {
        updatedUser['name'] = storedSession.displayName;
        updatedUser['initials'] = _initialsFromName(storedSession.displayName!);
      }
      _applyStoredProfileDetailsToMap(updatedUser, storedSession.profileDetails);
      if (storedSession.authProvider != null &&
          storedSession.authProvider!.isNotEmpty) {
        updatedUser['authProvider'] = storedSession.authProvider;
      }
      updatedUser['isLoggedIn'] = true;

      final storedRefresh = storedSession.refreshToken;
      final hasDurableRefresh = storedRefresh.isNotEmpty &&
          storedRefresh != 'design_preview' &&
          storedRefresh != storedSession.sessionToken;

      // Older builds could overwrite refresh with the short-lived access JWT.
      // That session cannot survive access expiry — clear it so login is honest.
      if (!hasDurableRefresh) {
        debugPrint(
          '[AUTH_CUBIT] Stored refresh token missing/corrupt. Clearing session.',
        );
        await _authRepository.clearStoredSession();
        AuthGate.instance.markInitialized(isLoggedIn: false);
        return;
      }

      emit(state.copyWith(
        sessionToken: storedSession.sessionToken,
        refreshToken: storedRefresh,
        userId: storedSession.userId,
        currentUser: updatedUser,
      ));

      // Access JWT ~2h; refresh ~30d. Renew access before home APIs run.
      final freshAccess = await _authRepository.ensureValidSession();
      if (freshAccess != null &&
          freshAccess.isNotEmpty &&
          freshAccess != storedSession.sessionToken) {
        emit(state.copyWith(sessionToken: freshAccess));
      }

      AuthGate.instance.markInitialized(isLoggedIn: true);

      if (storedSession.userId != null && storedSession.userId!.isNotEmpty) {
        fetchUserDetails();
      }
    } catch (e) {
      debugPrint('[AUTH_CUBIT] Session restore failed: $e');
      AuthGate.instance.markInitialized(isLoggedIn: false);
    }
  }

  /// Set when the last [login] failed because the account is not verified yet.
  LoginVerificationRequired? loginVerificationRequired;

  Future<bool> login(
    String email,
    String password, {
    String? fcmToken,
    String? deviceType,
    String? deviceVersion,
  }) async {
    loginVerificationRequired = null;
    emit(state.copyWith(isLoading: true, clearError: true));

    try {
      String? effectiveFcm = fcmToken;
      try {
        if (effectiveFcm == null || effectiveFcm.trim().isEmpty) {
          effectiveFcm = NotificationService.instance.currentToken;
        }
        if (effectiveFcm == null || effectiveFcm.trim().isEmpty) {
          effectiveFcm = await NotificationService.instance.getFcmToken();
        }
      } catch (e) {
        debugPrint('AuthCubit error retrieving FCM token: $e');
      }
      if (effectiveFcm == null || effectiveFcm.trim().isEmpty) {
        effectiveFcm = 'optional-fcm-token';
      }

      final response = await _authRepository.login(
        LoginRequest(
          email: email.trim(),
          password: password,
          deviceType: deviceType ?? 'mobile-app',
          deviceVersion: deviceVersion ?? '1.0.0',
          fcmToken: effectiveFcm,
        ),
      );

      final updatedUser = Map<String, dynamic>.from(state.currentUser);
      String? newUserId = response.userInfo?.id ?? state.userId;
      String? lastRegisteredName = state.lastRegisteredFullName;

      final (userMap, newRegisteredName, updatedUid) = _applyUserInfoToState(
        updatedUser,
        response.userInfo,
        lastRegisteredName,
        newUserId,
      );

      userMap['authProvider'] = 'EMAIL';
      userMap['isLoggedIn'] = true;

      emit(state.copyWith(
        isLoading: false,
        sessionToken: response.sessionToken,
        refreshToken: response.refreshToken,
        userId: updatedUid,
        currentUser: userMap,
        lastRegisteredFullName: newRegisteredName,
      ));

      if (updatedUid != null && updatedUid.isNotEmpty) {
        fetchUserDetails();
      }

      return true;
    } on ApiException catch (e) {
      debugPrint('=== LOGIN API ERROR === ${e.message}');
      if (_isNotVerifiedError(e)) {
        await _prepareLoginVerification(e, email.trim(), password);
        return false;
      }
      emit(state.copyWith(isLoading: false, errorMessage: e.message));
      return false;
    } catch (e) {
      debugPrint('=== LOGIN UNEXPECTED ERROR === $e');
      emit(state.copyWith(
        isLoading: false,
        errorMessage: 'Unable to log in ($e). Please try again.',
      ));
      return false;
    }
  }

  bool _isNotVerifiedError(ApiException e) {
    final data = e.data;
    final nested = data?['data'] is Map ? data!['data'] as Map : null;
    final code = (data?['code'] ?? data?['errorCode'] ?? nested?['code'] ?? '')
        .toString()
        .toUpperCase();
    if (code.contains('VERIF')) return true;
    if (data?['isVerified'] == false || nested?['isVerified'] == false) {
      return true;
    }
    final msg = e.message.toLowerCase();
    return msg.contains('verif') || msg.contains('unverified');
  }

  Future<void> _prepareLoginVerification(
    ApiException e,
    String email,
    String password,
  ) async {
    final data = e.data ?? const <String, dynamic>{};
    final nested = data['data'] is Map
        ? Map<String, dynamic>.from(data['data'] as Map)
        : const <String, dynamic>{};
    final user = (nested['user'] ?? data['user']) is Map
        ? Map<String, dynamic>.from((nested['user'] ?? data['user']) as Map)
        : const <String, dynamic>{};

    String pick(List<String> keys) {
      for (final source in [nested, data, user]) {
        for (final key in keys) {
          final v = source[key]?.toString().trim();
          if (v != null && v.isNotEmpty && v != 'null') return v;
        }
      }
      return '';
    }

    final userId = pick(['userId', 'user_id', '_id', 'id']);
    var verifyId = pick(['verifyId', 'verify_id']);
    // Backend returns 'PHONE' | 'EMAIL'; app uses 'SMS' | 'EMAIL' internally.
    final channel = pick(['channel']).isNotEmpty
        ? OtpChannel.fromApi(pick(['channel']))
        : 'SMS';
    final phone = pick(['phoneNumber', 'phone', 'mobile']);

    emit(state.copyWith(
      isLoading: false,
      pendingEmail: email,
      pendingPassword: password,
      pendingPhoneNumber: phone.isNotEmpty ? phone : null,
      pendingUserId: userId.isNotEmpty ? userId : null,
      pendingVerifyId: verifyId.isNotEmpty ? verifyId : null,
    ));

    // Backend may not send a fresh OTP on blocked login — request one.
    if (verifyId.isEmpty) {
      final resend = await resendOtp(
        userId: userId,
        email: email,
        phoneNumber: phone.isNotEmpty ? phone : null,
        channel: channel,
      );
      if (resend != null && resend.verifyId.isNotEmpty) {
        verifyId = resend.verifyId;
      }
    }

    loginVerificationRequired = LoginVerificationRequired(
      userId: userId,
      verifyId: verifyId,
      channel: channel,
      destination: channel == 'SMS' && phone.isNotEmpty ? phone : email,
      email: email,
      password: password,
      message: e.message,
    );
    emit(state.copyWith(isLoading: false, clearError: true));
  }

  Future<bool> loginWithGoogle() async {
    emit(state.copyWith(isLoading: true, clearError: true));

    try {
      // Web client ID from google-services.json (client_type: 3). Required so
      // Google returns a valid ID token for Firebase Auth on Android.
      const webClientId =
          '530452506731-fq3tvuovlncpflndaru85p4d31fb3ucr.apps.googleusercontent.com';
      final GoogleSignIn googleSignIn = GoogleSignIn(
        scopes: const ['email', 'profile'],
        serverClientId: webClientId,
      );
      // Clear cached Google account so the picker is shown after logout.
      await googleSignIn.signOut();
      final GoogleSignInAccount? googleUser = await googleSignIn.signIn();

      if (googleUser == null) {
        emit(state.copyWith(isLoading: false));
        return false;
      }

      final GoogleSignInAuthentication googleAuth =
          await googleUser.authentication;
      final AuthCredential credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );

      final UserCredential userCredential =
          await FirebaseAuth.instance.signInWithCredential(credential);
      final User? firebaseUser = userCredential.user;

      final name =
          firebaseUser?.displayName ?? googleUser.displayName ?? 'Google User';
      final email = firebaseUser?.email ?? googleUser.email;
      final photoUrl = firebaseUser?.photoURL ?? googleUser.photoUrl;
      final providerId = googleUser.id.isNotEmpty
          ? googleUser.id
          : (firebaseUser?.uid ?? '');

      if (email.isEmpty || providerId.isEmpty) {
        emit(state.copyWith(
          isLoading: false,
          errorMessage: 'Google Sign-In did not return required account info.',
        ));
        return false;
      }

      final (firstName, middleName, lastName) = _splitFullNameParts(name);

      String? googleFcm;
      try {
        googleFcm = NotificationService.instance.currentToken;
        if (googleFcm == null || googleFcm.trim().isEmpty) {
          googleFcm = await NotificationService.instance.getFcmToken();
        }
      } catch (_) {}
      if (googleFcm == null || googleFcm.trim().isEmpty) {
        googleFcm = 'optional-fcm-token';
      }

      final response = await _authRepository.socialLogin(
        SocialLoginRequest(
          provider: 'GOOGLE',
          providerId: providerId,
          email: email,
          idToken: googleAuth.idToken,
          fullName: name,
          firstName: firstName,
          middleName: middleName,
          lastName: lastName,
          profilePhotoUrl: photoUrl,
          fcmToken: googleFcm,
          deviceType: Platform.isIOS ? 'ios' : 'android',
          deviceVersion: Platform.operatingSystemVersion,
        ),
      );

      final updatedUser = Map<String, dynamic>.from(state.currentUser);
      String? newUserId = response.userInfo?.id ?? state.userId;
      String? lastRegisteredName = state.lastRegisteredFullName;

      final (userMap, newRegisteredName, updatedUid) = _applyUserInfoToState(
        updatedUser,
        response.userInfo,
        lastRegisteredName,
        newUserId,
      );

      if (response.userInfo == null) {
        userMap['name'] = name;
        userMap['initials'] = _initialsFromName(name);
        final emailPrefix = email.contains('@') ? email.split('@').first : email;
        userMap['handle'] = '@$emailPrefix';
        if (photoUrl != null && photoUrl.isNotEmpty) {
          userMap['avatarUrl'] = photoUrl;
        }
      }
      userMap['authProvider'] = 'GOOGLE';
      userMap['isLoggedIn'] = true;

      emit(state.copyWith(
        isLoading: false,
        sessionToken: response.sessionToken,
        refreshToken: response.refreshToken,
        userId: updatedUid,
        currentUser: userMap,
        lastRegisteredFullName: newRegisteredName,
      ));

      if (updatedUid != null && updatedUid.isNotEmpty) {
        fetchUserDetails();
      }

      return true;
    } on ApiException catch (e) {
      emit(state.copyWith(isLoading: false, errorMessage: e.message));
      return false;
    } catch (e) {
      emit(state.copyWith(
        isLoading: false,
        errorMessage: 'Google Sign-In failed: ${e.toString()}',
      ));
      return false;
    }
  }

  Future<bool> loginWithApple() async {
    emit(state.copyWith(isLoading: true, clearError: true));

    try {
      if (Platform.isAndroid && !AppleAuthConfig.isAndroidConfigured) {
        emit(state.copyWith(
          isLoading: false,
          errorMessage:
              'Apple Sign-In is not configured yet. Add Services ID and redirect URI when the client provides them.',
        ));
        return false;
      }

      final isAvailable = await SignInWithApple.isAvailable();
      if (!isAvailable) {
        emit(state.copyWith(
          isLoading: false,
          errorMessage: 'Apple Sign-In is not available on this device.',
        ));
        return false;
      }

      final rawNonce = _generateNonce();
      final nonce = sha256.convert(utf8.encode(rawNonce)).toString();

      final appleCredential = await SignInWithApple.getAppleIDCredential(
        scopes: [
          AppleIDAuthorizationScopes.email,
          AppleIDAuthorizationScopes.fullName,
        ],
        nonce: nonce,
        webAuthenticationOptions: Platform.isAndroid
            ? WebAuthenticationOptions(
                clientId: AppleAuthConfig.clientId,
                redirectUri: Uri.parse(AppleAuthConfig.redirectUri),
              )
            : null,
      );

      final identityToken = appleCredential.identityToken?.trim() ?? '';
      if (identityToken.isEmpty) {
        emit(state.copyWith(
          isLoading: false,
          errorMessage:
              'Apple Sign-In did not return an identity token. Please try again.',
        ));
        return false;
      }

      User? firebaseUser;
      try {
        final OAuthCredential credential = OAuthProvider('apple.com').credential(
          idToken: identityToken,
          rawNonce: rawNonce,
          accessToken: appleCredential.authorizationCode,
        );
        final UserCredential userCredential =
            await FirebaseAuth.instance.signInWithCredential(credential);
        firebaseUser = userCredential.user;
      } catch (e) {
        debugPrint('FirebaseAuth Apple signInWithCredential note: $e');
      }

      final firstName = appleCredential.givenName?.trim() ?? '';
      final lastName = appleCredential.familyName?.trim() ?? '';
      final appleName = [firstName, lastName]
          .where((e) => e.isNotEmpty)
          .join(' ');

      final name = firebaseUser?.displayName ??
          (appleName.isNotEmpty ? appleName : 'Apple User');

      var email = (firebaseUser?.email ?? appleCredential.email ?? '').trim();
      if (email.isEmpty) {
        email = _extractEmailFromJwt(identityToken) ?? '';
      }
      final photoUrl = firebaseUser?.photoURL;

      final providerId = (appleCredential.userIdentifier?.isNotEmpty == true)
          ? appleCredential.userIdentifier!
          : (firebaseUser?.uid ?? '');

      if (email.isEmpty && providerId.isNotEmpty) {
        email = '$providerId@appleid.artable.app';
      }

      if (email.isEmpty || providerId.isEmpty) {
        emit(state.copyWith(
          isLoading: false,
          errorMessage: 'Apple Sign-In did not return required account info.',
        ));
        return false;
      }

      final splitParts = appleName.isNotEmpty
          ? (firstName, '', lastName)
          : _splitFullNameParts(name);
      final resolvedFirst = splitParts.$1;
      final resolvedMiddle = splitParts.$2;
      final resolvedLast = splitParts.$3;

      String? appleFcm;
      try {
        appleFcm = NotificationService.instance.currentToken;
        if (appleFcm == null || appleFcm.trim().isEmpty) {
          appleFcm = await NotificationService.instance.getFcmToken();
        }
      } catch (_) {}
      if (appleFcm == null || appleFcm.trim().isEmpty) {
        appleFcm = 'optional-fcm-token';
      }

      final response = await _authRepository.socialLogin(
        SocialLoginRequest(
          provider: 'APPLE',
          providerId: providerId,
          email: email,
          idToken: identityToken,
          fullName: name,
          firstName: resolvedFirst,
          middleName: resolvedMiddle,
          lastName: resolvedLast,
          profilePhotoUrl: photoUrl,
          fcmToken: appleFcm,
          deviceType: Platform.isIOS ? 'ios' : 'android',
          deviceVersion: Platform.operatingSystemVersion,
        ),
      );

      final updatedUser = Map<String, dynamic>.from(state.currentUser);
      String? newUserId = response.userInfo?.id ?? state.userId;
      String? lastRegisteredName = state.lastRegisteredFullName;

      final (userMap, newRegisteredName, updatedUid) = _applyUserInfoToState(
        updatedUser,
        response.userInfo,
        lastRegisteredName,
        newUserId,
      );

      if (response.userInfo == null) {
        userMap['name'] = name;
        userMap['initials'] = _initialsFromName(name);
        final emailPrefix =
            email.contains('@') ? email.split('@').first : 'apple_user';
        userMap['handle'] = '@$emailPrefix';
        if (photoUrl != null && photoUrl.isNotEmpty) {
          userMap['avatarUrl'] = photoUrl;
        }
      }
      userMap['authProvider'] = 'APPLE';
      userMap['isLoggedIn'] = true;

      emit(state.copyWith(
        isLoading: false,
        sessionToken: response.sessionToken,
        refreshToken: response.refreshToken,
        userId: updatedUid,
        currentUser: userMap,
        lastRegisteredFullName: newRegisteredName,
      ));

      if (updatedUid != null && updatedUid.isNotEmpty) {
        fetchUserDetails();
      }

      return true;
    } on SignInWithAppleAuthorizationException catch (e) {
      if (e.code == AuthorizationErrorCode.canceled) {
        emit(state.copyWith(isLoading: false));
        return false;
      }
      emit(state.copyWith(
        isLoading: false,
        errorMessage: 'Apple Sign-In failed: ${e.message}',
      ));
      return false;
    } on ApiException catch (e) {
      emit(state.copyWith(isLoading: false, errorMessage: e.message));
      return false;
    } catch (e) {
      emit(state.copyWith(
        isLoading: false,
        errorMessage: 'Apple Sign-In failed: ${e.toString()}',
      ));
      return false;
    }
  }

  String _generateNonce([int length = 32]) {
    const charset =
        '0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._';
    final random = Random.secure();
    return List.generate(
      length,
      (_) => charset[random.nextInt(charset.length)],
    ).join();
  }

  String? _extractEmailFromJwt(String? token) {
    if (token == null || token.isEmpty) return null;
    try {
      final parts = token.split('.');
      if (parts.length < 2) return null;
      final normalized = base64Url.normalize(parts[1]);
      final payloadString = utf8.decode(base64Url.decode(normalized));
      final payloadMap = jsonDecode(payloadString);
      if (payloadMap is Map) {
        return payloadMap['email']?.toString();
      }
    } catch (_) {}
    return null;
  }

  Future<RegisterResponse?> register({
    required String fullName,
    required String email,
    required String password,
    required String confirmPassword,
    String? phoneNumber,
  }) async {
    emit(state.copyWith(isLoading: true, clearError: true));

    try {
      final request = RegisterRequest(
        fullName: fullName.trim(),
        email: email.trim(),
        password: password,
        confirmPassword: confirmPassword,
        phoneNumber: phoneNumber?.trim(),
      );

      final response = await _authRepository.register(request);

      debugPrint('=== REGISTER API SUCCESS ===');
      debugPrint('Success: ${response.success}');
      debugPrint('Message: ${response.message}');
      debugPrint('User ID: ${response.userId}');
      debugPrint('Verify ID: ${response.verifyId}');
      debugPrint('Phone Verify ID: ${response.phoneVerifyId}');
      if (response.otp != null) {
        debugPrint('OTP: ${response.otp}');
      }
      if (response.phoneOtp != null) {
        debugPrint('Phone OTP: ${response.phoneOtp}');
      }

      emit(state.copyWith(
        isLoading: false,
        pendingEmail: email.trim(),
        pendingPassword: password,
        pendingPhoneNumber: phoneNumber?.trim().isNotEmpty == true
            ? phoneNumber!.trim()
            : null,
        // OTP screen verifies via PHONE channel, so hold the phone verify id.
        pendingVerifyId: response.phoneOrDefaultVerifyId,
        pendingUserId: response.userId,
        lastRegisteredFullName: fullName.trim(),
      ));

      return response;
    } on ApiException catch (e) {
      debugPrint('=== REGISTER API EXCEPTION ===');
      debugPrint('Status Code: ${e.statusCode}');
      debugPrint('Message: ${e.message}');
      debugPrint('Field errors: ${e.fieldErrors}');
      emit(state.copyWith(
        isLoading: false,
        errorMessage: e.message,
        fieldErrors: e.fieldErrors,
      ));
      return null;
    } catch (e) {
      debugPrint('=== REGISTER API ERROR ===: $e');
      emit(state.copyWith(
        isLoading: false,
        errorMessage: 'Unable to create account. Please try again.',
      ));
      return null;
    }
  }

  Future<VerifyOtpResponse?> verifyOtp({
    required String verifyId,
    required String otp,
    String channel = 'SMS',
    String? email,
    String? password,
  }) async {
    emit(state.copyWith(isVerifyingOtp: true, clearError: true));

    try {
      final effectiveVerifyId = verifyId.isNotEmpty
          ? verifyId
          : (state.pendingVerifyId ?? '');

      final request = VerifyOtpRequest(
        verifyId: effectiveVerifyId,
        otp: otp,
        channel: channel,
      );

      final response = await _authRepository.verifyOtp(request);
      debugPrint('=== VERIFY OTP RESPONSE SUCCESS ===');
      debugPrint('Success: ${response.success}');
      debugPrint('Message: ${response.message}');
      if (response.data != null) {
        debugPrint('Data: ${response.data}');
      }

      if (response.success) {
        if (response.hasSession) {
          final updatedUser = Map<String, dynamic>.from(state.currentUser);
          String? updatedUid = response.userInfo?.id ?? state.userId;
          String? registeredName = state.lastRegisteredFullName;

          if (response.userInfo != null) {
            final res = _applyUserInfoToState(
              updatedUser,
              response.userInfo,
              registeredName,
              updatedUid,
            );
            updatedUid = res.$3;
            registeredName = res.$2;
          } else if (registeredName != null && registeredName.isNotEmpty) {
            updatedUser['name'] = registeredName;
            updatedUser['initials'] = _initialsFromName(registeredName);
          }
          updatedUser['authProvider'] = 'EMAIL';
          updatedUser['isLoggedIn'] = true;

          emit(state.copyWith(
            isVerifyingOtp: false,
            sessionToken: response.sessionToken,
            refreshToken: response.refreshToken,
            userId: updatedUid,
            currentUser: updatedUser,
            lastRegisteredFullName: registeredName,
          ));

          if (updatedUid != null && updatedUid.isNotEmpty) {
            await fetchUserDetails();
          }
        } else {
          emit(state.copyWith(isVerifyingOtp: false));
          final loginEmail = (email != null && email.isNotEmpty)
              ? email
              : state.pendingEmail;
          final loginPass = (password != null && password.isNotEmpty)
              ? password
              : state.pendingPassword;

          if (loginEmail != null &&
              loginEmail.isNotEmpty &&
              loginPass != null &&
              loginPass.isNotEmpty) {
            debugPrint('=== AUTO LOGGING IN POST-VERIFY OTP ===');
            await login(loginEmail, loginPass);
          }
        }
      } else {
        emit(state.copyWith(isVerifyingOtp: false));
      }

      return response;
    } on ApiException catch (e) {
      debugPrint('=== VERIFY OTP API EXCEPTION ===');
      debugPrint('Status Code: ${e.statusCode}');
      debugPrint('Message: ${e.message}');
      emit(state.copyWith(isVerifyingOtp: false, errorMessage: e.message));
      return null;
    } catch (e) {
      debugPrint('=== VERIFY OTP ERROR ===: $e');
      emit(state.copyWith(
        isVerifyingOtp: false,
        errorMessage: 'Unable to verify OTP. Please try again.',
      ));
      return null;
    }
  }

  Future<ResendOtpResponse?> resendOtp({
    String? userId,
    String? email,
    String? phoneNumber,
    String channel = 'SMS',
  }) async {
    emit(state.copyWith(isResendingOtp: true, clearError: true));

    try {
      final effectiveUserId = (userId != null && userId.isNotEmpty)
          ? userId
          : (state.pendingUserId ?? state.userId ?? '');
      final effectiveEmail = (email != null && email.isNotEmpty)
          ? email
          : (state.pendingEmail ?? '');
      final effectivePhone =
          (phoneNumber != null && phoneNumber.trim().isNotEmpty)
              ? phoneNumber.trim()
              : (state.pendingPhoneNumber ?? '');

      if (effectiveUserId.isEmpty) {
        emit(state.copyWith(
          isResendingOtp: false,
          errorMessage: 'Missing user. Please go back and try again.',
        ));
        return null;
      }

      final apiChannel = OtpChannel.toApi(channel);
      // Backend PHONE resend requires phoneNumber — email alone is rejected.
      if (apiChannel == OtpChannel.apiPhone) {
        if (effectivePhone.isEmpty) {
          emit(state.copyWith(
            isResendingOtp: false,
            errorMessage:
                'Missing phone number for OTP resend. Please go back and try again.',
          ));
          return null;
        }
      } else if (effectiveEmail.isEmpty) {
        emit(state.copyWith(
          isResendingOtp: false,
          errorMessage:
              'Missing email for OTP resend. Please go back and try again.',
        ));
        return null;
      }

      final request = ResendOtpRequest(
        userId: effectiveUserId,
        // For PHONE, omit email so backend validates phoneNumber cleanly.
        email: apiChannel == OtpChannel.apiPhone ? '' : effectiveEmail,
        phoneNumber:
            apiChannel == OtpChannel.apiPhone ? effectivePhone : null,
        channel: channel,
      );

      final response = await _authRepository.resendOtp(request);

      debugPrint('=== RESEND OTP RESPONSE SUCCESS ===');
      debugPrint('Success: ${response.success}');
      debugPrint('Message: ${response.message}');
      debugPrint('New Verify ID: ${response.verifyId}');
      if (response.otp != null) {
        debugPrint('New OTP: ${response.otp}');
      }

      emit(state.copyWith(
        isResendingOtp: false,
        pendingVerifyId: response.verifyId.isNotEmpty
            ? response.verifyId
            : state.pendingVerifyId,
      ));

      return response;
    } on ApiException catch (e) {
      debugPrint('=== RESEND OTP API EXCEPTION ===');
      debugPrint('Status Code: ${e.statusCode}');
      debugPrint('Message: ${e.message}');
      emit(state.copyWith(isResendingOtp: false, errorMessage: e.message));
      return null;
    } catch (e) {
      debugPrint('=== RESEND OTP ERROR ===: $e');
      emit(state.copyWith(
        isResendingOtp: false,
        errorMessage: 'Unable to resend OTP. Please try again.',
      ));
      return null;
    }
  }

  Future<ForgotPasswordResponse?> forgotPassword({
    required String email,
  }) async {
    emit(state.copyWith(isSendingForgotPassword: true, clearError: true));

    try {
      final request = ForgotPasswordRequest(email: email.trim());
      final response = await _authRepository.forgotPassword(request);

      debugPrint('=== FORGOT PASSWORD RESPONSE SUCCESS ===');
      debugPrint('Success: ${response.success}');
      debugPrint('Message: ${response.message}');

      emit(state.copyWith(isSendingForgotPassword: false));
      return response;
    } on ApiException catch (e) {
      debugPrint('=== FORGOT PASSWORD API EXCEPTION ===');
      debugPrint('Status Code: ${e.statusCode}');
      debugPrint('Message: ${e.message}');
      emit(state.copyWith(
        isSendingForgotPassword: false,
        errorMessage: e.message,
      ));
      return null;
    } catch (e) {
      debugPrint('=== FORGOT PASSWORD ERROR ===: $e');
      emit(state.copyWith(
        isSendingForgotPassword: false,
        errorMessage: 'Unable to send reset instructions. Please try again.',
      ));
      return null;
    }
  }

  Future<String?> verifyForgotPasswordOtp({
    required String email,
    required String otp,
  }) async {
    emit(state.copyWith(isVerifyingOtp: true, clearError: true));

    try {
      final res = await _authRepository.verifyForgotPasswordOtp(
        email: email,
        otp: otp,
      );
      final ok = res['success'] != false;
      final token = res['token']?.toString().trim() ?? '';
      if (!ok || token.isEmpty) {
        final msg = res['message']?.toString() ??
            'Invalid or expired code. Please try again.';
        emit(state.copyWith(isVerifyingOtp: false, errorMessage: msg));
        return null;
      }

      emit(state.copyWith(
        isVerifyingOtp: false,
        activeResetToken: token,
        clearError: true,
      ));
      return token;
    } on ApiException catch (e) {
      emit(state.copyWith(
        isVerifyingOtp: false,
        errorMessage: e.message,
      ));
      return null;
    } catch (e) {
      emit(state.copyWith(
        isVerifyingOtp: false,
        errorMessage: 'Invalid or expired code. Please try again.',
      ));
      return null;
    }
  }

  Future<TokenVerifyResponse?> verifyResetToken({
    required String token,
  }) async {
    final activeToken = token.trim();
    emit(state.copyWith(
      isVerifyingResetToken: true,
      activeResetToken: activeToken,
      isResetTokenValid: null,
      resetTokenMessage: null,
    ));

    try {
      debugPrint('=== RESET TOKEN: $activeToken ===');

      final request = TokenVerifyRequest(token: activeToken);
      final response = await _authRepository.verifyResetToken(request);

      debugPrint('=== TOKEN VERIFY RESPONSE SUCCESS ===');
      debugPrint('Success: ${response.success}');
      debugPrint('Message: ${response.message}');
      debugPrint('Reset Token: $activeToken');

      emit(state.copyWith(
        isVerifyingResetToken: false,
        isResetTokenValid: response.success,
        resetTokenMessage: response.message,
      ));

      return response;
    } on ApiException catch (e) {
      debugPrint('=== TOKEN VERIFY API EXCEPTION ===');
      debugPrint('Status Code: ${e.statusCode}');
      debugPrint('Message: ${e.message}');
      debugPrint('Reset Token: $activeToken');

      emit(state.copyWith(
        isVerifyingResetToken: false,
        isResetTokenValid: false,
        resetTokenMessage: e.message,
      ));
      return null;
    } catch (e) {
      debugPrint('=== TOKEN VERIFY ERROR ===: $e');
      debugPrint('Reset Token: $activeToken');

      emit(state.copyWith(
        isVerifyingResetToken: false,
        isResetTokenValid: false,
        resetTokenMessage: 'Unable to verify reset token.',
      ));
      return null;
    }
  }

  Future<ResetPasswordResponse?> resetPassword({
    required String token,
    required String password,
  }) async {
    emit(state.copyWith(isResettingPassword: true, clearError: true));

    try {
      final effectiveToken = token.trim().isNotEmpty
          ? token.trim()
          : (state.activeResetToken ?? '');

      debugPrint('=== RESET PASSWORD API REQUEST ===');
      debugPrint('Reset Token: $effectiveToken');

      final request = ResetPasswordRequest(
        token: effectiveToken,
        password: password,
      );

      final response = await _authRepository.resetPassword(request);

      debugPrint('=== RESET PASSWORD API SUCCESS ===');
      debugPrint('Success: ${response.success}');
      debugPrint('Message: ${response.message}');
      debugPrint('Reset Token: $effectiveToken');

      emit(state.copyWith(isResettingPassword: false));
      return response;
    } on ApiException catch (e) {
      debugPrint('=== RESET PASSWORD API EXCEPTION ===');
      debugPrint('Status Code: ${e.statusCode}');
      debugPrint('Message: ${e.message}');
      emit(state.copyWith(isResettingPassword: false, errorMessage: e.message));
      return null;
    } catch (e) {
      debugPrint('=== RESET PASSWORD ERROR ===: $e');
      emit(state.copyWith(
        isResettingPassword: false,
        errorMessage: 'Unable to reset password. Please try again.',
      ));
      return null;
    }
  }

  Future<LogoutResponse?> logout() async {
    emit(state.copyWith(isLoading: true, clearError: true));

    try {
      final response = await _authRepository.logout(
        sessionToken: state.sessionToken,
        refreshToken: state.refreshToken,
      );

      await _signOutSocialProviders();
      try {
        await LocalStorage.remove('cached_wallet_info');
        await LocalStorage.remove('cached_rewards_dashboard');
      } catch (_) {}

      final clearedUser = Map<String, dynamic>.from(state.currentUser);
      clearedUser['isLoggedIn'] = false;
      clearedUser['name'] = '';
      clearedUser['fullName'] = '';
      clearedUser['handle'] = '';
      clearedUser['username'] = '';
      clearedUser['avatarUrl'] = '';
      clearedUser['coverUrl'] = '';
      clearedUser['bio'] = '';
      _clearMembershipFlags(clearedUser);

      emit(state.copyWith(
        isLoading: false,
        clearSession: true,
        currentUser: clearedUser,
        clearError: true,
      ));

      return response;
    } on ApiException catch (e) {
      debugPrint('=== LOGOUT API EXCEPTION ===: ${e.message}');
      await _signOutSocialProviders();
      try {
        await LocalStorage.remove('cached_wallet_info');
        await LocalStorage.remove('cached_rewards_dashboard');
      } catch (_) {}
      final clearedUser = Map<String, dynamic>.from(state.currentUser);
      clearedUser['isLoggedIn'] = false;
      clearedUser['name'] = '';
      clearedUser['fullName'] = '';
      clearedUser['handle'] = '';
      clearedUser['username'] = '';
      clearedUser['avatarUrl'] = '';
      clearedUser['coverUrl'] = '';
      clearedUser['bio'] = '';
      _clearMembershipFlags(clearedUser);

      emit(state.copyWith(
        isLoading: false,
        clearSession: true,
        currentUser: clearedUser,
        errorMessage: e.message,
      ));
      return null;
    } catch (e) {
      debugPrint('=== LOGOUT ERROR ===: $e');
      await _signOutSocialProviders();
      try {
        await LocalStorage.remove('cached_wallet_info');
        await LocalStorage.remove('cached_rewards_dashboard');
      } catch (_) {}
      final clearedUser = Map<String, dynamic>.from(state.currentUser);
      clearedUser['isLoggedIn'] = false;
      clearedUser['name'] = '';
      clearedUser['fullName'] = '';
      clearedUser['handle'] = '';
      clearedUser['username'] = '';
      clearedUser['avatarUrl'] = '';
      clearedUser['coverUrl'] = '';
      clearedUser['bio'] = '';
      _clearMembershipFlags(clearedUser);

      emit(state.copyWith(
        isLoading: false,
        clearSession: true,
        currentUser: clearedUser,
        clearError: true,
      ));
      return null;
    }
  }

  Future<bool> deleteAccount({
    required String password,
    String? reason,
  }) async {
    if (state.isLoading) return false;

    emit(state.copyWith(isLoading: true, clearError: true));

    try {
      await _authRepository.deleteAccount(
        password: password,
        reason: reason,
        sessionToken: state.sessionToken ?? '',
        refreshToken: state.refreshToken ?? '',
      );

      await _signOutSocialProviders();
      try {
        await LocalStorage.remove('cached_wallet_info');
        await LocalStorage.remove('cached_rewards_dashboard');
      } catch (_) {}

      final clearedUser = Map<String, dynamic>.from(state.currentUser);
      clearedUser['isLoggedIn'] = false;
      clearedUser['name'] = '';
      clearedUser['fullName'] = '';
      clearedUser['handle'] = '';
      clearedUser['username'] = '';
      clearedUser['avatarUrl'] = '';
      clearedUser['coverUrl'] = '';
      clearedUser['bio'] = '';
      _clearMembershipFlags(clearedUser);

      emit(state.copyWith(
        isLoading: false,
        clearSession: true,
        currentUser: clearedUser,
        clearError: true,
      ));

      return true;
    } on ApiException catch (e) {
      debugPrint('=== DELETE ACCOUNT API EXCEPTION ===: ${e.message}');
      emit(state.copyWith(
        isLoading: false,
        errorMessage: e.message,
      ));
      return false;
    } catch (e) {
      debugPrint('=== DELETE ACCOUNT ERROR ===: $e');
      emit(state.copyWith(
        isLoading: false,
        errorMessage: 'Unable to delete account. Please try again.',
      ));
      return false;
    }
  }

  Future<void> _signOutSocialProviders() async {
    try {
      await GoogleSignIn(
        serverClientId:
            '530452506731-fq3tvuovlncpflndaru85p4d31fb3ucr.apps.googleusercontent.com',
      ).signOut();
    } catch (e) {
      debugPrint('Google signOut failed: $e');
    }
    try {
      await FirebaseAuth.instance.signOut();
    } catch (e) {
      debugPrint('Firebase signOut failed: $e');
    }
  }

  Future<bool> saveProfile({
    required String fullName,
    required String username,
    required String bio,
    required String category,
    required String socialLinkUrl,
    String? profileImagePath,
    String? coverImagePath,
  }) async {
    if (state.isUpdatingProfile) return false;

    emit(state.copyWith(isUpdatingProfile: true, clearError: true));

    try {
      final trimmedFullName = fullName.trim();
      final nameParts = _splitFullNameParts(trimmedFullName);
      final socialLinks = _buildSocialLinks(socialLinkUrl);
      final trimmedBio = bio.trim();
      final trimmedCategory = category.trim();

      String uploadedProfileUrl = '';
      if (profileImagePath != null && profileImagePath.trim().isNotEmpty) {
        final path = profileImagePath.trim();
        if (path.startsWith('http://') || path.startsWith('https://')) {
          uploadedProfileUrl = path;
        } else {
          try {
            debugPrint(
              '=== UPLOADING PROFILE PIC === Path: $path, Folder: profile_pic',
            );
            uploadedProfileUrl = await _authRepository.uploadFile(
              path,
              folder: 'profile_pic',
              sessionToken: state.sessionToken,
              refreshToken: state.refreshToken,
            );
            if (uploadedProfileUrl.trim().isEmpty) {
              throw Exception('Profile photo upload returned empty URL');
            }
          } catch (e) {
            debugPrint('Profile pic upload error: $e');
            emit(state.copyWith(
              isUpdatingProfile: false,
              errorMessage:
                  'Could not upload profile photo. Please try again.',
            ));
            return false;
          }
        }
      }

      String uploadedCoverUrl = '';
      if (coverImagePath != null && coverImagePath.trim().isNotEmpty) {
        final path = coverImagePath.trim();
        if (path.startsWith('http://') || path.startsWith('https://')) {
          uploadedCoverUrl = path;
        } else {
          try {
            debugPrint(
              '=== UPLOADING COVER PIC === Path: $path, Folder: cover_pic',
            );
            uploadedCoverUrl = await _authRepository.uploadFile(
              path,
              folder: 'cover_pic',
              sessionToken: state.sessionToken,
              refreshToken: state.refreshToken,
            );
            if (uploadedCoverUrl.trim().isEmpty) {
              throw Exception('Cover photo upload returned empty URL');
            }
          } catch (e) {
            debugPrint('Cover pic upload error: $e');
            emit(state.copyWith(
              isUpdatingProfile: false,
              errorMessage:
                  'Could not upload cover photo. Please try again.',
            ));
            return false;
          }
        }
      }

      final updatedUser = Map<String, dynamic>.from(state.currentUser);
      updatedUser['bio'] = trimmedBio;
      updatedUser['category'] = trimmedCategory;
      if (socialLinks.isNotEmpty) {
        updatedUser['socialLinks'] = socialLinks;
      }
      updatedUser['fullName'] = trimmedFullName;
      updatedUser['name'] = trimmedFullName;
      updatedUser['initials'] = _initialsFromName(trimmedFullName);
      updatedUser['username'] = username.trim();
      updatedUser['handle'] = '@${username.trim()}';
      if (uploadedProfileUrl.isNotEmpty) {
        updatedUser['avatarUrl'] = uploadedProfileUrl;
      }
      if (uploadedCoverUrl.isNotEmpty) {
        updatedUser['coverUrl'] = uploadedCoverUrl;
      }

      final request = UpdateProfileRequest(
        fullName: trimmedFullName,
        firstName: nameParts.$1.isNotEmpty ? nameParts.$1 : trimmedFullName,
        middleName: nameParts.$2,
        lastName: _resolveLastNameForApi(
          splitLast: nameParts.$3,
          storedLast: updatedUser['lastName'] as String?,
        ),
        username: username.trim(),
        bio: trimmedBio,
        category: trimmedCategory,
        socialLinks: socialLinks,
        profileImage: uploadedProfileUrl,
        coverImage: uploadedCoverUrl,
      );

      final updatedUserFromApi = await _authRepository.updateProfile(
        request: request,
        sessionToken: state.sessionToken ?? '',
        refreshToken: state.refreshToken ?? '',
      );

      final (finalUserMap, finalRegisteredName, _) = _applyUserInfoToState(
        updatedUser,
        updatedUserFromApi,
        trimmedFullName,
        state.userId,
      );

      finalUserMap['fullName'] = trimmedFullName;
      finalUserMap['name'] = trimmedFullName;
      finalUserMap['initials'] = _initialsFromName(trimmedFullName);
      if (uploadedProfileUrl.isNotEmpty) {
        finalUserMap['avatarUrl'] = uploadedProfileUrl;
      }
      if (uploadedCoverUrl.isNotEmpty) {
        finalUserMap['coverUrl'] = uploadedCoverUrl;
      }

      fetchUserDetails();

      List<Map<String, dynamic>>? socialListToPersist;
      final currentSocial = finalUserMap['socialLinks'];
      if (currentSocial is List) {
        socialListToPersist = currentSocial
            .whereType<Map>()
            .map((e) => _normalizeSocialLinkMap(Map<String, dynamic>.from(e)))
            .whereType<Map<String, dynamic>>()
            .toList();
      } else if (currentSocial is Map) {
        final normalized =
            _normalizeSocialLinkMap(Map<String, dynamic>.from(currentSocial));
        if (normalized != null) {
          socialListToPersist = [normalized];
        } else {
          // Map shaped like {instagramUrl: "..."} → list of {platform,url}
          socialListToPersist = currentSocial.entries
              .map((e) {
                final url = e.value?.toString().trim() ?? '';
                if (url.isEmpty || url == 'https://') return null;
                return <String, dynamic>{
                  'platform': e.key.toString(),
                  'url': url,
                };
              })
              .whereType<Map<String, dynamic>>()
              .toList();
        }
      }

      if (socialListToPersist != null && socialListToPersist.isNotEmpty) {
        finalUserMap['socialLinks'] = socialListToPersist;
      }

      await _authRepository.persistLocalProfileDetails(
        displayName: finalUserMap['name'] as String?,
        firstName: finalUserMap['firstName'] as String?,
        middleName: finalUserMap['middleName'] as String?,
        lastName: finalUserMap['lastName'] as String?,
        bio: trimmedBio,
        username: _usernameFromHandle(finalUserMap['handle'] as String?),
        category: trimmedCategory,
        socialLinks: socialListToPersist,
      );

      emit(state.copyWith(
        isUpdatingProfile: false,
        currentUser: finalUserMap,
        lastRegisteredFullName: finalRegisteredName,
      ));

      return true;
    } on ApiException catch (e) {
      emit(state.copyWith(isUpdatingProfile: false, errorMessage: e.message));
      return false;
    } catch (_) {
      emit(state.copyWith(
        isUpdatingProfile: false,
        errorMessage: 'Unable to update profile. Please try again.',
      ));
      return false;
    }
  }

  Future<bool> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    if (state.isChangingPassword) return false;

    emit(state.copyWith(isChangingPassword: true, clearError: true));

    try {
      if ((state.sessionToken == null || state.sessionToken!.isEmpty) &&
          (state.refreshToken == null || state.refreshToken!.isEmpty)) {
        emit(state.copyWith(
          isChangingPassword: false,
          errorMessage: 'Please log in again to change your password.',
        ));
        return false;
      }

      final response = await _authRepository.changePassword(
        request: ChangePasswordRequest(
          currentPassword: currentPassword,
          newPassword: newPassword,
        ),
        sessionToken: state.sessionToken ?? '',
        refreshToken: state.refreshToken ?? '',
      );

      if (!response.success) {
        emit(state.copyWith(
          isChangingPassword: false,
          errorMessage: response.message.isNotEmpty
              ? response.message
              : 'Failed to update password. Please try again.',
        ));
        return false;
      }

      emit(state.copyWith(isChangingPassword: false, clearError: true));
      return true;
    } on ApiException catch (e) {
      // Keep the user logged in for wrong-password / validation errors.
      emit(state.copyWith(isChangingPassword: false, errorMessage: e.message));
      return false;
    } catch (_) {
      emit(state.copyWith(
        isChangingPassword: false,
        errorMessage: 'Unable to change password. Please try again.',
      ));
      return false;
    }
  }

  Future<UserInfo?> fetchUserDetails({String? targetUserId}) async {
    String? uid = targetUserId ?? state.userId;
    if (uid == null || uid.isEmpty) {
      uid = _extractUserIdFromTokens(state.sessionToken, state.refreshToken);
      if (uid != null && uid.isNotEmpty) {
        emit(state.copyWith(userId: uid));
      }
    }
    if (uid == null || uid.isEmpty) return null;
    if ((state.sessionToken == null || state.sessionToken!.isEmpty) &&
        (state.refreshToken == null || state.refreshToken!.isEmpty)) {
      return null;
    }

    try {
      final userInfo = await _authRepository.getUserDetails(
        userId: uid,
        sessionToken: state.sessionToken ?? '',
        refreshToken: state.refreshToken ?? '',
      );

      if (targetUserId == null || targetUserId == state.userId) {
        final updatedUser = Map<String, dynamic>.from(state.currentUser);
        final (userMap, newRegName, newUid) = _applyUserInfoToState(
          updatedUser,
          userInfo,
          state.lastRegisteredFullName,
          state.userId,
        );

        emit(state.copyWith(
          currentUser: userMap,
          lastRegisteredFullName: newRegName,
          userId: newUid,
        ));
        unawaited(refreshMembership());
      }

      return userInfo;
    } on ApiException catch (e) {
      debugPrint('fetchUserDetails API error: ${e.message}');
      return null;
    } catch (e) {
      debugPrint('fetchUserDetails error: $e');
      return null;
    }
  }

  static (Map<String, dynamic>, String?, String?) _applyUserInfoToState(
    Map<String, dynamic> currentUser,
    UserInfo? userInfo,
    String? lastRegisteredFullName,
    String? currentUserId,
  ) {
    if (userInfo == null) {
      return (currentUser, lastRegisteredFullName, currentUserId);
    }

    String? uid = currentUserId;
    if (userInfo.id.isNotEmpty) {
      uid = userInfo.id;
    }
    if (userInfo.username != null && userInfo.username!.isNotEmpty) {
      currentUser['handle'] = '@${userInfo.username}';
      currentUser['username'] = userInfo.username;
    }
    if (userInfo.firstName != null) {
      currentUser['firstName'] = userInfo.firstName;
    }
    if (userInfo.middleName != null) {
      currentUser['middleName'] = userInfo.middleName;
    }
    if (userInfo.lastName != null) {
      currentUser['lastName'] = userInfo.lastName;
    }

    String? regName = lastRegisteredFullName;
    final rawFullName = userInfo.rawFullName?.trim();
    if (rawFullName != null &&
        rawFullName.isNotEmpty &&
        !UserInfo.isPlaceholderName(rawFullName)) {
      regName = rawFullName;
      currentUser['fullName'] = rawFullName;
      currentUser['name'] = rawFullName;
      currentUser['initials'] = _initialsFromName(rawFullName);
    } else if (currentUser['fullName'] != null &&
        (currentUser['fullName'] as String).trim().isNotEmpty) {
      final existing = (currentUser['fullName'] as String).trim();
      currentUser['name'] = existing;
      currentUser['initials'] = _initialsFromName(existing);
    } else if (regName != null && regName.isNotEmpty) {
      currentUser['fullName'] = regName;
      currentUser['name'] = regName;
      currentUser['initials'] = _initialsFromName(regName);
    } else {
      final fallback = userInfo.fullName;
      if (fallback.isNotEmpty && !UserInfo.isPlaceholderName(fallback)) {
        currentUser['fullName'] = fallback;
        currentUser['name'] = fallback;
        currentUser['initials'] = _initialsFromName(fallback);
      } else {
        final displayName = userInfo.displayName;
        if (displayName.isNotEmpty) {
          currentUser['name'] = displayName;
          currentUser['initials'] = _initialsFromName(displayName);
        }
      }
    }

    if (userInfo.phoneNumber != null) {
      currentUser['phoneNumber'] = userInfo.phoneNumber;
    }
    if (userInfo.gender != null) currentUser['gender'] = userInfo.gender;
    if (userInfo.dob != null) currentUser['dob'] = userInfo.dob;
    if (userInfo.bio != null) {
      currentUser['bio'] = userInfo.bio!.trim();
    }
    if (userInfo.category != null) {
      currentUser['category'] = userInfo.category!.trim();
    }
    if (userInfo.profilePhotoUrl != null &&
        userInfo.profilePhotoUrl!.isNotEmpty) {
      currentUser['avatarUrl'] = userInfo.profilePhotoUrl;
    }
    if (userInfo.coverImageUrl != null && userInfo.coverImageUrl!.isNotEmpty) {
      currentUser['coverUrl'] = userInfo.coverImageUrl;
    } else {
      currentUser['coverUrl'] = '';
    }
    if (userInfo.socialLinks != null) {
      currentUser['socialLinks'] = userInfo.socialLinks;
    }
    if (userInfo.isBlueTick != null) {
      currentUser['isBlueTick'] = userInfo.isBlueTick == true;
    }
    if (userInfo.isVerified != null) {
      currentUser['isVerified'] = userInfo.isVerified == true;
    }

    return (currentUser, regName, uid);
  }

  static void _applyStoredProfileDetailsToMap(
    Map<String, dynamic> currentUser,
    StoredProfileDetails? details,
  ) {
    if (details == null) return;

    if (details.displayName != null && details.displayName!.trim().isNotEmpty) {
      final name = details.displayName!.trim();
      currentUser['fullName'] = name;
      currentUser['name'] = name;
      currentUser['initials'] = _initialsFromName(name);
    }
    if (details.firstName != null) currentUser['firstName'] = details.firstName;
    if (details.middleName != null) {
      currentUser['middleName'] = details.middleName;
    }
    if (details.lastName != null) currentUser['lastName'] = details.lastName;
    if (details.phoneNumber != null) {
      currentUser['phoneNumber'] = details.phoneNumber;
    }
    if (details.gender != null) currentUser['gender'] = details.gender;
    if (details.dob != null) currentUser['dob'] = details.dob;
    if (details.bio != null && details.bio!.trim().isNotEmpty) {
      currentUser['bio'] = details.bio!.trim();
    }
    if (details.username != null && details.username!.isNotEmpty) {
      currentUser['handle'] = '@${details.username}';
    }
    if (details.category != null) currentUser['category'] = details.category;
    if (details.socialLinks != null) {
      currentUser['socialLinks'] = details.socialLinks;
    }
  }

  Map<String, dynamic> _buildSocialLinks(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty || trimmed == 'https://') {
      return const {};
    }
    if (trimmed.contains('instagram.com')) {
      return {'instagramUrl': trimmed};
    } else if (trimmed.contains('youtube.com') ||
        trimmed.contains('youtu.be')) {
      return {'youtubeUrl': trimmed};
    } else {
      return {'websiteUrl': trimmed};
    }
  }

  /// Normalize any social-link map shape to `{platform, url}` for UI/storage.
  static Map<String, dynamic>? _normalizeSocialLinkMap(Map<String, dynamic> raw) {
    final url = SocialLinksUtils.extractUrl(raw);
    if (url.isEmpty) return null;
    return {
      'platform': raw['platform']?.toString() ??
          SocialLinksUtils.labelFor(url: url).toLowerCase(),
      'url': url,
    };
  }

  (String, String, String) _splitFullNameParts(String fullName) {
    final parts = fullName.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) {
      return ('', '', '');
    }
    if (parts.length == 1) {
      return (parts.first, '', '');
    }
    if (parts.length == 2) {
      return (parts.first, '', parts.last);
    }
    return (
      parts.first,
      parts.sublist(1, parts.length - 1).join(' '),
      parts.last,
    );
  }

  String _resolveLastNameForApi({
    required String splitLast,
    String? storedLast,
  }) {
    if (splitLast.isNotEmpty && !UserInfo.isPlaceholderName(splitLast)) {
      return splitLast;
    }
    return '';
  }

  String? _usernameFromHandle(String? handle) {
    if (handle == null || handle.isEmpty) return null;
    return handle.replaceAll('@', '');
  }

  static String? _extractUserIdFromTokens(String? token, String? refreshToken) {
    if (token != null && token.isNotEmpty) {
      final id = _extractUserIdFromJwt(token);
      if (id != null && id.isNotEmpty) return id;
    }
    if (refreshToken != null && refreshToken.isNotEmpty) {
      final id = _extractUserIdFromJwt(refreshToken);
      if (id != null && id.isNotEmpty) return id;
    }
    return null;
  }

  static String? _extractUserIdFromJwt(String token) {
    if (token.isEmpty) return null;
    try {
      final parts = token.split('.');
      if (parts.length < 2) return null;
      final normalized = base64Url.normalize(parts[1]);
      final payloadString = utf8.decode(base64Url.decode(normalized));
      final payloadMap = jsonDecode(payloadString);
      if (payloadMap is Map) {
        return payloadMap['id']?.toString() ??
            payloadMap['_id']?.toString() ??
            payloadMap['userId']?.toString() ??
            payloadMap['user_id']?.toString() ??
            payloadMap['sub']?.toString();
      }
    } catch (_) {}
    return null;
  }

  Future<FollowResponse> toggleFollow(String profileId) async {
    final repo = ProfileRepository(
      onTokensRefreshed: applyRefreshedTokens,
      onSessionRefreshFailed: handleSessionRefreshFailed,
    );
    return await repo.toggleFollow(
      profileId: profileId,
      sessionToken: state.sessionToken,
      refreshToken: state.refreshToken,
    );
  }

  static String _initialsFromName(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    }
    if (parts.isNotEmpty && parts.first.isNotEmpty) {
      return parts.first[0].toUpperCase();
    }
    return 'U';
  }
}

class LoginVerificationRequired {
  const LoginVerificationRequired({
    required this.userId,
    required this.verifyId,
    required this.channel,
    required this.destination,
    required this.email,
    required this.password,
    required this.message,
  });

  final String userId;
  final String verifyId;
  final String channel;
  final String destination;
  final String email;
  final String password;
  final String message;
}
