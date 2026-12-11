import 'dart:async';
import 'package:artable_app/features/auth/presentation/bloc/auth_cubit.dart';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';
import 'package:artable_app/app/theme/app_colors.dart';
import 'package:artable_app/app/theme/app_gradients.dart';
import 'package:artable_app/app/theme/app_typography.dart';
import 'package:artable_app/features/home/presentation/bloc/home_cubit.dart';
import 'package:artable_app/features/trending/presentation/bloc/trending_videos_cubit.dart';
import 'package:artable_app/features/trending/data/models/trending_videos_response.dart';
import 'package:artable_app/features/reels/presentation/bloc/reels_cubit.dart';
import 'package:artable_app/data/datasources/mock_data.dart';
import 'package:artable_app/app/routes/app_routes.dart';
import 'package:artable_app/features/shell/presentation/widgets/app_shell.dart';
import 'package:artable_app/features/shell/presentation/widgets/bottom_nav.dart';
import 'package:artable_app/core/widgets/network_image_widget.dart';
import 'package:artable_app/core/utils/app_filter_utils.dart';
import 'package:artable_app/core/utils/media_url_utils.dart';
import 'package:artable_app/core/utils/reel_helpers.dart';
import 'package:artable_app/core/widgets/section_header.dart';
import 'package:artable_app/features/studio/presentation/widgets/studio_header.dart';
import 'package:artable_app/core/network/network_utils.dart';
import 'package:artable_app/core/widgets/no_internet_dialog.dart';
import 'package:artable_app/features/home/presentation/bloc/home_state.dart';
import 'package:artable_app/features/home/data/models/home_ui_mapper.dart';
import 'package:artable_app/features/home/presentation/widgets/home_banner_ad.dart';
import 'package:artable_app/features/home/presentation/widgets/home_native_ad.dart';
import 'package:artable_app/features/referral/presentation/bloc/referral_cubit.dart';
import 'package:artable_app/features/challenges/presentation/bloc/challenges_cubit.dart';
import 'package:artable_app/features/wallet/presentation/bloc/wallet_cubit.dart';
import 'package:artable_app/features/rewards/presentation/bloc/rewards_cubit.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _heroController = PageController();
  final ValueNotifier<int> _heroIndex = ValueNotifier<int>(0);
  bool _isNoInternetDialogShowing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Dashboard + dedicated trending API — home payload often omits reels,
      // so first paint was empty until View All loaded TrendingVideosCubit.
      context.read<HomeCubit>().loadHomeDashboard(forceRefresh: true);
      unawaited(
        context.read<TrendingVideosCubit>().loadTrendingVideos(forceRefresh: true),
      );
      unawaited(
        context.read<ChallengesCubit>().loadTabChallenges('ACTIVE', forceRefresh: true),
      );
      // Apply invite code if user opened /invite/{code} while logged in.
      unawaited(
        context.read<ReferralCubit>().applyPendingReferralIfAny(),
      );
      // Pre-fetch wallet and rewards so balance is instantly ready before user opens them.
      unawaited(
        context.read<WalletCubit>().loadWalletInfo(),
      );
      unawaited(
        context.read<RewardsCubit>().loadRewards(),
      );
    });
  }

  @override
  void dispose() {
    _heroController.dispose();
    _heroIndex.dispose();
    super.dispose();
  }

  Future<void> _handleHomeTransportError(String? errorMessage) async {
    if (_isNoInternetDialogShowing) return;

    final looksOffline = NetworkUtils.isOfflineError(errorMessage);
    final online = looksOffline ? false : await NetworkUtils.hasInternet();
    if (!mounted) return;

    if (!online) {
      _isNoInternetDialogShowing = true;
      await NoInternetDialog.show(
        context,
        onRetry: () {
          _isNoInternetDialogShowing = false;
          context.read<HomeCubit>().loadHomeDashboard(forceRefresh: true);
          context
              .read<TrendingVideosCubit>()
              .loadTrendingVideos(forceRefresh: true);
        },
      );
      _isNoInternetDialogShowing = false;
      return;
    }

    final msg = (errorMessage == null || errorMessage.isEmpty)
        ? NetworkUtils.serverUnreachableMessage
        : errorMessage;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final heroBannerSlides = context.select<HomeCubit, List<Map<String, dynamic>>>(
      (vm) => vm.heroBannerSlides,
    );
    final challengesCubit = context.watch<ChallengesCubit>();
    final apiActiveChallenges = challengesCubit.getChallengesForTab('ACTIVE');
    final homeActiveChallenges = context.select<HomeCubit, List<Map<String, dynamic>>>(
      (vm) => vm.activeChallenges,
    );
    final activeChallenges = () {
      if (apiActiveChallenges.isEmpty) return homeActiveChallenges;
      // Prefer ACTIVE tab data, but keep dashboard images when list payload
      // ships empty banner/image fields (detail API still has them).
      final homeById = <String, Map<String, dynamic>>{
        for (final c in homeActiveChallenges)
          if ((c['id']?.toString() ?? '').isNotEmpty) c['id'].toString(): c,
      };
      return apiActiveChallenges.map((c) {
        final id = c['id']?.toString() ?? '';
        final current = (c['imageUrl'] ?? c['bannerUrl'] ?? '').toString().trim();
        if (current.isNotEmpty || id.isEmpty || !homeById.containsKey(id)) {
          return c;
        }
        final homeImg =
            (homeById[id]!['imageUrl'] ?? homeById[id]!['bannerUrl'] ?? '')
                .toString()
                .trim();
        if (homeImg.isEmpty) return c;
        return {...c, 'imageUrl': homeImg, 'bannerUrl': homeImg};
      }).toList();
    }();
    // Same Active list as Challenges tab — not dashboard promo banners.
    final megaPromoBanners = activeChallenges
        .map(_activeChallengeToMegaPromo)
        .where((b) => (b['title'] as String?)?.trim().isNotEmpty == true)
        .toList();
    final trendingCubit = context.watch<TrendingVideosCubit>();
    final apiTrendingVideos = trendingCubit.videos;
    final homeCubitTrendingReels = context.select<HomeCubit, List<Map<String, dynamic>>>(
      (vm) => vm.trendingReels,
    );
    // Rebuild when Full Reel likes/comments change so Home totals stay live.
    final reelsCubit = context.watch<ReelsCubit>();
    final List<Map<String, dynamic>> trendingReels = [];
    final Set<String> seenIds = {};

    Map<String, dynamic> withLive(Map<String, dynamic> item) {
      final id = item['id']?.toString() ?? item['_id']?.toString() ?? '';
      if (id.isEmpty) return item;
      final live = reelsCubit.getVideo(id);
      final out = ReelHelpers.withLiveEngagement(item, live);
      // Always prefer ReelsCubit comment totals after Full Reel / Comments.
      final known = live != null ||
          reelsCubit.state.commentsMap.containsKey(id);
      if (known) {
        final base = TrendingVideoItem.parseCount(
          out['commentsCount'] ?? out['commentCount'] ?? out['comments'],
        );
        final n = reelsCubit.getCommentsCount(id, base);
        out['commentsCount'] = n;
        out['commentCount'] = n;
        out['comments'] = TrendingVideoItem.formatCount(n);
      }
      return out;
    }

    for (final item in homeCubitTrendingReels) {
      if (!HomeUiMapper.isItemLive(item)) continue;
      final id = item['id']?.toString() ?? '';
      if (id.isNotEmpty && !seenIds.contains(id)) {
        seenIds.add(id);
        trendingReels.add(withLive(item));
      }
    }

    for (final v in apiTrendingVideos) {
      if (!v.isVideoLive || v.isDraft) continue;
      final item = v.toUiMap();
      if (!HomeUiMapper.isItemLive(item)) continue;
      final id = item['id']?.toString() ?? '';
      if (id.isNotEmpty && !seenIds.contains(id)) {
        seenIds.add(id);
        trendingReels.add(withLive(item));
      }
    }
    final isLoading = context.select<HomeCubit, bool>((vm) => vm.isLoading);
    final isAdFree =
        context.select<AuthCubit, bool>((auth) => auth.state.isAdFree);
    final quickActions = [
      ...MockData.QUICK_ACTIONS,
      {
        'label': 'View More',
        'icon': 'chevronRight',
        'href': AppRoutes.categories,
        'tint': 'viewmore',
      },
    ];

    return AppShell(
      currentPath: AppRoutes.home,
      bottomNavVariant: BottomNavVariant.home,
      body: BlocListener<HomeCubit, HomeState>(
        listenWhen: (prev, curr) =>
            curr.errorMessage != null &&
            curr.errorMessage != prev.errorMessage &&
            curr.dashboard == null &&
            !curr.isLoading &&
            NetworkUtils.isNetworkError(curr.errorMessage),
        listener: (context, state) {
          unawaited(_handleHomeTransportError(state.errorMessage));
        },
        child: Stack(
          children: [
            RefreshIndicator(
              onRefresh: () async {
                await Future.wait([
                  context.read<HomeCubit>().loadHomeDashboard(forceRefresh: true),
                  context.read<TrendingVideosCubit>().loadTrendingVideos(forceRefresh: true),
                  context.read<ChallengesCubit>().loadTabChallenges('ACTIVE', forceRefresh: true),
                ]);
              },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                const SliverToBoxAdapter(child: StudioHeader()),
                if (!isAdFree)
                  const SliverToBoxAdapter(
                    child: HomeBannerAd(fallback: _SponsoredBanner()),
                  ),
                SliverToBoxAdapter(
                  child: _HeroSlider(
                    controller: _heroController,
                    indexListenable: _heroIndex,
                    onPageChanged: (i) => _heroIndex.value = i,
                    apiBannerSlides: heroBannerSlides,
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _QuickStripCard(actions: quickActions),
                        _ActiveChallengesCard(challenges: activeChallenges),
                        const SectionHeader(
                          title: '🔥 Trending Reels',
                          viewAllLabel: 'View All',
                          viewAllRoute: AppRoutes.trendingVideos,
                          marginTop: 18,
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  sliver: _ReelGrid.buildSliver(trendingReels.take(6).toList()),
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 8),
                  sliver: SliverToBoxAdapter(
                    child: _MegaPromoScroll(banners: megaPromoBanners),
                  ),
                ),
                if (!isAdFree)
                  const SliverToBoxAdapter(
                    child: HomeNativeAd(fallback: _DownloadBanner()),
                  ),
              ],
            ),
          ),
          if (isLoading)
            const Positioned.fill(
              child: ColoredBox(
                color: Color(0x88FFFFFF),
                child: Center(
                  child: CircularProgressIndicator(color: AppColors.purple),
                ),
              ),
            ),
        ],
      ),
    ),
    );
  }
}

class _SponsoredBanner extends StatelessWidget {
  const _SponsoredBanner();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 134,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          const ColoredBox(color: Colors.white),
          Positioned(
            top: 0,
            right: 0,
            bottom: 0,
            width: MediaQuery.sizeOf(context).width * 0.68,
            child: ClipPath(
              clipper: _DiagonalClipper(),
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment(-0.5, -0.2),
                    end: Alignment(1, 1),
                    colors: [
                      Colors.white,
                      Colors.white,
                      Color(0xFFE8283F),
                      Color(0xFFC4101F),
                      Color(0xFF1A1A1A),
                    ],
                    stops: [0, 0.08, 0.22, 0.55, 1],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 12,
            right: 14,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFFFFC24D),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                'Ad',
                style: AppTypography.body(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF2A1300),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
              SizedBox(
                width: MediaQuery.sizeOf(context).width * 0.4,
                child: const NetworkImageWidget(
                  url: 'https://images.unsplash.com/photo-1698440235228-9c617924c06e?w=340&h=340&q=80&auto=format&fit=crop',
                  height: 134,
                ),
              ),
              Expanded(
                child: SizedBox(
                  height: 134,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'NEW ARRIVAL',
                              style: AppTypography.body(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF6B6660),
                                letterSpacing: 0.5,
                                height: 1.1,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Run Faster.\nBe Stronger.',
                              maxLines: 2,
                              style: AppTypography.display(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: const Color(0xFF17120F),
                                height: 1.22,
                              ),
                            ),
                            const SizedBox(height: 11),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 15,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                gradient: AppGradients.button,
                                borderRadius: BorderRadius.circular(18),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x52FF3D77),
                                    blurRadius: 12,
                                    offset: Offset(0, 6),
                                  ),
                                ],
                              ),
                              child: Text(
                                'SHOP NOW',
                                style: AppTypography.body(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  letterSpacing: 0.2,
                                  height: 1.1,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SizedBox(
                height: 134,
                child: Padding(
                  padding: const EdgeInsets.only(right: 18),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                    Text(
                      'SPORTIFY',
                      style: AppTypography.body(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'UP TO',
                      style: AppTypography.display(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: 0.3,
                      ),
                    ),
                    Text(
                      '40% OFF',
                      style: AppTypography.display(
                        fontSize: 23,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFFFFC24D),
                        height: 1.05,
                      ),
                    ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DiagonalClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) {
    return Path()
      ..moveTo(size.width * 0.22, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _HeroSlider extends StatelessWidget {
  const _HeroSlider({
    required this.controller,
    required this.indexListenable,
    required this.onPageChanged,
    required this.apiBannerSlides,
  });

  final PageController controller;
  final ValueListenable<int> indexListenable;
  final ValueChanged<int> onPageChanged;
  final List<Map<String, dynamic>> apiBannerSlides;

  @override
  Widget build(BuildContext context) {
    final List<Widget> slides;
    if (apiBannerSlides.isNotEmpty) {
      slides = apiBannerSlides.map((slide) {
        final title = slide['title'] as String? ?? '';
        final imageUrl = slide['imageUrl'] as String? ?? '';
        final subtitle = slide['subtitle'] as String? ?? '';
        final cta = slide['cta'] as String? ?? 'Join Now';
        final linkUrl = slide['linkUrl'] as String?;

        void handleBannerTap() {
          if (linkUrl != null && linkUrl.isNotEmpty) {
            if (linkUrl.startsWith('http://') ||
                linkUrl.startsWith('https://')) {
              MainTabShellScope.goToChallenges(context);
            } else if (linkUrl.contains('challenges')) {
              MainTabShellScope.goToChallenges(context);
            } else if (linkUrl.contains('membership')) {
              context.push(AppRoutes.membershipPlan);
            } else if (linkUrl.contains('invite')) {
              context.push(AppRoutes.inviteFriends);
            } else {
              MainTabShellScope.goToChallenges(context);
            }
          } else {
            MainTabShellScope.goToChallenges(context);
          }
        }

        if (title.toUpperCase().contains('ONLY YOUR TALENT WINS')) {
          return _HeroMainSlide(
            imageUrl: imageUrl.isNotEmpty ? imageUrl : null,
            title: title.isNotEmpty ? title : null,
            onJoin: handleBannerTap,
          );
        }

        return _HeroSecondarySlide(
          imageUrl: imageUrl,
          title: title,
          subtitle: subtitle,
          cta: cta,
          onTap: handleBannerTap,
        );
      }).toList();
    } else {
      slides = <Widget>[
        _HeroMainSlide(
          onJoin: () => MainTabShellScope.goToChallenges(context),
        ),
        _HeroSecondarySlide(
          imageUrl:
              'https://images.unsplash.com/photo-1699730185428-d11054059c7f?w=900&h=700&q=80&auto=format&fit=crop',
          title: 'Invite friends, earn coins',
          subtitle: 'Get bonus wallet coins for every signup',
          cta: 'Invite Now',
          onTap: () => context.push(AppRoutes.inviteFriends),
        ),
      ];
    }

    return SizedBox(
      height: 190,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: [
          PageView(
            controller: controller,
            onPageChanged: onPageChanged,
            children: slides,
          ),
          if (slides.length > 1)
            Positioned(
              bottom: 10,
              child: ValueListenableBuilder<int>(
                valueListenable: indexListenable,
                builder: (context, index, _) {
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: List.generate(slides.length, (i) {
                      final active = i == index;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        width: active ? 18 : 6,
                        height: 6,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: active
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(active ? 4 : 3),
                        ),
                      );
                    }),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _HeroMainSlide extends StatelessWidget {
  const _HeroMainSlide({
    this.imageUrl,
    this.title,
    required this.onJoin,
  });

  final String? imageUrl;
  final String? title;
  final VoidCallback onJoin;

  @override
  Widget build(BuildContext context) {
    final bannerImg = (imageUrl != null && imageUrl!.isNotEmpty)
        ? imageUrl!
        : 'https://images.unsplash.com/photo-1752650143719-e1a1d94a02b9?w=700&h=800&q=80&auto=format&fit=crop';

    final bannerTitle = (title != null && title!.isNotEmpty)
        ? title!
        : 'ONLY YOUR\nTALENT WINS!';

    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment(-0.5, -1),
          end: Alignment(0.5, 1),
          colors: [Color(0xFF1B0E3E), Color(0xFF2A1560), Color(0xFF170B33)],
          stops: [0, 0.55, 1],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            right: 0,
            bottom: 0,
            width: MediaQuery.sizeOf(context).width * 0.6,
            height: 190,
            child: ShaderMask(
              shaderCallback: (rect) => const LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [Colors.transparent, Colors.black],
                stops: [0, 0.2],
              ).createShader(rect),
              blendMode: BlendMode.dstIn,
              child: NetworkImageWidget(
                url: bannerImg,
                alignment: const Alignment(0, -0.76),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 0),
            child: SizedBox(
              width: MediaQuery.sizeOf(context).width * 0.82,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'NO CELEBRITIES.\nNO FOLLOWER ADVANTAGE.',
                    style: AppTypography.body(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white.withValues(alpha: 0.92),
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    bannerTitle,
                    style: const TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFFFFC24D),
                      height: 1.16,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      GestureDetector(
                        onTap: onJoin,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(18),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x40000000),
                                blurRadius: 14,
                                offset: Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'JOIN CHALLENGE',
                                style: AppTypography.display(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: const Color(0xFF1B0E3E),
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(
                                Icons.arrow_forward,
                                size: 10,
                                color: Color(0xFF1B0E3E),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      GestureDetector(
                        onTap: () => context.push(AppRoutes.membershipPlan),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFFFFC24D), Color(0xFFFF9F1C)],
                            ),
                            borderRadius: BorderRadius.circular(18),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x4DFF9F1C),
                                blurRadius: 14,
                                offset: Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.workspace_premium, size: 10, color: Color(0xFF2A1600)),
                              const SizedBox(width: 4),
                              Text(
                                'PREMIUM MEMBERSHIP',
                                style: AppTypography.display(
                                  fontSize: 9.8,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF2A1600),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroSecondarySlide extends StatelessWidget {
  const _HeroSecondarySlide({
    required this.imageUrl,
    required this.title,
    required this.subtitle,
    required this.cta,
    this.onTap,
  });

  final String imageUrl;
  final String title;
  final String subtitle;
  final String cta;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        NetworkImageWidget(url: imageUrl),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                const Color(0x26140A28),
                const Color(0x0D140A28),
                const Color(0xD10C061A),
              ],
              stops: const [0, 0.35, 1],
            ),
          ),
        ),
        Positioned(
          left: 24,
          right: 24,
          bottom: 52,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: AppTypography.display(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                subtitle,
                style: AppTypography.body(
                  fontSize: 13.5,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              ),
              const SizedBox(height: 16),
              GestureDetector(
                onTap: onTap ?? () => context.push(AppRoutes.membershipPlan),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  decoration: BoxDecoration(
                    gradient: AppGradients.button,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Text(
                    cta,
                    style: AppTypography.display(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Maps an Active challenge into the home horizontal promo card shape.
Map<String, dynamic> _activeChallengeToMegaPromo(Map<String, dynamic> c) {
  final id = (c['id'] ?? '').toString().trim();
  final prize = (c['prize'] ?? c['prizePoolLabel'] ?? '')
      .toString()
      .trim()
      .replaceAll(r'$', '₹');
  final timeLeft =
      (c['timeLeft'] ?? c['daysLeftLabel'] ?? 'Active').toString().trim();
  final daysRaw = c['daysLeft'];
  String countdown;
  if (daysRaw is num) {
    countdown = daysRaw.toInt().toString();
  } else {
    final match = RegExp(r'(\d+)').firstMatch(timeLeft);
    countdown = match?.group(1) ?? '0';
  }

  return {
    'tag': 'ACTIVE',
    'countdown': countdown,
    'title': (c['title'] ?? '').toString(),
    'subtitle': prize.isNotEmpty
        ? (prize.toLowerCase().contains('prize') ? prize : '$prize Prize Pool')
        : timeLeft,
    'ctaLabel': 'Join Now',
    'imageUrl': (c['imageUrl'] ?? c['bannerUrl'] ?? '').toString(),
    'challengeId': id,
    'linkUrl': id.isNotEmpty ? '${AppRoutes.challengeDetail}?id=$id' : '',
    'id': id,
  };
}

/// Home horizontal promo under Trending Reels = Active challenges only.
void _openMegaPromoBanner(BuildContext context, Map<String, dynamic> banner) {
  final challengeId = (banner['challengeId'] ?? banner['id'] ?? '')
      .toString()
      .trim();
  if (challengeId.isNotEmpty) {
    context.push('${AppRoutes.challengeDetail}?id=$challengeId');
    return;
  }
  MainTabShellScope.goToChallenges(context);
}

/// Home quick-strip destinations — keep labels + routes in one place.
Future<void> _openHomeQuickAction(
  BuildContext context,
  Map<String, dynamic> action,
) async {
  final label = (action['label'] as String? ?? '').trim().toLowerCase();
  final href = (action['href'] as String? ?? '').trim();

  void push(String route) => context.push(route);
  void go(String route) => context.go(route);

  switch (label) {
    case 'upload video':
      push(AppRoutes.studioStart);
      return;
    case 'active challenges':
      MainTabShellScope.goToChallenges(context);
      return;
    case 'winners':
      push(AppRoutes.winners);
      return;
    case 'rewards':
      context.read<RewardsCubit>().loadRewards();
      await context.push(AppRoutes.rewards);
      if (!context.mounted) return;
      context.read<HomeCubit>().loadHomeDashboard(forceRefresh: true);
      return;
    case 'invite friends':
      push(AppRoutes.inviteFriends);
      return;
    case 'leaderboard':
    case 'leader board':
      push(AppRoutes.leaderboard);
      return;
    case 'music library':
      push(AppRoutes.musicLibrary);
      return;
    case 'trending videos':
      push(AppRoutes.trendingVideos);
      return;
    case 'daily bonus':
      push(AppRoutes.dailyBonus);
      return;
    case 'my badges':
      push(AppRoutes.achievements);
      return;
    case 'view more':
      // Explore more via challenge categories.
      push(AppRoutes.categories);
      return;
  }

  // Href fallback for API-driven / future actions.
  if (href.contains('submit-entry')) {
    push(AppRoutes.submitEntry);
  } else if (href.contains('challenges')) {
    MainTabShellScope.goToChallenges(context);
  } else if (href.startsWith('/') && href != '#') {
    push(href);
  }
}

class _QuickStripCard extends StatelessWidget {
  const _QuickStripCard({required this.actions});

  final List<Map<String, dynamic>> actions;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(
            color: Color(0x145E2EAA),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: actions.map((action) {
            final tint = action['tint'] as String;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: GestureDetector(
                onTap: () => _openHomeQuickAction(context, action),
                child: SizedBox(
                  width: 60,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: _tintGradient(tint),
                          color: tint == 'viewmore' ? const Color(0x1FE01D5C) : null,
                          boxShadow: tint == 'viewmore'
                              ? null
                              : [
                                  BoxShadow(
                                    color: _tintShadow(tint),
                                    blurRadius: 12,
                                    offset: const Offset(0, 5),
                                  ),
                                ],
                        ),
                        child: Icon(
                          _iconForAction(action['icon'] as String),
                          size: 22.0,
                          color: tint == 'viewmore' ? const Color(0xFFE01D5C) : Colors.white,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        action['label'] as String,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.body(
                          fontSize: 10,
                          fontWeight: tint == 'viewmore' ? FontWeight.w800 : FontWeight.w700,
                          color: tint == 'viewmore' ? const Color(0xFFE01D5C) : const Color(0xFF1E1633),
                          height: 1.18,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  LinearGradient? _tintGradient(String tint) {
    switch (tint) {
      case 'red':
        return const LinearGradient(colors: [Color(0xFFFF5C77), Color(0xFFFF3D77)]);
      case 'purple':
        return const LinearGradient(colors: [Color(0xFF8B3DFF), Color(0xFF6A2CE0)]);
      case 'orange':
        return const LinearGradient(colors: [Color(0xFFFFA53C), Color(0xFFFF7A1C)]);
      case 'green':
        return const LinearGradient(colors: [Color(0xFF3CD98A), Color(0xFF1FAE6A)]);
      case 'blue':
        return const LinearGradient(colors: [Color(0xFF4C6CF7), Color(0xFF3450D6)]);
      case 'cyan':
        return const LinearGradient(colors: [Color(0xFF3DD6E0), Color(0xFF22AEC2)]);
      default:
        return null;
    }
  }

  Color _tintShadow(String tint) {
    switch (tint) {
      case 'red':
        return const Color(0x4DFF3D77);
      case 'purple':
        return const Color(0x4D8B3DFF);
      case 'orange':
        return const Color(0x4DFF8A3D);
      case 'green':
        return const Color(0x4D3CD98A);
      case 'blue':
        return const Color(0x4D4C6CF7);
      case 'cyan':
        return const Color(0x4D3DD6E0);
      default:
        return const Color(0x476E687F);
    }
  }

  IconData _iconForAction(String icon) {
    switch (icon) {
      case 'upload':
        return Icons.file_upload_rounded;
      case 'flame':
        return Icons.water_drop_rounded;
      case 'medal':
        return Icons.workspace_premium_rounded;
      case 'gift':
        return Icons.card_giftcard_rounded;
      case 'invite':
        return Icons.person_add_rounded;
      case 'chart':
        return Icons.leaderboard_rounded;
      case 'music':
        return Icons.music_note_rounded;
      case 'video':
        return Icons.videocam_rounded;
      case 'calendar':
        return Icons.calendar_today_rounded;
      case 'shield':
        return Icons.shield_rounded;
      case 'chevronRight':
        return Icons.chevron_right_rounded;
      default:
        return Icons.circle_rounded;
    }
  }
}

class _ActiveChallengesCard extends StatelessWidget {
  const _ActiveChallengesCard({required this.challenges});

  final List<Map<String, dynamic>> challenges;

  @override
  Widget build(BuildContext context) {
    if (challenges.isEmpty) {
      return const SizedBox.shrink();
    }

    return Container(
      margin: const EdgeInsets.only(top: 18),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFECE8F5), width: 1.2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1215083C),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Text('🔥', style: TextStyle(fontSize: 16)),
                  SizedBox(width: 6),
                  Text(
                    'Active Challenges',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1B132C),
                    ),
                  ),
                ],
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => MainTabShellScope.goToChallenges(context),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                  child: Row(
                    children: [
                      Text(
                        'View All',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF7420E8),
                        ),
                      ),
                      SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: Color(0xFF7420E8),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _MiniChallengeCard(challenge: challenges[0]),
              ),
              const SizedBox(width: 10),
              if (challenges.length > 1)
                Expanded(
                  child: _MiniChallengeCard(challenge: challenges[1]),
                )
              else
                const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniChallengeCard extends StatelessWidget {
  const _MiniChallengeCard({required this.challenge});

  final Map<String, dynamic> challenge;

  @override
  Widget build(BuildContext context) {
    final rawPrize = (challenge['prize'] as String?)?.trim() ?? '';
    final prizeText = rawPrize.isNotEmpty
        ? (rawPrize.toLowerCase().startsWith('win')
            ? rawPrize
            : 'Win $rawPrize')
        : '';
    final timeLeft = (challenge['timeLeft'] ?? challenge['daysLeftLabel'] ?? 'Active').toString();
    final category = (challenge['category'] as String?) ??
        (challenge['categoryName'] as String?) ??
        '';
    var imageUrl = MediaUrlUtils.resolve(
      (challenge['imageUrl'] ?? challenge['bannerUrl'] ?? '').toString(),
    );
    if (imageUrl.isEmpty) {
      final c = category.toLowerCase();
      if (c.contains('sing') || c.contains('vocal') || c.contains('music')) {
        imageUrl =
            'https://images.unsplash.com/photo-1516450360452-9312f5e86fc7?w=700&h=440&q=80&fit=crop';
      } else if (c.contains('dance')) {
        imageUrl =
            'https://images.unsplash.com/photo-1547153760-18fc86324498?w=700&h=440&q=80&fit=crop';
      } else if (c.contains('comedy') || c.contains('standup')) {
        imageUrl =
            'https://images.unsplash.com/photo-1585699324551-f6c309eedeca?w=700&h=440&q=80&fit=crop';
      } else if (c.contains('fit') || c.contains('sport') || c.contains('workout')) {
        imageUrl =
            'https://images.unsplash.com/photo-1517838277536-f5f99be501cd?w=700&h=440&q=80&fit=crop';
      } else {
        imageUrl =
            'https://images.unsplash.com/photo-1514525253161-7a46d19cd819?w=700&h=440&q=80&fit=crop';
      }
    }

    void openChallenge() {
      final id = challenge['id'];
      if (id != null && id.toString().isNotEmpty) {
        context.push('/challenge-detail?id=$id');
      } else {
        MainTabShellScope.goToChallenges(context);
      }
    }

    return GestureDetector(
      onTap: openChallenge,
      child: Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFECE8F5), width: 1.0),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1015083C),
            blurRadius: 14,
            offset: Offset(0, 5),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 1 / 0.88,
            child: Stack(
              fit: StackFit.expand,
              children: [
                NetworkImageWidget(url: imageUrl),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  challenge['title'] as String? ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF1B132C),
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  timeLeft,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF716B8A),
                    height: 1.15,
                  ),
                ),
                if (prizeText.isNotEmpty) ...[
                  const SizedBox(height: 7),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3.5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE8F8F0),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.emoji_events_rounded,
                          size: 11.5,
                          color: Color(0xFFFFB800),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            prizeText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF00A859),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Container(
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFFF2A6D), Color(0xFF9E00FF)],
                    ),
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFFF2A6D).withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: const Text(
                    'JOIN NOW →',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 10.5,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      ),
    );
  }
}

String _reelCountLabel(
  Map<String, dynamic> reel, {
  required List<String> labelKeys,
  required List<String> countKeys,
}) {
  // Prefer numeric count keys so live ReelsCubit bumps aren't masked by a
  // stale formatted label (e.g. comments: "12" while commentsCount is 13).
  final fromCounts = TrendingVideoItem.extractCountFromMap(
    reel,
    countKeys: countKeys,
    labelKeys: const [],
  );
  var fromLabels = 0;
  for (final key in labelKeys) {
    final raw = reel[key];
    if (raw == null) continue;
    final n = TrendingVideoItem.parseCount(raw);
    if (n > fromLabels) fromLabels = n;
  }
  final best = fromCounts > fromLabels ? fromCounts : fromLabels;
  return TrendingVideoItem.formatCount(best);
}

class _ReelGrid extends StatelessWidget {
  const _ReelGrid({required this.reels});

  final List<Map<String, dynamic>> reels;

  static Widget buildSliver(List<Map<String, dynamic>> reels) {
    if (reels.isEmpty) {
      return SliverToBoxAdapter(child: _emptyWidget());
    }
    return SliverGrid(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 3 / 4,
      ),
      delegate: SliverChildBuilderDelegate(
        (context, index) => RepaintBoundary(child: _buildItem(context, reels[index])),
        childCount: reels.length,
      ),
    );
  }

  static Widget _emptyWidget() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      decoration: BoxDecoration(
        color: const Color(0xFFF9F8FC),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFECE8F5), width: 1.2),
      ),
      child: const Column(
        children: [
          Icon(Icons.movie_filter_outlined, size: 36, color: Color(0xFF8B849C)),
          SizedBox(height: 8),
          Text(
            'No trending videos available right now.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFF8B849C),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (reels.isEmpty) {
      return _emptyWidget();
    }

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 3 / 4,
      ),
      itemCount: reels.length,
      itemBuilder: (context, index) => RepaintBoundary(
        child: _buildItem(context, reels[index]),
      ),
    );
  }

  static Widget _buildItem(BuildContext context, Map<String, dynamic> reel) {
        final categoryTint = {
          'Dance': const Color(0xFFE01D5C),
          'Comedy': const Color(0xFF3450D6),
          'Fitness': const Color(0xFF1FAE6A),
          'Singing': AppColors.pink,
          'Magic': const Color(0xFF7420E8),
          'Art': const Color(0xFFE8631F),
        }[reel['category'] as String?] ?? AppColors.purple;

        return GestureDetector(
          onTap: () {
            final reelId =
                (reel['id']?.toString() ?? reel['_id']?.toString() ?? '').trim();
            if (reelId.isEmpty) return;
            // Seed ReelsCubit so like/comment totals can flow back to Home.
            context.read<ReelsCubit>().syncVideos([reel]);
            context.push('${AppRoutes.reelsFeed}?id=$reelId', extra: reel);
          },
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x3815083C),
                  blurRadius: 20,
                  offset: Offset(0, 10),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                AppFilterUtils.wrap(
                  filterId: ReelHelpers.resolveFilter(
                    filterId: reel['filterId']?.toString(),
                    beautyOn: reel['beautyOn'] == true,
                    beautyIntensity: (reel['beautyIntensity'] as num?)?.toDouble(),
                    description: (reel['description'] ?? reel['caption'])?.toString(),
                    videoId: reel['id']?.toString(),
                    videoUrl: reel['videoUrl']?.toString(),
                  )?.filterId ?? reel['filterId']?.toString(),
                  beautyOn: reel['beautyOn'] == true,
                  beautyIntensity: (reel['beautyIntensity'] as num?)?.toDouble() ?? 0,
                  child: NetworkImageWidget(url: reel['imageUrl'] as String? ?? ''),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x0A140A28),
                        Color(0x80140A28),
                        Color(0xF50A0516),
                      ],
                      stops: const [0.28, 0.58, 1],
                    ),
                  ),
                ),
                Positioned(
                  top: 7,
                  left: 7,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: categoryTint,
                      borderRadius: BorderRadius.circular(999),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x4D000000),
                          blurRadius: 8,
                          offset: Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Text(
                      (reel['category'] as String? ?? '').toUpperCase(),
                      style: AppTypography.body(
                        fontSize: 7.8,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 10,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.play_arrow, size: 13, color: Colors.white),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              _reelCountLabel(
                                reel,
                                labelKeys: const ['views', 'viewsLabel'],
                                countKeys: const ['viewsCount', 'viewCount'],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.body(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          const Icon(Icons.favorite_border_rounded, size: 11, color: Colors.white),
                          const SizedBox(width: 2),
                          Flexible(
                            child: Text(
                              _reelCountLabel(
                                reel,
                                labelKeys: const ['likes', 'likesLabel'],
                                countKeys: const ['likesCount', 'likeCount'],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.body(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          const SizedBox(width: 7),
                          const Icon(Icons.chat_bubble_outline_rounded, size: 10.5, color: Colors.white),
                          const SizedBox(width: 2),
                          Flexible(
                            child: Text(
                              _reelCountLabel(
                                reel,
                                labelKeys: const ['comments', 'commentsLabel'],
                                countKeys: const ['commentsCount', 'commentCount'],
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.body(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 10,
                            backgroundImage: (reel['avatarUrl'] as String?)?.isNotEmpty == true
                                ? NetworkImage(reel['avatarUrl'] as String)
                                : null,
                            child: (reel['avatarUrl'] as String?)?.isNotEmpty == true
                                ? null
                                : const Icon(Icons.person, size: 12),
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              reel['handle'] as String? ?? reel['creator'] as String? ?? '',
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.body(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          if (reel['verified'] == true)
                            const Icon(Icons.verified, size: 12, color: Colors.white),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
  }
}

class _MegaPromoScroll extends StatelessWidget {
  const _MegaPromoScroll({required this.banners});

  final List<Map<String, dynamic>> banners;

  @override
  Widget build(BuildContext context) {
    if (banners.isEmpty) {
      return const SizedBox.shrink();
    }

    return SizedBox(
      height: 210,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        itemCount: banners.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (context, index) {
          final banner = banners[index];
          return GestureDetector(
            onTap: () => _openMegaPromoBanner(context, banner),
            child: Container(
            width: 286,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Colors.white, Color(0xFFFFF7E8)],
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Color(0x2EFFB000)),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x24FF8C00),
                  blurRadius: 26,
                  offset: Offset(0, 12),
                ),
              ],
            ),
            child: Stack(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFFFFC933), Color(0xFFFF9500)],
                        ),
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x52FF9500),
                            blurRadius: 14,
                            offset: Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.emoji_events, size: 13, color: Color(0xFF3A1E00)),
                          SizedBox(width: 5),
                          Text(
                            (banner['tag'] as String? ?? 'FEATURED').toUpperCase(),
                            style: AppTypography.display(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF3A1E00),
                              letterSpacing: 0.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                banner['title'] as String? ?? '',
                                style: AppTypography.display(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w900,
                                  color: Color(0xFF170B33),
                                  height: 1.2,
                                ),
                              ),
                              Text(
                                banner['subtitle'] as String? ?? '',
                                style: AppTypography.body(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSoft,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Container(
                                height: 34,
                                padding: const EdgeInsets.symmetric(horizontal: 20),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                    colors: [Color(0xFFFFC933), Color(0xFFFF9500)],
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x4DFF9500),
                                      blurRadius: 16,
                                      offset: Offset(0, 8),
                                    ),
                                  ],
                                ),
                                child: Text(
                                  (banner['ctaLabel'] as String? ?? 'Join Now').toUpperCase(),
                                  style: AppTypography.display(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF3A1E00),
                                    letterSpacing: 0.3,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        NetworkImageWidget(
                          url: banner['imageUrl'] as String? ?? '',
                          width: 92,
                          height: 118,
                          fit: BoxFit.contain,
                        ),
                      ],
                    ),
                  ],
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white,
                      border: Border.all(width: 2, color: AppColors.purple),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x2E5E2EAA),
                          blurRadius: 14,
                          offset: Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          banner['countdown'] as String? ?? '0',
                          style: AppTypography.display(
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF170B33),
                            height: 1,
                          ),
                        ),
                        Text(
                          'DAYS LEFT',
                          style: AppTypography.body(
                            fontSize: 6.2,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF716B8A),
                            letterSpacing: 0.2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
      ),
    );
  }
}

class _DownloadBanner extends StatefulWidget {
  const _DownloadBanner();

  static const String adVideoAsset = 'assets/videos/ad_promo.mp4';

  @override
  State<_DownloadBanner> createState() => _DownloadBannerState();
}

class _DownloadBannerState extends State<_DownloadBanner> {
  VideoPlayerController? _controller;
  bool _ready = false;
  bool _failed = false;
  bool _isPlaying = false;

  Future<void> _onDownloadNow() async {
    // User is already inside the app — drive them to Challenges to join & win.
    if (!mounted) return;
    MainTabShellScope.goToChallenges(context);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_initAdVideo());
  }

  Future<void> _initAdVideo() async {
    final controller = VideoPlayerController.asset(
      _DownloadBanner.adVideoAsset,
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    _controller = controller;
    controller.addListener(_onVideoTick);
    try {
      await controller.initialize();
      if (!mounted || _controller != controller) {
        await controller.dispose();
        return;
      }
      await controller.setLooping(true);
      await controller.setVolume(0);
      await controller.play();
      if (!mounted || _controller != controller) return;
      setState(() {
        _ready = controller.value.isInitialized;
        _failed = !controller.value.isInitialized;
        _isPlaying = controller.value.isPlaying;
      });
    } catch (e, st) {
      debugPrint('Download Ad video failed: $e\n$st');
      controller.removeListener(_onVideoTick);
      await controller.dispose();
      if (_controller == controller) _controller = null;
      if (mounted) {
        setState(() {
          _ready = false;
          _failed = true;
        });
      }
    }
  }

  void _onVideoTick() {
    if (!mounted) return;
    final nowPlaying = _controller?.value.isPlaying ?? false;
    if (nowPlaying != _isPlaying) {
      setState(() => _isPlaying = nowPlaying);
    }
  }

  Future<void> _togglePlay() async {
    final c = _controller;
    if (c == null || !_ready) return;
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      await c.play();
    }
  }

  @override
  void dispose() {
    final c = _controller;
    _controller = null;
    c?.removeListener(_onVideoTick);
    unawaited(c?.dispose() ?? Future<void>.value());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final playing = _isPlaying;

    return Container(
      margin: const EdgeInsets.fromLTRB(22, 10, 22, 20),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF150A30), Color(0xFF1F1049)],
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x59000000),
                      blurRadius: 14,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.asset(
                  'assets/logo1.png',
                  width: 40,
                  height: 40,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ARTABLE STUDIO',
                      style: AppTypography.display(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: 0.2,
                      ),
                    ),
                    Text(
                      'By Artable Studio Pvt. Ltd.',
                      style: AppTypography.body(
                        fontSize: 9.5,
                        color: Colors.white.withValues(alpha: 0.65),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFC24D),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  'Ad',
                  style: AppTypography.body(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF2A1608),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          GestureDetector(
            onTap: _togglePlay,
            child: AspectRatio(
              aspectRatio: _ready && _controller != null
                  ? _controller!.value.aspectRatio.clamp(0.75, 2.2)
                  : 16 / 9,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (_ready && _controller != null)
                      FittedBox(
                        fit: BoxFit.cover,
                        child: SizedBox(
                          width: _controller!.value.size.width,
                          height: _controller!.value.size.height,
                          child: RepaintBoundary(child: VideoPlayer(_controller!)),
                        ),
                      )
                    else if (_failed)
                      const ColoredBox(
                        color: Color(0xFF2A1A4A),
                        child: Center(
                          child: Icon(
                            Icons.videocam_off_rounded,
                            color: Colors.white54,
                            size: 36,
                          ),
                        ),
                      )
                    else
                      const ColoredBox(
                        color: Color(0xFF2A1A4A),
                        child: Center(
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Colors.white70,
                            ),
                          ),
                        ),
                      ),
                    if (_ready && !playing)
                      Container(
                        color: Colors.black45,
                        alignment: Alignment.center,
                        child: const Icon(
                          Icons.play_circle_fill_rounded,
                          color: Colors.white,
                          size: 52,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'DOWNLOAD & WIN EXCITING PRIZES',
            style: AppTypography.display(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: const Color(0xFFFFC24D),
              height: 1.2,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Play. Participate. Win big rewards on Artable.',
            style: AppTypography.body(
              fontSize: 12.5,
              color: Colors.white.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(height: 14),
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: _onDownloadNow,
              borderRadius: BorderRadius.circular(24),
              child: Ink(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                decoration: BoxDecoration(
                  gradient: AppGradients.button,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Text(
                  'DOWNLOAD NOW',
                  style: AppTypography.display(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
