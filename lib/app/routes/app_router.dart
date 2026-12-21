import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:artable_app/features/wallet/presentation/bloc/wallet_cubit.dart';
import 'package:artable_app/features/rewards/presentation/bloc/rewards_cubit.dart';

import 'package:artable_app/core/auth/auth_gate.dart';
import 'package:artable_app/core/storage/deep_link_storage.dart';
import 'package:artable_app/features/auth/presentation/screens/forgot_password_screen.dart';
import 'package:artable_app/features/auth/presentation/screens/login_screen.dart';
import 'package:artable_app/features/auth/presentation/screens/onboarding_screen.dart';
import 'package:artable_app/features/auth/presentation/screens/otp_verification_screen.dart';
import 'package:artable_app/features/auth/presentation/screens/reset_password_screen.dart';
import 'package:artable_app/features/auth/presentation/screens/signup_screen.dart';
import 'package:artable_app/features/auth/presentation/screens/splash_screen.dart';
import 'package:artable_app/features/referral/data/referral_storage.dart';
import 'package:artable_app/features/bonus/presentation/screens/daily_bonus_screen.dart';
import 'package:artable_app/features/challenges/presentation/screens/categories_screen.dart';
import 'package:artable_app/features/challenges/presentation/screens/challenge_detail_screen.dart';
import 'package:artable_app/features/challenges/presentation/screens/submit_entry_screen.dart';
import 'package:artable_app/features/membership/presentation/screens/membership_plan_screen.dart';
import 'package:artable_app/features/music/data/models/music_track.dart';
import 'package:artable_app/features/music/presentation/screens/music_library_screen.dart';
import 'package:artable_app/features/music/presentation/screens/music_preview_screen.dart';
import 'package:artable_app/features/notifications/presentation/screens/notifications_screen.dart';
import 'package:artable_app/features/profile/presentation/screens/achievements_screen.dart';
import 'package:artable_app/features/profile/presentation/screens/edit_profile_screen.dart';
import 'package:artable_app/features/profile/presentation/screens/my_videos_screen.dart';
import 'package:artable_app/features/profile/presentation/screens/public_profile_screen.dart';
import 'package:artable_app/features/profile/presentation/screens/talent_score_screen.dart';
import 'package:artable_app/features/reels/presentation/screens/comments_screen.dart';
import 'package:artable_app/features/reels/presentation/screens/reels_feed_screen.dart';
import 'package:artable_app/features/reels/presentation/screens/share_report_screen.dart';
import 'package:artable_app/features/reels/presentation/screens/talent_rating_screen.dart';
import 'package:artable_app/features/reels/presentation/screens/video_detail_screen.dart';
import 'package:artable_app/features/referral/presentation/screens/invite_friends_screen.dart';
import 'package:artable_app/features/rewards/presentation/screens/cash_rewards_screen.dart';
import 'package:artable_app/features/rewards/presentation/screens/reward_detail_screen.dart';
import 'package:artable_app/features/rewards/presentation/screens/rewards_screen.dart';
import 'package:artable_app/features/rewards/presentation/screens/voucher_rewards_screen.dart';
import 'package:artable_app/features/leaderboard/presentation/screens/leaderboard_screen.dart';
import 'package:artable_app/features/trending/presentation/screens/search_results_screen.dart';
import 'package:artable_app/features/trending/presentation/screens/search_screen.dart';
import 'package:artable_app/features/trending/presentation/screens/trending_videos_screen.dart';
import 'package:artable_app/features/settings/presentation/screens/help_support_screen.dart';
import 'package:artable_app/features/settings/presentation/screens/logout_delete_confirm_screen.dart';
import 'package:artable_app/features/settings/presentation/screens/notification_settings_screen.dart';
import 'package:artable_app/features/settings/presentation/screens/privacy_policy_screen.dart';
import 'package:artable_app/features/settings/presentation/screens/settings_screen.dart';
import 'package:artable_app/features/settings/presentation/screens/terms_screen.dart';
import 'package:artable_app/features/settings/presentation/screens/change_password_screen.dart';
import 'package:artable_app/features/settings/presentation/screens/privacy_settings_screen.dart';
import 'package:artable_app/features/studio/presentation/screens/studio_camera_screen.dart';
import 'package:artable_app/features/studio/presentation/screens/studio_details_screen.dart';
import 'package:artable_app/features/studio/presentation/screens/studio_drafts_screen.dart';
import 'package:artable_app/features/studio/presentation/screens/studio_filters_screen.dart';
import 'package:artable_app/features/studio/presentation/screens/studio_music_screen.dart';
import 'package:artable_app/features/studio/presentation/screens/studio_start_screen.dart';
import 'package:artable_app/features/studio/presentation/screens/studio_success_screen.dart';
import 'package:artable_app/features/studio/presentation/screens/studio_edit_video_screen.dart';
import 'package:artable_app/features/studio/presentation/screens/studio_upload_screen.dart';
import 'package:artable_app/features/wallet/presentation/screens/wallet_screen.dart';
import 'package:artable_app/features/wallet/presentation/screens/withdrawal_request_screen.dart';
import 'package:artable_app/features/wallet/presentation/screens/transaction_history_screen.dart';
import 'package:artable_app/features/winners/presentation/screens/winners_screen.dart';
import 'package:artable_app/features/winners/presentation/screens/winner_detail_screen.dart';
import 'package:artable_app/features/winners/presentation/screens/prize_tracking_screen.dart';
import 'package:artable_app/features/shell/presentation/screens/main_tab_shell.dart';
import 'app_routes.dart';

abstract final class AppRouter {
  static const _publicExact = <String>{
    AppRoutes.splash,
    AppRoutes.onboarding,
    AppRoutes.login,
    AppRoutes.signup,
    AppRoutes.otpVerification,
    AppRoutes.forgotPassword,
    AppRoutes.resetPassword,
  };

  static bool _isPublicLocation(String loc) {
    if (_publicExact.contains(loc)) return true;
    if (loc.startsWith('/invite/')) return true;
    // Deep-link paths may hit the router before DeepLinkService rewrites them.
    if (loc.startsWith('/video/')) return true;
    if (loc.startsWith('/profile/')) return true;
    return false;
  }

  static GoRouter create() {
    return GoRouter(
      initialLocation: AppRoutes.splash,
      refreshListenable: AuthGate.instance,
      redirect: (context, state) {
        final gate = AuthGate.instance;
        // Splash / first frame before session restore finishes.
        if (!gate.initialized) return null;

        final loc = state.matchedLocation;
        final isPublic = _isPublicLocation(loc);

        if (!gate.isLoggedIn && !isPublic) {
          return AppRoutes.login;
        }

        if (gate.isLoggedIn &&
            (loc == AppRoutes.login ||
                loc == AppRoutes.signup ||
                loc == AppRoutes.onboarding)) {
          return AppRoutes.home;
        }

        return null;
      },
      routes: [
        GoRoute(
          path: AppRoutes.splash,
          builder: (context, state) => const SplashScreen(),
        ),
        GoRoute(
          path: AppRoutes.onboarding,
          builder: (context, state) => const OnboardingScreen(),
        ),
        GoRoute(
          path: AppRoutes.login,
          builder: (context, state) {
            final extraMap = state.extra is Map ? (state.extra as Map) : null;
            final email = state.uri.queryParameters['email'] ??
                extraMap?['email']?.toString();
            final password = state.uri.queryParameters['password'] ??
                extraMap?['password']?.toString();
            return LoginScreen(
              initialEmail: email,
              initialPassword: password,
            );
          },
        ),
        GoRoute(
          path: AppRoutes.signup,
          builder: (context, state) {
            final code = state.uri.queryParameters['ref'] ??
                state.uri.queryParameters['code'];
            return SignupScreen(initialReferralCode: code);
          },
        ),
        GoRoute(
          path: AppRoutes.inviteDeepLink,
          redirect: (context, state) {
            final code = state.pathParameters['code']?.trim() ?? '';
            if (code.isNotEmpty) {
              // Persist before signup / home so OTP or logged-in apply can run.
              ReferralStorage.savePendingCode(code);
            }
            // Logged-in users: keep the pending code and land on Home.
            if (AuthGate.instance.isLoggedIn) {
              return AppRoutes.home;
            }
            final encoded = Uri.encodeComponent(code);
            return code.isEmpty
                ? AppRoutes.signup
                : '${AppRoutes.signup}?ref=$encoded';
          },
        ),
        GoRoute(
          path: AppRoutes.videoShareDeepLink,
          redirect: (context, state) {
            final id = state.pathParameters['id']?.trim() ?? '';
            if (id.isEmpty) return AppRoutes.reelsFeed;
            if (!AuthGate.instance.isLoggedIn) {
              DeepLinkStorage.savePendingUri('https://artable.app/video/$id');
              return AppRoutes.login;
            }
            return '${AppRoutes.reelsFeed}?id=${Uri.encodeComponent(id)}';
          },
        ),
        GoRoute(
          path: AppRoutes.profileShareDeepLink,
          redirect: (context, state) {
            final id = state.pathParameters['id']?.trim() ?? '';
            if (id.isEmpty) return AppRoutes.home;
            if (!AuthGate.instance.isLoggedIn) {
              DeepLinkStorage.savePendingUri('https://artable.app/profile/$id');
              return AppRoutes.login;
            }
            return '${AppRoutes.publicProfile}?id=${Uri.encodeComponent(id)}';
          },
        ),
        GoRoute(
          path: AppRoutes.otpVerification,
          builder: (context, state) {
            final from = state.uri.queryParameters['from'] ?? 'signup';
            final destination =
                state.uri.queryParameters['destination'] ?? '+1 •••• •• 123';
            final extraMap = state.extra is Map ? (state.extra as Map) : null;
            final verifyId = state.uri.queryParameters['verifyId'] ??
                extraMap?['verifyId']?.toString() ??
                '';
            final userId = state.uri.queryParameters['userId'] ??
                extraMap?['userId']?.toString() ??
                '';
            final channel = state.uri.queryParameters['channel'] ??
                extraMap?['channel']?.toString() ??
                'SMS';
            final email = state.uri.queryParameters['email'] ??
                extraMap?['email']?.toString();
            final phoneNumber = state.uri.queryParameters['phone'] ??
                extraMap?['phoneNumber']?.toString();
            final password = state.uri.queryParameters['password'] ??
                extraMap?['password']?.toString();

            return OtpVerificationScreen(
              from: from,
              destination: destination,
              verifyId: verifyId,
              userId: userId,
              channel: channel,
              email: email,
              phoneNumber: phoneNumber,
              password: password,
            );
          },
        ),
        GoRoute(
          path: AppRoutes.forgotPassword,
          builder: (context, state) => const ForgotPasswordScreen(),
        ),
        GoRoute(
          path: AppRoutes.resetPassword,
          builder: (context, state) {
            final extraMap = state.extra is Map ? (state.extra as Map) : null;
            final email = state.uri.queryParameters['email'] ??
                extraMap?['email']?.toString();
            final token = state.uri.queryParameters['token'] ??
                state.uri.queryParameters['resetToken'] ??
                extraMap?['token']?.toString() ??
                extraMap?['resetToken']?.toString();
            return ResetPasswordScreen(
              email: email,
              token: token,
            );
          },
        ),
        GoRoute(
          path: AppRoutes.home,
          builder: (context, state) => const MainTabShell(initialIndex: 0),
        ),
        GoRoute(
          path: AppRoutes.challenges,
          builder: (context, state) {
            final categoryId = state.uri.queryParameters['categoryId'] ??
                state.uri.queryParameters['category'];
            final tab = state.uri.queryParameters['tab'];
            return MainTabShell(
              initialIndex: 1,
              categoryFilter: categoryId,
              initialChallengesTab: tab ?? 'active',
            );
          },
        ),
        GoRoute(
          path: AppRoutes.categories,
          builder: (context, state) => const CategoriesScreen(),
        ),
        GoRoute(
          path: AppRoutes.submitEntry,
          builder: (context, state) {
            final id = state.uri.queryParameters['id'];
            return SubmitEntryScreen(challengeId: id);
          },
        ),
        GoRoute(
          path: AppRoutes.challengeDetail,
          builder: (context, state) {
            final id = state.uri.queryParameters['id'] ?? '';
            return ChallengeDetailScreen(challengeId: id);
          },
        ),
        GoRoute(
          path: AppRoutes.studioStart,
          builder: (context, state) => StudioStartScreen(
            challengeId: state.uri.queryParameters['id'],
          ),
        ),
        GoRoute(
          path: AppRoutes.studioDrafts,
          builder: (context, state) => StudioDraftsScreen(
            challengeId: state.uri.queryParameters['id'] ?? state.uri.queryParameters['challengeId'],
            selectForMerge: state.uri.queryParameters['selectForMerge'] == 'true' || state.uri.queryParameters['merge'] == 'true',
          ),
        ),
        GoRoute(
          name: AppRoutes.studioCamera,
          path: AppRoutes.studioCamera,
          builder: (context, state) => StudioCameraScreen(
            challengeId: state.uri.queryParameters['id'],
          ),
        ),
        GoRoute(
          path: AppRoutes.studioMusic,
          builder: (context, state) => StudioMusicScreen(
            challengeId: state.uri.queryParameters['id'],
          ),
        ),
        GoRoute(
          path: AppRoutes.studioFilters,
          builder: (context, state) => StudioFiltersScreen(
            challengeId: state.uri.queryParameters['id'],
          ),
        ),
        GoRoute(
          path: AppRoutes.studioPreview,
          builder: (context, state) => StudioEditVideoScreen(
            challengeId: state.uri.queryParameters['id'],
            draftId: state.uri.queryParameters['draft'],
          ),
        ),
        GoRoute(
          path: AppRoutes.studioDetails,
          builder: (context, state) => StudioDetailsScreen(
            challengeId: state.uri.queryParameters['id'],
            draftId: state.uri.queryParameters['draft'],
          ),
        ),
        GoRoute(
          path: AppRoutes.studioEditVideo,
          builder: (context, state) => StudioEditVideoScreen(
            challengeId: state.uri.queryParameters['id'],
            draftId: state.uri.queryParameters['draft'],
          ),
        ),
        GoRoute(
          path: AppRoutes.studioUpload,
          builder: (context, state) => StudioUploadScreen(
            challengeId: state.uri.queryParameters['id'],
            draftId: state.uri.queryParameters['draft'],
          ),
        ),
        GoRoute(
          path: AppRoutes.studioSuccess,
          builder: (context, state) => StudioSuccessScreen(
            challengeId: state.uri.queryParameters['id'],
          ),
        ),
        GoRoute(
          path: AppRoutes.reelsFeed,
          builder: (context, state) => ReelsFeedScreen(
            initialReelId: state.uri.queryParameters['id'],
            initialReelData: state.extra is Map ? Map<String, dynamic>.from(state.extra as Map) : null,
          ),
        ),
        GoRoute(
          path: AppRoutes.talentRating,
          builder: (context, state) => TalentRatingScreen(
            reelId: state.uri.queryParameters['id'],
            initialReelData: state.extra is Map
                ? Map<String, dynamic>.from(state.extra as Map)
                : null,
          ),
        ),
        GoRoute(
          path: AppRoutes.videoDetail,
          builder: (context, state) => VideoDetailScreen(
            reelId: state.uri.queryParameters['id'],
            initialReelData: state.extra is Map ? Map<String, dynamic>.from(state.extra as Map) : null,
          ),
        ),
        GoRoute(
          path: AppRoutes.comments,
          builder: (context, state) => CommentsScreen(
            reelId: state.uri.queryParameters['id'],
          ),
        ),
        GoRoute(
          path: AppRoutes.shareReport,
          builder: (context, state) {
            final extraMap = state.extra is Map<String, dynamic>
                ? state.extra as Map<String, dynamic>
                : null;
            return ShareReportScreen(
              reelId: state.uri.queryParameters['id'] ?? extraMap?['reelId']?.toString(),
              videoUrl: state.uri.queryParameters['videoUrl'] ?? extraMap?['videoUrl']?.toString(),
              title: extraMap?['title']?.toString(),
              caption: extraMap?['caption']?.toString(),
              description: extraMap?['description']?.toString(),
              musicUrl: extraMap?['musicUrl']?.toString(),
              musicName: extraMap?['musicName']?.toString(),
              musicStartSeconds:
                  (extraMap?['musicStartSeconds'] as num?)?.toDouble(),
              musicCropDuration:
                  (extraMap?['musicCropDuration'] as num?)?.toDouble(),
              shareAlreadyRecorded: extraMap?['shareAlreadyRecorded'] == true,
            );
          },
        ),
        GoRoute(
          path: AppRoutes.search,
          builder: (context, state) => const SearchScreen(),
        ),
        GoRoute(
          path: AppRoutes.searchResults,
          builder: (context, state) => SearchResultsScreen(
            query: state.uri.queryParameters['q'] ?? '',
          ),
        ),
        GoRoute(
          path: AppRoutes.trendingVideos,
          builder: (context, state) => const TrendingVideosScreen(),
        ),
        GoRoute(
          path: AppRoutes.leaderboard,
          builder: (context, state) => LeaderboardScreen(
            challengeId: state.uri.queryParameters['challengeId'],
          ),
        ),
        GoRoute(
          path: AppRoutes.editProfile,
          builder: (context, state) => const EditProfileScreen(),
        ),
        GoRoute(
          path: AppRoutes.myProfile,
          builder: (context, state) => const MainTabShell(initialIndex: 4),
        ),
        GoRoute(
          path: AppRoutes.profile,
          builder: (context, state) => const MainTabShell(initialIndex: 4),
        ),
        GoRoute(
          path: AppRoutes.publicProfile,
          builder: (context, state) => PublicProfileScreen(
            userId: state.uri.queryParameters['id'],
          ),
        ),
        GoRoute(
          path: AppRoutes.myVideos,
          builder: (context, state) => MyVideosScreen(
            initialTab: state.uri.queryParameters['tab'] ?? 'ALL',
          ),
        ),
        GoRoute(
          path: AppRoutes.achievements,
          builder: (context, state) => const AchievementsScreen(),
        ),
        GoRoute(
          path: AppRoutes.talentScore,
          builder: (context, state) => const TalentScoreScreen(),
        ),
        GoRoute(
          path: AppRoutes.rewardDetail,
          builder: (context, state) => RewardDetailScreen(
            rewardId: state.uri.queryParameters['id'],
          ),
        ),
        GoRoute(
          path: AppRoutes.wallet,
          builder: (context, state) {
            context.read<WalletCubit>().loadWalletInfo();
            return const WalletScreen();
          },
        ),
        GoRoute(
          path: AppRoutes.withdrawalRequest,
          builder: (context, state) => const WithdrawalRequestScreen(),
        ),
        GoRoute(
          path: AppRoutes.prizeTracking,
          builder: (context, state) => PrizeTrackingScreen(
            rewardId: state.uri.queryParameters['id'],
          ),
        ),
        GoRoute(
          path: AppRoutes.winners,
          builder: (context, state) => WinnersScreen(
            challengeId: state.uri.queryParameters['challengeId'] ??
                state.uri.queryParameters['id'],
          ),
        ),
        GoRoute(
          path: AppRoutes.winnerDetail,
          builder: (context, state) => WinnerDetailScreen(
            winnerId: state.uri.queryParameters['id'],
          ),
        ),
        GoRoute(
          path: AppRoutes.inviteFriends,
          builder: (context, state) => const InviteFriendsScreen(),
        ),
        GoRoute(
          path: AppRoutes.referralTracking,
          builder: (context, state) => const ReferralTrackingScreen(),
        ),
        GoRoute(
          path: AppRoutes.musicLibrary,
          builder: (context, state) => const MusicLibraryScreen(),
        ),
        GoRoute(
          path: AppRoutes.musicPreview,
          builder: (context, state) => MusicPreviewScreen(
            trackId: state.uri.queryParameters['id'],
            initialTrack:
                state.extra is MusicTrack ? state.extra as MusicTrack : null,
          ),
        ),
        GoRoute(
          path: AppRoutes.dailyBonus,
          builder: (context, state) => const DailyBonusScreen(),
        ),
        GoRoute(
          path: AppRoutes.rewardCalendar,
          builder: (context, state) => const RewardCalendarScreen(),
        ),
        GoRoute(
          path: AppRoutes.notifications,
          builder: (context, state) => const NotificationsScreen(),
        ),
        GoRoute(
          path: AppRoutes.subscriptionSuccess,
          builder: (context, state) => const SubscriptionSuccessScreen(),
        ),
        GoRoute(
          path: AppRoutes.activityCenter,
          builder: (context, state) => const MainTabShell(initialIndex: 3),
        ),
        GoRoute(
          path: AppRoutes.membershipPlan,
          builder: (context, state) => const MembershipPlanScreen(),
        ),
        GoRoute(
          path: AppRoutes.primePayment,
          builder: (context, state) => PrimePaymentScreen(
            planId: state.uri.queryParameters['planId'],
          ),
        ),
        GoRoute(
          path: AppRoutes.settings,
          pageBuilder: (context, state) => CustomTransitionPage<void>(
            key: state.pageKey,
            child: const SettingsScreen(),
            transitionDuration: const Duration(milliseconds: 260),
            reverseTransitionDuration: const Duration(milliseconds: 240),
            transitionsBuilder: (context, animation, secondaryAnimation, child) {
              final curved = CurvedAnimation(
                parent: animation,
                curve: Curves.easeOutCubic,
                reverseCurve: Curves.easeInCubic,
              );
              return SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(-1.0, 0.0),
                  end: Offset.zero,
                ).animate(curved),
                child: child,
              );
            },
          ),
        ),
        GoRoute(
          path: AppRoutes.changePassword,
          builder: (context, state) => const ChangePasswordScreen(),
        ),
        GoRoute(
          path: AppRoutes.notificationSettings,
          builder: (context, state) => const NotificationSettingsScreen(),
        ),
        GoRoute(
          path: AppRoutes.privacySettings,
          builder: (context, state) => const PrivacySettingsScreen(),
        ),
        GoRoute(
          path: AppRoutes.terms,
          builder: (context, state) => const TermsScreen(),
        ),
        GoRoute(
          path: AppRoutes.privacyPolicy,
          builder: (context, state) => const PrivacyPolicyScreen(),
        ),
        GoRoute(
          path: AppRoutes.helpSupport,
          builder: (context, state) => const HelpSupportScreen(),
        ),
        GoRoute(
          path: AppRoutes.logoutDeleteConfirm,
          builder: (context, state) => LogoutDeleteConfirmScreen(
            mode: state.uri.queryParameters['mode'] ?? 'logout',
          ),
        ),
        GoRoute(
          path: AppRoutes.transactionHistory,
          builder: (context, state) => const TransactionHistoryScreen(),
        ),
        GoRoute(
          path: AppRoutes.rewards,
          builder: (context, state) {
            context.read<RewardsCubit>().loadRewards();
            return const RewardsScreen();
          },
        ),
        GoRoute(
          path: AppRoutes.cashRewards,
          builder: (context, state) => const CashRewardsScreen(),
        ),
        GoRoute(
          path: AppRoutes.voucherRewards,
          builder: (context, state) => const VoucherRewardsScreen(),
        ),
        GoRoute(
          path: AppRoutes.productRewards,
          builder: (context, state) => const ProductRewardsScreen(),
        ),
        GoRoute(
          path: AppRoutes.sponsorRewards,
          builder: (context, state) => const SponsorRewardsScreen(),
        ),
      ],
    );
  }
}
/// Back-compat alias used by [ArtableApp] in `lib/app.dart`.
final GoRouter appRouter = AppRouter.create();

