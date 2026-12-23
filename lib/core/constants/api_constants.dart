import 'package:artable_app/core/network/api_config.dart';

class ApiConstants {
  ApiConstants._();

  /// Kept for compatibility; the domain is configured only in [ApiConfig].
  static const String baseUrl = ApiConfig.baseUrl;
  static const int connectTimeout = 30000;
  static const int receiveTimeout = 30000;

  // Endpoints
  static const String login = '/auth/login';
  static const String socialLogin = '/auth/social-login';
  static const String register = '/auth/register';
  static const String verifyOtp = '/auth/verify-otp';
  static const String resendOtp = '/auth/resend-otp';
  static const String forgotPassword = '/auth/forgot-password';
  static const String forgotPasswordVerifyOtp = '/auth/forgot-password/verify-otp';
  static const String resetPassword = '/auth/reset-password';
  static const String tokenVerify = '/auth/token-verify';
  static const String logout = '/auth/logout';
  static const String user = '/user';
  static const String changePassword = '/user/change-password';
  static const String home = '/app/home';
  static const String categories = '/app/categories';
  static const String challenges = '/app/challenges';
  static const String leaderboard = '/app/leaderboard';
  static const String trendingVideos = '/app/videos/trending';
  /// POST `/app/videos/:id/view` — increment watch count (auth required).
  static String videoView(String videoId) => '/app/videos/$videoId/view';
  static const String profileStats = '/app/profile/stats';
  static const String achievements = '/app/profile/achievements';
  static const String profile = '/app/profile';
  static const String profileVideos = '/app/profile/videos';
  static const String studioDrafts = '/app/studio/drafts';
  static const String rewards = '/app/rewards';
  static const String dailyBonusCalendar = '/app/daily-bonus/calendar';
  static const String dailyBonusClaim = '/app/daily-bonus/claim';
  static const String referralsInvite = '/app/referrals/invite';
  static const String referralsTracking = '/app/referrals/tracking';
  static const String referralsApply = '/app/referrals/apply';

  static const String wallet = '/app/wallet';
  static const String walletTransactions = '/app/wallet/transactions';
  static const String walletWithdraw = '/app/wallet/withdraw';
  static const String walletWithdrawals = '/app/wallet/withdrawals';

  static const String membershipPlans = '/app/membership/plans';
  static const String membershipSubscribe = '/app/membership/subscribe';
  static const String membershipVerifyPayment = '/app/membership/verify-payment';
  static const String membershipMe = '/app/membership/me';

  static const String notifications = '/app/notifications';
  static const String notificationsRead = '/app/notifications/read';
  static const String activity = '/app/activity';
  static const String search = '/app/search';
  static const String music = '/app/music';
  static String musicById(String id) => '/app/music/$id';
  static String musicSave(String id) => '/app/music/$id/save';

  static const String settingsPrivacy = '/app/settings/privacy';
  static const String settingsNotifications = '/app/settings/notifications';
}
