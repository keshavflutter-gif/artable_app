import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import 'package:artable_app/app/theme/app_gradients.dart';
import 'package:artable_app/features/auth/presentation/bloc/auth_cubit.dart';
import 'package:artable_app/features/reels/presentation/bloc/reels_cubit.dart';
import 'package:artable_app/features/trending/data/models/trending_videos_response.dart';
import 'package:artable_app/features/trending/data/repositories/videos_repository.dart';
import 'package:artable_app/features/trending/presentation/bloc/trending_videos_cubit.dart';
import 'package:artable_app/features/home/presentation/bloc/home_cubit.dart';
import 'package:artable_app/app/routes/app_routes.dart';
import 'package:artable_app/core/utils/reel_helpers.dart';
import 'package:artable_app/core/widgets/app_image.dart';
import 'package:artable_app/core/widgets/app_network_image.dart';
import 'package:artable_app/features/reels/presentation/widgets/creator_info_row.dart';
import 'package:artable_app/features/reels/presentation/widgets/feed_banner_ad.dart';
import 'package:artable_app/features/reels/presentation/widgets/feed_native_ad.dart';
import 'package:artable_app/features/reels/presentation/widgets/talent_rating_slider.dart';
import 'package:artable_app/features/studio/data/services/studio_music_playback_service.dart';
import 'package:artable_app/features/reels/data/services/reel_bgm_playback_service.dart';
import 'package:artable_app/core/utils/video_share_helper.dart';
import 'package:artable_app/core/utils/video_cache_manager.dart';
import 'package:artable_app/core/utils/media_url_utils.dart';
import 'package:artable_app/core/utils/app_filter_utils.dart';
import 'package:artable_app/data/datasources/music_api_service.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

class ReelsFeedScreen extends StatefulWidget {
  const ReelsFeedScreen({super.key, this.initialReelId, this.initialReelData});

  final String? initialReelId;
  final Map<String, dynamic>? initialReelData;

  @override
  State<ReelsFeedScreen> createState() => _ReelsFeedScreenState();
}

class _ReelsFeedScreenState extends State<ReelsFeedScreen>
    with WidgetsBindingObserver {
  late final PageController _pageController;
  int _currentPage = 0;
  String? _ratingReelId;
  bool _ratingSuccess = false;
  double _ratingValue = 5;
  double _playbackSpeed = 1.0;
  final Set<String> _pausedReelIds = {};
  final Set<String> _fetchedDetailIds = {};
  bool _appInBackground = false;
  /// True while a pushed route / sheet covers the feed — keeps video muted+BGM off.
  bool _routeCovered = false;
  Timer? _precacheDelayTimer;
  Timer? _viewRecordTimer;
  Timer? _pageSettleTimer;
  final ValueNotifier<_ReelSeekInfo?> _seekController =
      ValueNotifier<_ReelSeekInfo?>(null);

  bool _hasScrolledToInitial = false;

  List<_FeedItem> _getItems(BuildContext context, {bool listen = true}) {
    final trendingCubit = listen
        ? context.watch<TrendingVideosCubit>()
        : context.read<TrendingVideosCubit>();
    final apiTrendingVideos = trendingCubit.videos;

    final homeCubit = listen
        ? context.watch<HomeCubit>()
        : context.read<HomeCubit>();
    final homeTrendingReels = homeCubit.trendingReels;

    final reelsCubit = listen
        ? context.watch<ReelsCubit>()
        : context.read<ReelsCubit>();

    // Prime members don't see ads between reels.
    final isAdFree = listen
        ? context.select<AuthCubit, bool>((auth) => auth.state.isAdFree)
        : context.read<AuthCubit>().state.isAdFree;

    final Set<String> seenIds = {};
    final List<Map<String, dynamic>> rawList = [];

    bool isReelLive(Map<String, dynamic> r) {
      final status = r['status']?.toString().trim().toLowerCase();
      if (status != null && (status == 'draft' || status.contains('draft'))) {
        return false;
      }
      if (r['canContinueDraft'] == true ||
          r['isDraft'] == true ||
          r['draft'] == true ||
          r['type']?.toString().trim().toLowerCase() == 'draft') {
        return false;
      }
      final statusLabel = r['statusLabel']?.toString().trim().toLowerCase();
      if (statusLabel != null && (statusLabel == 'draft' || statusLabel.contains('draft'))) {
        return false;
      }
      final badgeLabel = (r['statusBadge'] is Map ? r['statusBadge']['label'] : null)?.toString().trim().toLowerCase();
      if (badgeLabel != null && (badgeLabel == 'draft' || badgeLabel.contains('draft'))) {
        return false;
      }

      if (status == 'rejected' ||
          status == 'deleted' ||
          status == 'inactive' ||
          status == 'under_review' ||
          status == 'pending_review' ||
          status == 'archived') {
        return false;
      }

      if (r['isLive'] == true || r['is_live'] == true) {
        return true;
      }
      if (status == 'live' || status == 'approved' || status == 'published' || status == 'active') {
        return true;
      }

      final vUrl = r['videoUrl']?.toString() ?? '';
      final hasClips = r['mergedClipPaths'] is List && (r['mergedClipPaths'] as List).isNotEmpty;
      if (vUrl.isEmpty && !hasClips) {
        return false;
      }

      return true;
    }

    void hydrateClips(Map<String, dynamic> r) {
      if (r['mergedClipPaths'] is List &&
          (r['mergedClipPaths'] as List).length > 1) {
        return;
      }
      final id = r['id']?.toString() ?? r['_id']?.toString() ?? '';
      final descClips = ReelHelpers.parseDescriptionClips(
        r['description']?.toString() ?? r['caption']?.toString(),
      ).clips;
      // Only resolve clip playlists by video id — never by videoUrl (cross-leak).
      final cached = descClips ??
          (id.isNotEmpty ? ReelHelpers.getCachedMergedClips(id) : null);
      if (cached != null && cached.length > 1) {
        r['mergedClipPaths'] = cached;
      }
    }

    void addReels(List<Map<String, dynamic>> list, {bool requireLive = true}) {
      for (final r in list) {
        if (requireLive && !isReelLive(r)) continue;
        final id = r['id']?.toString() ?? r['_id']?.toString() ?? '';
        hydrateClips(r);
        if (id.isNotEmpty && !seenIds.contains(id)) {
          seenIds.add(id);
          rawList.add(Map<String, dynamic>.from(r));
        }
      }
    }

    // Always pin the opened reel first — even if not "live" — so tapping one
    // video never lands on an unrelated feed item at page 0.
    final targetId = widget.initialReelId?.trim() ?? '';
    final opened = widget.initialReelData;
    if (opened != null && opened.isNotEmpty) {
      addReels([opened], requireLive: false);
    }
    if (trendingCubit.hero != null) {
      addReels([trendingCubit.hero!.toUiMap()]);
    }
    if (apiTrendingVideos.isNotEmpty) {
      addReels(apiTrendingVideos.map((v) => v.toUiMap()).toList());
    }
    if (homeTrendingReels.isNotEmpty) {
      addReels(homeTrendingReels);
    }
    if (reelsCubit.videos.isNotEmpty) {
      addReels(reelsCubit.videos);
    }

    if (targetId.isNotEmpty) {
      final existingIndex = rawList.indexWhere(
        (r) =>
            r['id']?.toString() == targetId ||
            r['_id']?.toString() == targetId,
      );
      if (existingIndex > 0) {
        final targetItem = rawList.removeAt(existingIndex);
        rawList.insert(0, targetItem);
      } else if (existingIndex == -1) {
        final fromCubit = reelsCubit.getVideo(targetId);
        if (fromCubit != null) {
          rawList.insert(0, Map<String, dynamic>.from(fromCubit));
          seenIds.add(targetId);
        } else {
          final singleItem = trendingCubit.getVideoById(targetId);
          if (singleItem != null) {
            rawList.insert(0, singleItem.toUiMap());
            seenIds.add(targetId);
          } else if (opened != null && opened.isNotEmpty) {
            final stub = Map<String, dynamic>.from(opened);
            stub['id'] = stub['id'] ?? targetId;
            rawList.insert(0, stub);
            seenIds.add(targetId);
          }
          // Never insert an empty {id}-only stub — it opens a dead player and
          // can race/crash the native VideoPlayer during init/dispose.
        }
      }
    }

    final cards = <_FeedItem>[];
    var sinceAd = 0;
    var nextNative = true;
    for (final reel in rawList) {
      cards.add(_FeedItem.reel(reel));
      sinceAd++;
      if (!isAdFree && sinceAd == 3) {
        cards.add(
          nextNative ? const _FeedItem.nativeAd() : const _FeedItem.bannerAd(),
        );
        nextNative = !nextNative;
        sinceAd = 0;
      }
    }
    return cards;
  }

  void _fetchCommentsForPage(int page) {
    final items = _getItems(context, listen: false);
    if (page >= 0 && page < items.length) {
      final item = items[page];
      if (!item.isAd && item.reel != null) {
        final rId = item.reel!['id']?.toString() ?? item.reel!['_id']?.toString() ?? '';
        if (rId.isNotEmpty) {
          context.read<ReelsCubit>().fetchComments(rId);
        }
      }
    }
  }

  void _fetchDetailForPage(int page) {
    final items = _getItems(context, listen: false);
    if (page < 0 || page >= items.length) return;
    final item = items[page];
    if (item.isAd || item.reel == null) return;
    final rId = item.reel!['id']?.toString() ?? item.reel!['_id']?.toString() ?? '';
    if (rId.isEmpty || _fetchedDetailIds.contains(rId)) return;
    _fetchedDetailIds.add(rId);

    unawaited(() async {
      try {
        final authCubit = context.read<AuthCubit>();
        final reelsCubit = context.read<ReelsCubit>();
        final repo = VideosRepository(
          onTokensRefreshed: authCubit.applyRefreshedTokens,
          onSessionRefreshFailed: authCubit.handleSessionRefreshFailed,
        );
        final detail = await repo.getVideoById(
          rId,
          sessionToken: authCubit.sessionToken != 'design_preview'
              ? authCubit.sessionToken
              : null,
          refreshToken: authCubit.refreshToken != 'design_preview'
              ? authCubit.refreshToken
              : null,
        );
        if (detail != null && mounted) {
          reelsCubit.syncVideos([detail.toUiMap()], authoritative: true);
        }
      } catch (_) {}
    }());
  }

  /// Count a view after a short dwell so fast swipes don't inflate counts.
  void _scheduleViewForPage(int page) {
    _viewRecordTimer?.cancel();
    _viewRecordTimer = Timer(const Duration(milliseconds: 900), () {
      if (!mounted || _currentPage != page || _appInBackground || _routeCovered) {
        return;
      }
      final items = _getItems(context, listen: false);
      if (page < 0 || page >= items.length) return;
      final item = items[page];
      if (item.isAd || item.reel == null) return;
      final reel = item.reel!;
      final rId = reel['id']?.toString() ?? reel['_id']?.toString() ?? '';
      if (rId.isEmpty) return;
      unawaited(
        context.read<ReelsCubit>().recordView(rId, fallbackVideo: reel),
      );
    });
  }

  void _precacheUpcomingReels(int page, List<_FeedItem> items) {
    // Warm metadata + BGM quickly (lightweight), then delay video MP4 downloads
    // so the active reel never loses bandwidth and stalls mid-play.
    _precacheDelayTimer?.cancel();
    _precacheDelayTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      for (int offset = 1; offset <= 5; offset++) {
        final nextIdx = page + offset;
        if (nextIdx >= 0 && nextIdx < items.length) {
          final nextItem = items[nextIdx];
          if (!nextItem.isAd && nextItem.reel != null) {
            _fetchDetailForPage(nextIdx);
            final nextReel = nextItem.reel!;
            final mMeta = ReelHelpers.resolveMusic(
              musicUrl: nextReel['musicUrl']?.toString(),
              musicName:
                  (nextReel['musicName'] ?? nextReel['music'])?.toString(),
              description:
                  (nextReel['description'] ?? nextReel['caption'])
                      ?.toString(),
              videoId: nextReel['id']?.toString(),
              resolveAudioUrl: (name) =>
                  MusicApiService.resolveByName(name)?.audioUrl,
            );
            if (mMeta != null && mMeta.url.isNotEmpty) {
              unawaited(ReelBgmPlaybackService.precacheAudioUrl(mMeta.url));
            }
          }
        }
      }

      _precacheDelayTimer = Timer(const Duration(seconds: 3), () {
        if (!mounted) return;
        unawaited(() async {
          for (int offset = 1; offset <= 5; offset++) {
            if (!mounted) return;
            final nextIdx = page + offset;
            if (nextIdx >= 0 && nextIdx < items.length) {
              final nextItem = items[nextIdx];
              if (!nextItem.isAd && nextItem.reel != null) {
                final vUrl = nextItem.reel!['videoUrl']?.toString();
                if (vUrl != null && vUrl.isNotEmpty) {
                  await VideoCacheManager.precacheVideo(vUrl);
                }
              }
            }
          }
        }());
      });
    });
  }

  void _scrollToInitialIfNeeded(List<_FeedItem> items) {
    if (_hasScrolledToInitial) return;
    final targetId = widget.initialReelId?.trim();
    if (targetId == null || targetId.isEmpty) {
      _hasScrolledToInitial = true;
      _fetchCommentsForPage(_currentPage);
      _fetchDetailForPage(_currentPage);
      _scheduleViewForPage(_currentPage);
      _precacheUpcomingReels(_currentPage, items);
      return;
    }
    final found = items.indexWhere(
      (item) =>
          !item.isAd &&
          (item.reel?['id']?.toString() == targetId ||
           item.reel?['_id']?.toString() == targetId),
    );
    if (found != -1) {
      _hasScrolledToInitial = true;
      _fetchCommentsForPage(found);
      _fetchDetailForPage(found);
      _scheduleViewForPage(found);
      _precacheUpcomingReels(found, items);
      if (found != _currentPage) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _pageController.hasClients) {
            _pageController.jumpToPage(found);
            setState(() {
              _currentPage = found;
            });
          }
        });
      }
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(WakelockPlus.enable());
    unawaited(StudioMusicPlaybackService.releaseForVideoPlayback());
    if (MusicApiService.cachedTracks == null) {
      unawaited(MusicApiService.fetchTracks().then((_) {
        if (mounted) setState(() {});
      }));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final trendingCubit = context.read<TrendingVideosCubit>();
        if (!trendingCubit.hasLoaded && !trendingCubit.isLoading) {
          trendingCubit.loadTrendingVideos();
        }
        _fetchCommentsForPage(_currentPage);
        _fetchDetailForPage(_currentPage);
        _scheduleViewForPage(_currentPage);
        _precacheUpcomingReels(_currentPage, _getItems(context, listen: false));
      }
    });

    int initialIndex = 0;
    if (widget.initialReelId != null && widget.initialReelId!.trim().isNotEmpty) {
      final targetId = widget.initialReelId!.trim();
      final items = _getItems(context, listen: false);
      final found = items.indexWhere(
        (item) =>
            !item.isAd &&
            (item.reel?['id']?.toString() == targetId ||
             item.reel?['_id']?.toString() == targetId),
      );
      if (found != -1) {
        initialIndex = found;
      }
    }
    _currentPage = initialIndex;
    _pageController = PageController(initialPage: initialIndex);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _precacheDelayTimer?.cancel();
    _viewRecordTimer?.cancel();
    _pageSettleTimer?.cancel();
    _seekController.value = null;
    _seekController.dispose();
    _pageController.dispose();
    // Sync kill first so dispose cannot race a late sync restart.
    ReelBgmPlaybackService.killNow();
    unawaited(ReelBgmPlaybackService.stop());
    unawaited(WakelockPlus.disable());
    super.dispose();
  }

  void _exitFeed() {
    ReelBgmPlaybackService.killNow();
    unawaited(ReelBgmPlaybackService.stop());
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
      return;
    }
    // Notification / deep-link `go(reels)` leaves no stack — always escape to Home.
    context.go(AppRoutes.home);
  }

  void _coverFeedAudio() {
    _routeCovered = true;
    // Pause the live controller NOW — don't wait for forcePaused rebuild.
    try {
      _seekController.value?.pause();
    } catch (_) {}
    ReelBgmPlaybackService.silenceForNavigation();
    if (mounted) setState(() {});
  }

  void _uncoverFeedAudio() {
    ReelBgmPlaybackService.unlockNavigation();
    if (!mounted) return;
    setState(() => _routeCovered = false);
    // Resume video + BGM after forcePaused rebuild (seek alone was skipping music).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _routeCovered || _appInBackground) return;
      final items = _getItems(context, listen: false);
      final reelId = _currentReelIdFrom(items);
      if (reelId != null && _pausedReelIds.contains(reelId)) return;
      if (_ratingReelId != null) return;
      unawaited(_resumeCurrentReelPlayback(items));
    });
  }

  Future<void> _resumeCurrentReelPlayback(List<_FeedItem> items) async {
    final seek = _seekController.value;
    final reelId = _currentReelIdFrom(items);
    final reel = (_currentPage >= 0 && _currentPage < items.length)
        ? items[_currentPage].reel
        : null;
    // Share / overlay back → always restart from the beginning.
    try {
      await seek?.seekToProgress?.call(0);
    } catch (_) {}
    try {
      await seek?.controller.seekTo(Duration.zero);
    } catch (_) {}
    if (reel == null) {
      try {
        unawaited(seek?.play());
      } catch (_) {}
      return;
    }

    final music = ReelHelpers.resolveMusic(
      description: (reel['description'] ?? reel['caption'])?.toString(),
      musicUrl: reel['musicUrl']?.toString(),
      musicName: reel['musicName']?.toString(),
      startSeconds: (reel['musicStartSeconds'] as num?)?.toDouble(),
      durationSeconds: (reel['musicCropDuration'] as num?)?.toDouble(),
      videoId: reelId,
      videoUrl: reel['videoUrl']?.toString(),
      resolveAudioUrl: (name) => MusicApiService.resolveByName(name)?.audioUrl,
    );
    final url = music?.url.trim();
    if (url == null || url.isEmpty) {
      unawaited(ReelBgmPlaybackService.silenceForReel(reelId ?? 'resume'));
      try {
        unawaited(seek?.play());
      } catch (_) {}
      return;
    }
    // Music ready first, then video — start together from 0.
    await ReelBgmPlaybackService.sync(
      reelId: reelId ?? url,
      url: url,
      startMs: ((music?.startSeconds ?? 0) * 1000).round(),
      videoPositionMs: 0,
      shouldPlay: true,
      speed: _playbackSpeed,
      forceSeek: true,
      cropDurationMs: ((music?.durationSeconds ?? 0) * 1000).round(),
    );
    if (!mounted || _routeCovered) return;
    try {
      unawaited(seek?.play());
    } catch (_) {}
    ReelBgmPlaybackService.ensurePlaying(reelId: reelId ?? url);
  }

  Future<T?> _pushWhileCovered<T extends Object?>(
    String location, {
    Object? extra,
  }) async {
    _coverFeedAudio();
    // One more frame so forcePaused rebuild lands before the new route paints.
    await Future<void>.delayed(Duration.zero);
    if (mounted) _coverFeedAudio();
    try {
      return await context.push<T>(location, extra: extra);
    } finally {
      // Delay unlock until after the popped route's dispose (which must not
      // re-lock). One frame is enough for dispose to finish first.
      await Future<void>.delayed(Duration.zero);
      _uncoverFeedAudio();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final background = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden;
    if (background) {
      unawaited(WakelockPlus.disable());
      ReelBgmPlaybackService.killNow();
      unawaited(ReelBgmPlaybackService.halt());
      if (mounted) setState(() => _appInBackground = true);
    } else if (state == AppLifecycleState.resumed) {
      unawaited(WakelockPlus.enable());
      // Background used halt()/killNow — unlock any stale nav lock and resume.
      ReelBgmPlaybackService.unlockNavigation();
      if (mounted) {
        setState(() => _appInBackground = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _routeCovered || _appInBackground) return;
          if (_ratingReelId != null) return;
          final items = _getItems(context, listen: false);
          final reelId = _currentReelIdFrom(items);
          if (reelId != null && _pausedReelIds.contains(reelId)) return;
          unawaited(_resumeCurrentReelPlayback(items));
        });
      }
    }
  }

  String? _currentReelIdFrom(List<_FeedItem> items) {
    if (_currentPage < 0 || _currentPage >= items.length) return null;
    final reel = items[_currentPage].reel;
    return reel?['id']?.toString() ?? reel?['_id']?.toString();
  }

  void _onSeekScrubStart() {
    _seekController.value?.pause();
    ReelBgmPlaybackService.killNow();
    unawaited(ReelBgmPlaybackService.pause());
  }

  void _onSeekScrubEnd(List<_FeedItem> items) {
    final seek = _seekController.value;
    if (seek == null) return;
    final reelId = _currentReelIdFrom(items);
    final paused =
        _appInBackground || (reelId != null && _pausedReelIds.contains(reelId));
    if (!paused) {
      unawaited(seek.play());
    }
    final reel = (_currentPage >= 0 && _currentPage < items.length)
        ? items[_currentPage].reel
        : null;
    if (reel == null || paused) return;
    final music = ReelHelpers.resolveMusic(
      description: (reel['description'] ?? reel['caption'])?.toString(),
      musicUrl: reel['musicUrl']?.toString(),
      musicName: reel['musicName']?.toString(),
      startSeconds: (reel['musicStartSeconds'] as num?)?.toDouble(),
      durationSeconds: (reel['musicCropDuration'] as num?)?.toDouble(),
      videoId: reelId,
      videoUrl: reel['videoUrl']?.toString(),
      resolveAudioUrl: (name) => MusicApiService.resolveByName(name)?.audioUrl,
    );
    final url = music?.url.trim();
    if (url == null || url.isEmpty) {
      unawaited(ReelBgmPlaybackService.silenceForReel(reelId ?? 'seek'));
      return;
    }
    unawaited(ReelBgmPlaybackService.sync(
      reelId: reelId ?? url,
      url: url,
      startMs: ((music?.startSeconds ?? 0) * 1000).round(),
      videoPositionMs: seek.positionMs,
      shouldPlay: true,
      speed: _playbackSpeed,
      forceSeek: true,
      cropDurationMs: ((music?.durationSeconds ?? 0) * 1000).round(),
    ));
  }

  void _toggleReelPause(String reelId) {
    if (reelId.isEmpty) return;
    final willPause = !_pausedReelIds.contains(reelId);
    setState(() {
      if (willPause) {
        _pausedReelIds.add(reelId);
      } else {
        _pausedReelIds.remove(reelId);
      }
    });
    // Pause/resume BGM immediately — don't wait for child didUpdateWidget.
    if (willPause) {
      ReelBgmPlaybackService.killNow();
      unawaited(ReelBgmPlaybackService.pause());
    }
    // Resume path: child didUpdateWidget (forcePaused false) re-syncs this reel's BGM.
  }

  bool _isReelRated(String reelId, [Map<String, dynamic>? reelMap]) {
    final reelsCubit = context.read<ReelsCubit>();
    final userRating = reelsCubit.getUserRating(reelId);
    if (userRating != null && userRating > 0) return true;
    final video = reelsCubit.getVideo(reelId) ?? reelMap;
    if (video == null) return false;
    if (video['isRated'] == true) return true;
    final raw = video['userRating'];
    final parsed =
        raw is num ? raw.toDouble() : double.tryParse(raw?.toString() ?? '');
    return parsed != null && parsed > 0;
  }

  void _openRating(String reelId, [Map<String, dynamic>? reelMap]) {
    final reelsCubit = context.read<ReelsCubit>();
    final userRating = reelsCubit.getUserRating(reelId);
    final video = reelsCubit.getVideo(reelId) ?? reelMap;

    double initialRating = userRating ?? 5.0;
    if (userRating == null && video != null) {
      if (video['userRating'] != null) {
        initialRating = double.tryParse(video['userRating'].toString()) ?? 5.0;
      } else if (video['score'] != null) {
        initialRating = double.tryParse(video['score'].toString()) ?? 5.0;
      } else if (video['rating'] != null) {
        initialRating = double.tryParse(video['rating'].toString()) ?? 5.0;
      } else if (video['talentScore'] is num) {
        initialRating = (video['talentScore'] as num).toDouble();
      } else if (video['ratings'] is List && (video['ratings'] as List).isNotEmpty) {
        for (final item in (video['ratings'] as List)) {
          if (item is Map && item['score'] != null) {
            final parsed = double.tryParse(item['score'].toString());
            if (parsed != null && parsed > 0) {
              initialRating = parsed;
              break;
            }
          }
        }
      }
    }

    ReelBgmPlaybackService.silenceForNavigation();
    setState(() {
      _ratingReelId = reelId;
      _ratingSuccess = false;
      _ratingValue = initialRating.clamp(0.0, 10.0);
    });
  }

  void _closeRating() {
    // _openRating calls silenceForNavigation() — must unlock or the video
    // listener keeps pausing forever (isNavigationLocked stays true).
    ReelBgmPlaybackService.unlockNavigation();
    setState(() {
      _ratingReelId = null;
      _ratingSuccess = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _routeCovered || _appInBackground) return;
      if (_ratingReelId != null) return;
      final items = _getItems(context, listen: false);
      final reelId = _currentReelIdFrom(items);
      if (reelId != null && _pausedReelIds.contains(reelId)) return;
      unawaited(_resumeCurrentReelPlayback(items));
    });
  }

  Future<void> _openSpeedBottomSheet() async {
    double modalSpeed = _playbackSpeed;
    _coverFeedAudio();
    try {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final speedOptions = [0.4, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0];
            return Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              decoration: BoxDecoration(
                color: const Color(0xFF140A28),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                border: Border.all(color: const Color(0xFF332059)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.6),
                    blurRadius: 24,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.speed,
                            color: Color(0xFFFF5487),
                            size: 22,
                          ),
                          SizedBox(width: 10),
                          Text(
                            'Playback Speed',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          gradient: AppGradients.button,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '${modalSpeed.toStringAsFixed(1)}x',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: speedOptions.map((speed) {
                      final isSelected = (modalSpeed - speed).abs() < 0.01;
                      final label = speed == 1.0 ? '1.0x Normal' : '${speed}x';
                      return ChoiceChip(
                        label: Text(label),
                        selected: isSelected,
                        selectedColor: const Color(0xFFFF5487),
                        backgroundColor: const Color(0xFF231442),
                        labelStyle: TextStyle(
                          color: Colors.white,
                          fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                          fontSize: 12.5,
                        ),
                        side: BorderSide(
                          color: isSelected
                              ? const Color(0xFFFF5487)
                              : Colors.white.withValues(alpha: 0.15),
                        ),
                        onSelected: (bool selected) {
                          if (selected) {
                            modalSpeed = speed;
                            setState(() {
                              _playbackSpeed = speed;
                            });
                            setModalState(() {});
                          }
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: const [
                      Text(
                        '0.4x',
                        style: TextStyle(color: Colors.white54, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      Text(
                        'Adjust Playback Speed (0.4x - 4.0x)',
                        style: TextStyle(color: Colors.white70, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      Text(
                        '4.0x',
                        style: TextStyle(color: Colors.white54, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  SliderTheme(
                    data: SliderThemeData(
                      activeTrackColor: const Color(0xFFFF5487),
                      inactiveTrackColor: Colors.white.withValues(alpha: 0.15),
                      thumbColor: Colors.white,
                      overlayColor: const Color(0xFFFF5487).withValues(alpha: 0.2),
                      valueIndicatorColor: const Color(0xFFFF5487),
                      valueIndicatorTextStyle: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    child: Slider(
                      value: modalSpeed.clamp(0.4, 4.0),
                      min: 0.4,
                      max: 4.0,
                      divisions: 36,
                      label: '${modalSpeed.toStringAsFixed(1)}x',
                      onChanged: (val) {
                        final rounded = double.parse(val.toStringAsFixed(1));
                        setModalState(() {
                          modalSpeed = rounded;
                        });
                      },
                      onChangeEnd: (val) {
                        final rounded = double.parse(val.toStringAsFixed(1));
                        modalSpeed = rounded;
                        setState(() {
                          _playbackSpeed = rounded;
                        });
                        setModalState(() {});
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ),
            );
          },
        );
      },
    );
    } finally {
      _uncoverFeedAudio();
    }
  }

  static const double _sliderHitHeight = 20.0;
  static const double _viewsSliderGap = 18.0;

  @override
  Widget build(BuildContext context) {
    final reelsProvider = context.watch<ReelsCubit>();
    final items = _getItems(context);
    _scrollToInitialIfNeeded(items);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final sliderBottom = bottomInset;
    final captionBottom = sliderBottom + _sliderHitHeight + _viewsSliderGap;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _exitFeed();
      },
      child: _buildFeedScaffold(
        context: context,
        reelsProvider: reelsProvider,
        items: items,
        sliderBottom: sliderBottom,
        captionBottom: captionBottom,
      ),
    );
  }

  Widget _buildFeedScaffold({
    required BuildContext context,
    required ReelsCubit reelsProvider,
    required List<_FeedItem> items,
    required double sliderBottom,
    required double captionBottom,
  }) {
    // Extracted so PopScope can halt BGM on system back before the route pops.
    final actionsBottom = captionBottom + 78;

    return Scaffold(
      backgroundColor: const Color(0xFF0B0714),
      body: Stack(
        children: [
          if (items.isEmpty)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.movie_filter_outlined,
                      size: 52,
                      color: Color(0xFF8B849C),
                    ),
                    SizedBox(height: 12),
                    Text(
                      'No trending videos available right now.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
          PageView.builder(
            controller: _pageController,
            // Keep the adjacent pages built so the next reel can pre-initialize
            // its player while the current one is being watched.
            allowImplicitScrolling: true,
            onPageChanged: (page) {
              // Always kill BGM on swipe. Ads stay silent; the newly active reel
              // syncs only its own track after rebuild.
              ReelBgmPlaybackService.killNow();
              unawaited(ReelBgmPlaybackService.halt());
              setState(() {
                _currentPage = page;
                _pausedReelIds.clear();
              });
              _pageSettleTimer?.cancel();
              _pageSettleTimer = Timer(const Duration(milliseconds: 180), () {
                if (!mounted || _currentPage != page) return;
                _fetchCommentsForPage(page);
                _fetchDetailForPage(page);
              });
              _scheduleViewForPage(page);
              _precacheUpcomingReels(page, items);
            },
            scrollDirection: Axis.vertical,
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              if (item.isNativeAd) {
                return const FeedNativeAd(fallback: _AdReelCard());
              }
              if (item.isBannerAd) {
                return const FeedBannerAd(fallback: _AdReelCard());
              }
              final rawReel = item.reel!;
              final reelId = rawReel['id']?.toString() ?? rawReel['_id']?.toString() ?? '';
              // Cubit may hold a stub (likes/comments) without videoUrl — fill
              // blanks from the feed/raw map so Full Reel can actually play.
              final fromCubit = reelsProvider.getVideo(reelId);
              final reel = fromCubit == null
                  ? Map<String, dynamic>.from(rawReel)
                  : ReelHelpers.withLiveEngagement(rawReel, fromCubit);
              final challenge = ReelHelpers.challengeForReel(reel);
              final liked = reelsProvider.isLiked(reelId, fallbackVideo: reel);
              final saved = reelsProvider.isBookmarked(reelId) ||
                  (fromCubit == null &&
                      (reel['isSaved'] == true ||
                          reel['isSave'] == true ||
                          reel['saved'] == true));
              String videoUrl = (reel['videoUrl'] as String?)?.isNotEmpty == true &&
                      reel['videoUrl'] != 'null' &&
                      !MediaUrlUtils.looksLikeImageUrl(reel['videoUrl'].toString())
                  ? reel['videoUrl'] as String
                  : '';
              if (videoUrl.isEmpty && reel['mergedClipPaths'] is List) {
                for (final raw in (reel['mergedClipPaths'] as List)) {
                  final clip = raw.toString().trim();
                  if (clip.isEmpty || clip == 'null') continue;
                  if (MediaUrlUtils.looksLikeImageUrl(clip)) continue;
                  videoUrl = clip;
                  break;
                }
              }
              if (videoUrl.isEmpty) {
                final cachedClips = ReelHelpers.getCachedMergedClips(reelId);
                if (cachedClips != null && cachedClips.isNotEmpty) {
                  videoUrl = cachedClips.first;
                }
              }
              final imageUrl = reel['imageUrl'] as String? ?? reel['thumbnailUrl'] as String? ?? '';
              final isActive = index == _currentPage;
              // Pre-warm only the next reel — prev + next + active fights bandwidth.
              final preloadNext = index == _currentPage + 1;
              const preloadPrev = false;
              final forcePaused = _appInBackground ||
                  _routeCovered ||
                  _ratingReelId != null ||
                  _pausedReelIds.contains(reelId);

              // Floor engagement to whatever Home/trending passed in (rawReel).
              final int openedLikes = TrendingVideoItem.parseCount(
                rawReel['likesCount'] ?? rawReel['likeCount'] ?? rawReel['likes'],
              );
              final int openedComments = TrendingVideoItem.parseCount(
                rawReel['commentsCount'] ??
                    rawReel['commentCount'] ??
                    rawReel['comments'],
              );
              final int mergedLikes = TrendingVideoItem.parseCount(
                reel['likesCount'] ?? reel['likeCount'] ?? reel['likes'],
              );
              final int mergedComments = TrendingVideoItem.parseCount(
                reel['commentsCount'] ??
                    reel['commentCount'] ??
                    reel['comments'],
              );
              final int rawLikes =
                  mergedLikes > openedLikes ? mergedLikes : openedLikes;
              final String likesText = TrendingVideoItem.formatCount(rawLikes);

              final int rawComments = mergedComments > openedComments
                  ? mergedComments
                  : openedComments;
              final int displayCommentsVal =
                  reelsProvider.getCommentsCount(reelId, rawComments);
              final String commentsText = _formatCount(displayCommentsVal);

              final int rawShares = reel['sharesCount'] is int
                  ? reel['sharesCount'] as int
                  : (int.tryParse(reel['shares']?.toString() ?? '') ?? 0);
              final sharesRaw = reel['shares']?.toString().trim() ?? '';
              final String sharesText = sharesRaw.isNotEmpty &&
                      int.tryParse(sharesRaw) == null
                  ? sharesRaw
                  : _formatCount(rawShares);

              final int rawSaves = TrendingVideoItem.parseCount(
                reel['savesCount'] ?? reel['saveCount'] ?? reel['saves'],
              );
              final savesRaw = reel['saves']?.toString().trim() ?? '';
              final String savesText = savesRaw.isNotEmpty &&
                      int.tryParse(savesRaw) == null
                  ? savesRaw
                  : _formatCount(rawSaves);

              final int rawViews = reel['viewsCount'] is int
                  ? reel['viewsCount'] as int
                  : (int.tryParse(reel['views']?.toString() ?? '') ?? 0);
              final viewsRaw = reel['views']?.toString().trim() ?? '';
              final String viewsText = viewsRaw.isNotEmpty &&
                      int.tryParse(viewsRaw) == null
                  ? viewsRaw
                  : _formatCount(rawViews);

              final String? categoryName = reel['category']?.toString().trim();
              final String? challengeTitle =
                  reel['challengeTitle']?.toString().trim() ??
                      challenge?['title']?.toString().trim();
              final String creatorName =
                  reel['creator']?.toString().trim() ??
                      reel['handle']?.toString().trim() ??
                      '';
              final resolvedMusic = ReelHelpers.resolveMusic(
                description: (reel['description'] ?? reel['caption'])?.toString(),
                musicUrl: reel['musicUrl']?.toString(),
                musicName: reel['musicName']?.toString(),
                startSeconds: (reel['musicStartSeconds'] as num?)?.toDouble(),
                durationSeconds: (reel['musicCropDuration'] as num?)?.toDouble(),
                videoId: reel['id']?.toString() ?? reel['_id']?.toString(),
                videoUrl: videoUrl,
                resolveAudioUrl: (name) =>
                    MusicApiService.resolveByName(name)?.audioUrl,
              );
              final String? musicName = resolvedMusic?.name.trim().isNotEmpty == true
                  ? resolvedMusic!.name.trim()
                  : reel['musicName']?.toString().trim();
              final String soundText = (musicName != null &&
                      musicName.isNotEmpty &&
                      !musicName.startsWith('Original Sound'))
                  ? musicName
                  : ((musicName != null && musicName.isNotEmpty)
                      ? musicName
                      : (creatorName.isNotEmpty ? 'Original Sound — $creatorName' : 'Original Sound'));

              return Stack(
                fit: StackFit.expand,
                children: [
                  _ReelVideoPlayer(
                    // Stable id key only — including videoUrl forced State
                    // teardown on every URL hydrate and crashed ExoPlayer.
                    key: ValueKey(reel['id'] ?? reel['_id'] ?? videoUrl),
                    videoUrl: videoUrl,
                    thumbnailUrl: imageUrl,
                    isActive: isActive,
                    preloadNext: preloadNext,
                    preloadPrev: preloadPrev,
                    forcePaused: forcePaused,
                    userPaused: _pausedReelIds.contains(reelId),
                    playbackSpeed: _playbackSpeed,
                    reelId: reel['id']?.toString() ?? reel['_id']?.toString(),
                    caption: (reel['description'] ?? reel['caption'])?.toString(),
                    filterId: reel['filterId']?.toString(),
                    beautyOn: reel['beautyOn'] == true,
                    beautyIntensity: (reel['beautyIntensity'] as num?)?.toDouble() ?? 0,
                    trimStart: (reel['videoTrimStartSeconds'] as num?)?.toDouble(),
                    trimEnd: (reel['videoTrimEndSeconds'] as num?)?.toDouble(),
                    mergedClipPaths: (reel['mergedClipPaths'] is List)
                        ? List<String>.from(reel['mergedClipPaths'] as List)
                        : null,
                    musicUrl: resolvedMusic?.url,
                    musicStartSeconds: resolvedMusic?.startSeconds ??
                        (reel['musicStartSeconds'] as num?)?.toDouble(),
                    musicCropDuration: resolvedMusic?.durationSeconds ??
                        (reel['musicCropDuration'] as num?)?.toDouble(),
                    seekController: _seekController,
                  ),
                  const IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0x590A0514),
                            Color(0x0D0A0514),
                            Color(0x330A0514),
                            Color(0xEB06030E),
                          ],
                          stops: [0, 0.22, 0.55, 1],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    bottom: 24,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => _toggleReelPause(reelId),
                    ),
                  ),
                  Positioned(
                    top: 50,
                    left: 16,
                    right: 16,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            if (context.canPop()) ...[
                              GestureDetector(
                                onTap: _exitFeed,
                                child: Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: Colors.black.withValues(alpha: 0.35),
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.2),
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.arrow_back_ios_new_rounded,
                                    size: 14,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            const Text(
                              '🏆 Challenge Arena',
                              style: TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: -0.2,
                                shadows: [
                                  Shadow(
                                    color: Colors.black45,
                                    blurRadius: 6,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            GestureDetector(
                              onTap: () => unawaited(
                                    _pushWhileCovered(AppRoutes.search),
                                  ),
                              child: Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white.withValues(alpha: 0.18),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.25),
                                  ),
                                ),
                                child: const Icon(
                                  Icons.search,
                                  size: 18,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            GestureDetector(
                              onTap: () => unawaited(
                                    _pushWhileCovered(AppRoutes.notifications),
                                  ),
                              child: Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white.withValues(alpha: 0.18),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.25),
                                  ),
                                ),
                                child: const Icon(
                                  Icons.notifications_none_rounded,
                                  size: 18,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (categoryName != null && categoryName.isNotEmpty)
                    Positioned(
                      top: 92,
                      left: 18,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 11, vertical: 4),
                        decoration: BoxDecoration(
                          color: ReelHelpers.categoryTint(categoryName),
                          borderRadius: BorderRadius.circular(999),
                          boxShadow: [
                            BoxShadow(
                              color: ReelHelpers.categoryTint(categoryName)
                                  .withValues(alpha: 0.4),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Text(
                          categoryName.toUpperCase(),
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    right: 14,
                    bottom: actionsBottom,
                    child: Column(
                      children: [
                        if (!ReelHelpers.isUnderReview(reel)) ...[
                          _ActionBtn(
                            icon: liked ? Icons.favorite : Icons.favorite_border,
                            count: likesText,
                            active: liked,
                            onTap: () => context
                                .read<ReelsCubit>()
                                .toggleLike(reelId, fallbackVideo: reel),
                          ),
                          if (TrendingVideoItem.parseAllowFlag(
                              reel['allowComments'] ?? reel['allow_comments'])) ...[
                            const SizedBox(height: 14),
                            _ActionBtn(
                              icon: Icons.chat_bubble_outline,
                              count: commentsText,
                              onTap: () => unawaited(
                                    _pushWhileCovered(
                                      '${AppRoutes.comments}?id=$reelId',
                                    ),
                                  ),
                            ),
                          ],
                          if (TrendingVideoItem.parseAllowFlag(
                              reel['allowRating'] ?? reel['allow_rating'])) ...[
                            const SizedBox(height: 14),
                            Builder(
                              builder: (context) {
                                final myRating = reelsProvider.getUserRating(reelId) ??
                                    double.tryParse(
                                      reel['userRating']?.toString() ?? '',
                                    );
                                final isRated = (myRating != null && myRating > 0) ||
                                    reel['isRated'] == true;
                                return _ActionBtn(
                                  icon: Icons.star,
                                  count: isRated ? 'Rated' : 'Rate',
                                  rateStyle: !isRated,
                                  muted: isRated,
                                  onTap: () => _openRating(reelId, reel),
                                );
                              },
                            ),
                          ],
                          const SizedBox(height: 14),
                        ],
                        _ActionBtn(
                          icon: Icons.speed,
                          count: _playbackSpeed == 1.0 ? 'Speed' : '${_playbackSpeed.toStringAsFixed(1)}x',
                          active: _playbackSpeed != 1.0,
                          onTap: _openSpeedBottomSheet,
                        ),
                        if (!ReelHelpers.isUnderReview(reel) &&
                            TrendingVideoItem.parseAllowFlag(
                                reel['allowShares'] ?? reel['allow_shares'])) ...[
                          const SizedBox(height: 14),
                          _ActionBtn(
                            icon: Icons.share_outlined,
                            count: sharesText,
                            onTap: () {
                              final rawUrl = reel['videoUrl'] ??
                                  reel['video_url'] ??
                                  reel['video'] ??
                                  reel['mediaUrl'];
                              final vUrl = (rawUrl is String && rawUrl.isNotEmpty && rawUrl != 'null')
                                  ? rawUrl
                                  : '';
                              unawaited(VideoShareHelper.precacheVideo(vUrl, videoId: reelId));
                              unawaited(_pushWhileCovered(
                                '${AppRoutes.shareReport}?id=$reelId',
                                extra: {
                                  'reelId': reelId,
                                  'videoUrl': vUrl,
                                  'title': reel['title']?.toString(),
                                  'caption': ReelHelpers.cleanDescription(
                                    (reel['caption'] ?? reel['description'])
                                        ?.toString(),
                                  ),
                                  'musicUrl': resolvedMusic?.url,
                                  'musicName': resolvedMusic?.name,
                                  'musicStartSeconds':
                                      resolvedMusic?.startSeconds,
                                  'musicCropDuration':
                                      resolvedMusic?.durationSeconds,
                                  'description':
                                      (reel['description'] ?? reel['caption'])
                                          ?.toString(),
                                },
                              ));
                            },
                          ),
                          const SizedBox(height: 14),
                          _ActionBtn(
                            icon: saved ? Icons.bookmark : Icons.bookmark_border,
                            count: savesText,
                            active: saved,
                            onTap: () {
                              final cubit = context.read<ReelsCubit>();
                              if (cubit.getVideo(reelId) == null) {
                                cubit.syncVideos([Map<String, dynamic>.from(reel)]);
                              }
                              unawaited(cubit.toggleBookmark(reelId));
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                  Positioned(
                    left: 16,
                    right: 78,
                    bottom: captionBottom,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CreatorInfoRow(
                          reel: reel,
                          lightText: true,
                          onNavigate: (route) => unawaited(
                            _pushWhileCovered(route),
                          ),
                        ),
                        GestureDetector(
                          onTap: () => unawaited(
                            _pushWhileCovered(
                              '${AppRoutes.videoDetail}?id=$reelId',
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (challengeTitle != null && challengeTitle.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    final cid = (reel['challengeId'] ??
                                            challenge?['id'] ??
                                            '')
                                        .toString()
                                        .trim();
                                    if (cid.isEmpty) return;
                                    unawaited(
                                      _pushWhileCovered(
                                        '${AppRoutes.challengeDetail}?id=$cid',
                                      ),
                                    );
                                  },
                                  child: _MetaRow(
                                    icon: Icons.emoji_events_outlined,
                                    text: challengeTitle,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 8),
                              _MetaRow(
                                icon: Icons.music_note,
                                text: soundText,
                              ),
                              Builder(builder: (_) {
                                final captionText = ReelHelpers.cleanDescription(
                                  (reel['caption']?.toString().trim().isNotEmpty == true
                                          ? reel['caption']
                                          : reel['description'])
                                      ?.toString(),
                                ).replaceAll(RegExp(r'#+'), '#').trim();
                                if (captionText.isEmpty) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Text(
                                    captionText,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      height: 1.4,
                                      color: Colors.white.withValues(alpha: 0.92),
                                    ),
                                  ),
                                );
                              }),
                              const SizedBox(height: 8),
                              _MetaRow(
                                icon: Icons.remove_red_eye_outlined,
                                text: '$viewsText views',
                                muted: true,
                              ),
                              const SizedBox(height: 6),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
          if (items.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: sliderBottom,
              child: ValueListenableBuilder<_ReelSeekInfo?>(
                valueListenable: _seekController,
                builder: (context, seek, _) {
                  if (seek == null || !seek.controller.value.isInitialized) {
                    return const IgnorePointer(
                      child: SizedBox(
                        height: _sliderHitHeight,
                        width: double.infinity,
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            height: 3,
                            width: double.infinity,
                            child: ColoredBox(color: Color(0x47FFFFFF)),
                          ),
                        ),
                      ),
                    );
                  }
                  return _InstagramSeekBar(
                    // Stable key so merged multi-clip reels keep ONE continuous bar
                    // instead of remounting/resetting on every clip switch.
                    key: ValueKey(seek.reelKey),
                    seek: seek,
                    enabled: !_appInBackground,
                    onScrubStart: _onSeekScrubStart,
                    onScrubEnd: () => _onSeekScrubEnd(items),
                  );
                },
              ),
            ),
          if (_ratingReelId != null) ...[
            GestureDetector(
              onTap: _closeRating,
              child: Container(color: Colors.black.withValues(alpha: 0.6)),
            ),
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: const Color(0xFF140A28),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: const Color(0xFF332059)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.5),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Rate Talent Performance',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          IconButton(
                            onPressed: _closeRating,
                            icon: const Icon(Icons.close, color: Colors.white70),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      IgnorePointer(
                        ignoring: _isReelRated(_ratingReelId!),
                        child: TalentRatingSlider(
                          initialValue: _ratingValue,
                          onChanged: (val) => setState(() => _ratingValue = val),
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_ratingSuccess)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF1E3A2B),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.check_circle, color: Color(0xFF3CD98A), size: 18),
                              SizedBox(width: 8),
                              Text(
                                'Rating Submitted Successfully!',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF3CD98A),
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (_isReelRated(_ratingReelId!))
                        Container(
                          width: double.infinity,
                          height: 48,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: const Text(
                            'Already Rated',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: Colors.white54,
                            ),
                          ),
                        )
                      else
                        GestureDetector(
                          onTap: () {
                            context.read<ReelsCubit>().rateVideo(_ratingReelId!, _ratingValue);
                            setState(() {
                              _ratingSuccess = true;
                            });
                            Future.delayed(const Duration(milliseconds: 1200), _closeRating);
                          },
                          child: Container(
                            width: double.infinity,
                            height: 48,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              gradient: AppGradients.button,
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: const Text(
                              'Submit Rating',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ReelVideoPlayer extends StatefulWidget {
  const _ReelVideoPlayer({
    super.key,
    required this.videoUrl,
    required this.thumbnailUrl,
    required this.isActive,
    this.preloadNext = false,
    this.preloadPrev = false,
    this.forcePaused = false,
    this.userPaused = false,
    this.playbackSpeed = 1.0,
    this.reelId,
    this.caption,
    this.trimStart,
    this.trimEnd,
    this.mergedClipPaths,
    this.musicUrl,
    this.musicStartSeconds,
    this.musicCropDuration,
    this.seekController,
    this.filterId,
    this.beautyOn = false,
    this.beautyIntensity = 0,
  });

  final String videoUrl;
  final String thumbnailUrl;
  final bool isActive;
  /// True when this reel is the one directly after the active reel. Its player
  /// is initialized (paused) ahead of time so that swiping to it plays instantly.
  final bool preloadNext;
  final bool preloadPrev;
  final bool forcePaused;
  final bool userPaused;
  final double playbackSpeed;
  final String? reelId;
  final String? caption;
  final double? trimStart;
  final double? trimEnd;
  final List<String>? mergedClipPaths;
  final String? musicUrl;
  final double? musicStartSeconds;
  final double? musicCropDuration;
  final ValueNotifier<_ReelSeekInfo?>? seekController;
  final String? filterId;
  final bool beautyOn;
  final double beautyIntensity;

  @override
  State<_ReelVideoPlayer> createState() => _ReelVideoPlayerState();
}

class _ReelVideoPlayerState extends State<_ReelVideoPlayer>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive =>
      widget.isActive || widget.preloadNext || widget.preloadPrev;

  VideoPlayerController? _controller;
  final Map<int, VideoPlayerController> _clipControllers = {};
  bool _isInitializing = false;
  bool _isInitialized = false;
  bool _hasError = false;
  int _currentClipIndex = 0;
  bool _isSwitchingClip = false;
  bool _nextClipWarmStarted = false;
  Timer? _playbackTimer;
  Timer? _loadingHintTimer;
  Timer? _stallWatchTimer;
  bool _showSlowLoading = false;
  bool _isSeekingToStart = false;
  /// Incremented whenever controllers are disposed; lets an in-flight
  /// _initVideo detect that its result is stale and discard it.
  int _initGeneration = 0;
  int _lastPublishedPosMs = -1;
  DateTime? _lastSeekPublishAt;
  /// Last observed video position — used to detect native loop wrap so BGM
  /// can restart with the slider.
  int _lastVideoPosMs = -1;
  DateTime? _lastBgmLoopSyncAt;
  /// Mid-play freeze recovery (ExoPlayer often reports isPlaying while stuck).
  int _stallWatchPosMs = -1;
  DateTime? _stallFrozenSince;
  DateTime? _lastStallNudgeAt;
  bool _bgmPausedForBuffering = false;

  /// Whether this reel should hold an initialized player right now.
  bool get _shouldHoldPlayer =>
      widget.isActive || widget.preloadNext || widget.preloadPrev;

  VideoPlayerController? get _activeController =>
      _hasMultiClips ? _clipControllers[_currentClipIndex] : _controller;

  String get _seekReelKey =>
      (widget.reelId != null && widget.reelId!.isNotEmpty)
          ? widget.reelId!
          : widget.videoUrl;

  int _clipDurationMs(int index) {
    final c = _clipControllers[index];
    if (c != null && c.value.isInitialized) {
      final ms = c.value.duration.inMilliseconds;
      if (ms > 0) return ms;
    }
    return 0;
  }

  int _estimatedClipDurationMs(int index, int clipCount) {
    final known = _clipDurationMs(index);
    if (known > 0) return known;
    int sum = 0;
    int n = 0;
    for (int i = 0; i < clipCount; i++) {
      final d = _clipDurationMs(i);
      if (d > 0) {
        sum += d;
        n++;
      }
    }
    if (n > 0) return (sum / n).round();
    final trimStart = widget.trimStart ?? 0;
    final trimEnd = widget.trimEnd;
    if (trimEnd != null && trimEnd > trimStart && clipCount > 0) {
      return (((trimEnd - trimStart) * 1000) / clipCount).round().clamp(500, 60000);
    }
    return 5000;
  }

  int _totalPlaybackMs() {
    if (!_hasMultiClips) {
      final c = _controller;
      if (c == null || !c.value.isInitialized) return 0;
      final trimStart = widget.trimStart ?? 0;
      final trimEnd = widget.trimEnd;
      final startMs = (trimStart * 1000).round();
      final endMs = (trimEnd != null && trimEnd > trimStart)
          ? (trimEnd * 1000).round()
          : c.value.duration.inMilliseconds;
      final range = endMs - startMs;
      return range > 0 ? range : c.value.duration.inMilliseconds;
    }
    final clips = _effectiveMergedClips;
    int total = 0;
    for (int i = 0; i < clips.length; i++) {
      total += _estimatedClipDurationMs(i, clips.length);
    }
    return total;
  }

  int _globalPlaybackMs() {
    if (!_hasMultiClips) {
      final c = _controller;
      if (c == null || !c.value.isInitialized) return 0;
      final trimStartMs = ((widget.trimStart ?? 0) * 1000).round();
      return (c.value.position.inMilliseconds - trimStartMs).clamp(0, 3600000);
    }
    final clips = _effectiveMergedClips;
    int acc = 0;
    for (int i = 0; i < _currentClipIndex && i < clips.length; i++) {
      acc += _estimatedClipDurationMs(i, clips.length);
    }
    final active = _activeController;
    final local = active?.value.isInitialized == true
        ? active!.value.position.inMilliseconds
        : 0;
    return acc + local;
  }

  void _publishSeekController({bool force = false}) {
    final notifier = widget.seekController;
    if (notifier == null) return;
    if (widget.isActive && _isInitialized) {
      final active = _activeController;
      if (active != null && active.value.isInitialized) {
        final pos = _globalPlaybackMs();
        final now = DateTime.now();
        if (!force &&
            _lastPublishedPosMs >= 0 &&
            (pos - _lastPublishedPosMs).abs() < 90 &&
            _lastSeekPublishAt != null &&
            now.difference(_lastSeekPublishAt!) < const Duration(milliseconds: 100)) {
          return;
        }
        _lastPublishedPosMs = pos;
        _lastSeekPublishAt = now;
        notifier.value = _ReelSeekInfo(
          reelKey: _seekReelKey,
          controller: active,
          positionMs: pos,
          durationMs: _totalPlaybackMs(),
          seekToProgress: _seekToGlobalProgress,
        );
        return;
      }
    }
    final current = notifier.value;
    if (current != null &&
        (identical(current.controller, _controller) ||
            identical(current.controller, _activeController) ||
            _clipControllers.values.any((c) => identical(current.controller, c)))) {
      notifier.value = null;
    }
  }

  Future<void> _seekToGlobalProgress(double progress) async {
    final t = progress.clamp(0.0, 1.0);
    if (!_hasMultiClips) {
      final c = _controller;
      if (c == null || !c.value.isInitialized) return;
      final trimStart = widget.trimStart ?? 0;
      final trimEnd = widget.trimEnd;
      final startMs = (trimStart * 1000).round();
      final endMs = (trimEnd != null && trimEnd > trimStart)
          ? (trimEnd * 1000).round()
          : c.value.duration.inMilliseconds;
      final range = (endMs - startMs).clamp(1, 3600000);
      final ms = startMs + (t * range).round();
      try {
        await c.seekTo(Duration(milliseconds: ms));
      } catch (_) {}
      _publishSeekController();
      return;
    }

    final clips = _effectiveMergedClips;
    final total = _totalPlaybackMs();
    if (total <= 0 || clips.isEmpty) return;
    final targetMs = (t * total).round().clamp(0, total);
    int acc = 0;
    for (int i = 0; i < clips.length; i++) {
      final d = _estimatedClipDurationMs(i, clips.length);
      final isLast = i == clips.length - 1;
      if (targetMs <= acc + d || isLast) {
        final localMs = (targetMs - acc).clamp(0, d > 0 ? d : targetMs);
        await _jumpToClip(i, localMs);
        break;
      }
      acc += d;
    }
  }

  Future<void> _jumpToClip(int index, int localMs) async {
    final clips = _effectiveMergedClips;
    if (clips.isEmpty || index < 0 || index >= clips.length) return;
    _isSwitchingClip = true;
    try {
      var target = _clipControllers[index];
      if (target == null || !target.value.isInitialized) {
        final url = _resolvePlayableUrl(clips[index]);
        if (url == null || url.isEmpty) return;
        target = await _createAndInitController(url);
        if (target == null || !target.value.isInitialized || !mounted) return;
        _clipControllers[index] = target;
      }

      final old = _activeController;
      old?.removeListener(_onVideoControllerUpdate);
      unawaited(old?.pause());

      target.removeListener(_onVideoControllerUpdate);
      target.addListener(_onVideoControllerUpdate);
      target.setLooping(false);
      target.setVolume(_videoVolume);
      if (widget.playbackSpeed != 1.0) {
        try {
          await target.setPlaybackSpeed(widget.playbackSpeed);
        } catch (_) {}
      }
      try {
        await target.seekTo(Duration(milliseconds: localMs.clamp(0, 3600000)));
      } catch (_) {}

      if (widget.isActive && !widget.forcePaused) {
        unawaited(target.play());
        if (_hasBgm) {
          ReelBgmPlaybackService.ensurePlaying(reelId: _bgmReelKey);
        }
      } else {
        unawaited(ReelBgmPlaybackService.pause());
      }

      _currentClipIndex = index;
      if (mounted) {
        setState(() => _isInitialized = true);
        _publishSeekController(force: true);
      }

      final upcoming = (index + 1) % clips.length;
      final upcomingCtrl = _clipControllers[upcoming];
      if (upcomingCtrl != null && upcomingCtrl.value.isInitialized) {
        unawaited(upcomingCtrl.seekTo(Duration.zero));
      } else {
        final upcomingUrl = _resolvePlayableUrl(clips[upcoming]);
        if (upcomingUrl != null && upcomingUrl.isNotEmpty) {
          unawaited(_preloadClip(upcoming, upcomingUrl));
        }
      }
    } catch (e) {
      debugPrint('Error jumping to reel clip $index: $e');
    } finally {
      if (mounted) _isSwitchingClip = false;
    }
  }

  List<String> get _effectiveMergedClips {
    List<String> raw = const [];
    if (widget.mergedClipPaths != null && widget.mergedClipPaths!.length > 1) {
      raw = widget.mergedClipPaths!;
    } else if (widget.reelId != null && widget.reelId!.isNotEmpty) {
      final cachedById = ReelHelpers.getCachedMergedClips(widget.reelId);
      if (cachedById != null && cachedById.length > 1) {
        raw = cachedById;
      }
    }
    if (raw.isEmpty &&
        widget.caption != null &&
        widget.caption!.isNotEmpty) {
      final descClips = ReelHelpers.parseDescriptionClips(widget.caption).clips;
      if (descClips != null && descClips.length > 1) {
        raw = descClips;
      }
    }
    if (raw.isEmpty) {
      raw = widget.mergedClipPaths ?? const [];
    }

    // Drop missing local draft paths — they break Trending/Profile after upload.
    // Prefer remote (or existing local) playable URLs only.
    final playable = <String>[];
    for (final c in raw) {
      final url = _resolvePlayableUrl(c);
      if (url == null || url.isEmpty) continue;
      final isRemote =
          url.startsWith('http://') || url.startsWith('https://');
      if (!isRemote) {
        try {
          if (!File(url).existsSync()) continue;
        } catch (_) {
          continue;
        }
      }
      playable.add(c);
    }
    // Need 2+ playable clips for playlist mode; else use single videoUrl.
    if (playable.length <= 1) return const [];
    return playable;
  }

  bool get _hasMultiClips => _effectiveMergedClips.length > 1;

  String? get _bgmUrl {
    // Trust the feed-resolved prop first so we never re-borrow another reel's
    // cached track inside the player.
    final direct = widget.musicUrl?.trim();
    if (direct != null && direct.isNotEmpty && direct != 'null') return direct;
    final fromCaption = ReelHelpers.parseDescriptionMusic(widget.caption)?.url.trim();
    if (fromCaption != null && fromCaption.isNotEmpty && fromCaption != 'null') {
      return fromCaption;
    }
    if (widget.reelId != null && widget.reelId!.trim().isNotEmpty) {
      final cached = ReelHelpers.getCachedMusic(widget.reelId)?.url.trim();
      if (cached != null && cached.isNotEmpty && cached != 'null') return cached;
    }
    return null;
  }

  double get _bgmStartSeconds =>
      widget.musicStartSeconds ??
      ReelHelpers.parseDescriptionMusic(widget.caption)?.startSeconds ??
      (widget.reelId != null
          ? ReelHelpers.getCachedMusic(widget.reelId)?.startSeconds
          : null) ??
      0;

  double get _bgmCropDurationSeconds {
    final direct = widget.musicCropDuration;
    if (direct != null && direct > 0) return direct;
    final fromCaption =
        ReelHelpers.parseDescriptionMusic(widget.caption)?.durationSeconds;
    if (fromCaption != null && fromCaption > 0) return fromCaption;
    if (widget.reelId != null) {
      final cached = ReelHelpers.getCachedMusic(widget.reelId)?.durationSeconds;
      if (cached != null && cached > 0) return cached;
    }
    return 0;
  }

  bool get _hasBgm => _bgmUrl != null && _bgmUrl!.isNotEmpty;

  double get _videoVolume => _hasBgm ? 0.0 : 1.0;

  ({String filterId, bool beautyOn, double beautyIntensity})? _filterMeta;

  void _refreshFilterMeta() {
    _filterMeta = ReelHelpers.resolveFilter(
      filterId: widget.filterId,
      beautyOn: widget.beautyOn,
      beautyIntensity: widget.beautyIntensity,
      description: widget.caption,
      videoId: widget.reelId,
      videoUrl: widget.videoUrl,
    );
  }

  Widget _withRecordingFilter(Widget child) {
    final meta = _filterMeta;
    if (meta == null) return child;
    return RepaintBoundary(
      child: AppFilterUtils.buildFilteredView(
        filterId: meta.filterId,
        beautyOn: meta.beautyOn,
        beautyIntensity: meta.beautyIntensity,
        performanceMode: true,
        child: child,
      ),
    );
  }

  Widget _buildPlayerSurface(VideoPlayerController controller) {
    final size = controller.value.size;
    final w = size.width > 0 ? size.width : 360.0;
    final h = size.height > 0 ? size.height : 640.0;
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: w,
        height: h,
        child: RepaintBoundary(
          // No ValueKey(controller) — remounting textures is what makes
          // merged clips visibly stutter/break on every switch.
          child: VideoPlayer(controller),
        ),
      ),
    );
  }

  Widget _buildActiveVideoLayer() {
    if (!_hasMultiClips) {
      final c = _controller;
      if (c == null || !c.value.isInitialized) return const SizedBox.shrink();
      return _withRecordingFilter(_buildPlayerSurface(c));
    }

    final clips = _effectiveMergedClips;
    final nextIndex =
        clips.isEmpty ? 0 : (_currentClipIndex + 1) % clips.length;
    final layers = <Widget>[];

    void addLayer(int index, {required bool visible}) {
      final c = _clipControllers[index];
      if (c == null || !c.value.isInitialized) return;
      layers.add(
        Positioned.fill(
          child: IgnorePointer(
            child: TickerMode(
              enabled: visible,
              child: Visibility(
                visible: visible,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                child: _buildPlayerSurface(c),
              ),
            ),
          ),
        ),
      );
    }

    // Draw next under current so the handoff never flashes an empty frame.
    if (nextIndex != _currentClipIndex) {
      addLayer(nextIndex, visible: false);
    }
    addLayer(_currentClipIndex, visible: true);

    if (layers.isEmpty) return const SizedBox.shrink();
    return _withRecordingFilter(
      Stack(fit: StackFit.expand, children: layers),
    );
  }

  String get _bgmReelKey =>
      (widget.reelId != null && widget.reelId!.isNotEmpty)
          ? widget.reelId!
          : widget.videoUrl;

  void _syncBgm({bool play = true, bool forceSeek = false}) {
    unawaited(_syncBgmAsync(play: play, forceSeek: forceSeek));
  }

  /// Awaitable BGM sync — use before [VideoPlayerController.play] so music
  /// and video start together (remote MP3 load otherwise lags a few seconds).
  Future<void> _syncBgmAsync({bool play = true, bool forceSeek = false}) async {
    // Hard stop when pausing / leaving an active reel (e.g. forcePaused).
    // If this widget is no longer active (user swiped to another reel), use
    // owner-checked deactivate() so an outgoing reel NEVER kills the new reel's BGM.
    if (!widget.isActive) {
      unawaited(ReelBgmPlaybackService.deactivate(_bgmReelKey));
      return;
    }
    if (!play || widget.forcePaused) {
      ReelBgmPlaybackService.killNow();
      unawaited(ReelBgmPlaybackService.pause());
      final active = _activeController;
      if (active != null && active.value.isInitialized) {
        unawaited(active.pause());
      }
      return;
    }
    // Lock only blocks BGM restart — never pause the video here (a leaked lock
    // after Rating used to freeze playback permanently).
    if (ReelBgmPlaybackService.isNavigationLocked) {
      return;
    }
    final url = _bgmUrl;
    // Active reel with no attached music must silence leftover BGM.
    if (url == null || url.isEmpty) {
      unawaited(ReelBgmPlaybackService.silenceForReel(_bgmReelKey));
      final active = _activeController;
      if (active != null && active.value.isInitialized) {
        unawaited(active.setVolume(1.0));
      }
      return;
    }
    await ReelBgmPlaybackService.sync(
      reelId: _bgmReelKey,
      url: url,
      startMs: (_bgmStartSeconds * 1000).round(),
      videoPositionMs: _globalPlaybackMs(),
      shouldPlay: true,
      speed: widget.playbackSpeed,
      forceSeek: forceSeek,
      cropDurationMs: (_bgmCropDurationSeconds * 1000).round(),
    );
  }

  Future<void> _preloadBgmIfNeeded() async {
    final url = _bgmUrl;
    if (url == null || url.isEmpty) return;
    try {
      await ReelBgmPlaybackService.preload(
        url: url,
        startMs: (_bgmStartSeconds * 1000).round(),
        cropDurationMs: (_bgmCropDurationSeconds * 1000).round(),
      ).timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  Future<void> _playVideoWithBgm(VideoPlayerController controller) async {
    if (!mounted || !widget.isActive || widget.forcePaused) return;
    // Free bandwidth for the active stream — background downloads stall mid-play.
    VideoCacheManager.cancelAllPrecachesExcept(widget.videoUrl);
    unawaited(controller.setVolume(_videoVolume));
    // Start VideoPlayer first so Android audio focus settles before BGM starts,
    // and never play music while the video is still buffering/stalled.
    await controller.play();
    if (!mounted || !widget.isActive || widget.forcePaused) return;
    _startStallWatch();
    if (_hasBgm) {
      if (controller.value.isBuffering || !controller.value.isPlaying) {
        _bgmPausedForBuffering = true;
        ReelBgmPlaybackService.killNow();
        unawaited(ReelBgmPlaybackService.pause());
        return;
      }
      _bgmPausedForBuffering = false;
      unawaited(_syncBgmAsync(play: true, forceSeek: true).then((_) {
        if (!mounted || !widget.isActive || widget.forcePaused) return;
        final active = _activeController;
        if (active == null ||
            active.value.isBuffering ||
            !active.value.isPlaying) {
          return;
        }
        ReelBgmPlaybackService.ensurePlaying(reelId: _bgmReelKey);
      }));
    }
  }

  void _startStallWatch() {
    _stallWatchTimer?.cancel();
    _stallWatchPosMs = -1;
    _stallFrozenSince = null;
    _stallWatchTimer = Timer.periodic(const Duration(milliseconds: 450), (_) {
      _checkAndRecoverStall();
    });
  }

  void _stopStallWatch() {
    _stallWatchTimer?.cancel();
    _stallWatchTimer = null;
    _stallWatchPosMs = -1;
    _stallFrozenSince = null;
  }

  void _checkAndRecoverStall() {
    if (!mounted || !widget.isActive || widget.forcePaused || widget.userPaused) {
      _stallWatchPosMs = -1;
      _stallFrozenSince = null;
      return;
    }
    if (_isSwitchingClip || _isSeekingToStart) return;
    final c = _activeController;
    if (c == null || !c.value.isInitialized || c.value.hasError) return;

    final pos = c.value.position.inMilliseconds;
    final dur = c.value.duration.inMilliseconds;
    // Near EOS — leave loop / clip-advance alone.
    if (dur > 0 && pos >= dur - 250) {
      _stallWatchPosMs = pos;
      _stallFrozenSince = DateTime.now();
      return;
    }

    final now = DateTime.now();
    if (_stallWatchPosMs >= 0 && (pos - _stallWatchPosMs).abs() < 45) {
      final since = _stallFrozenSince ?? now;
      if (now.difference(since) < const Duration(milliseconds: 1300)) return;
      if (_lastStallNudgeAt != null &&
          now.difference(_lastStallNudgeAt!) <
              const Duration(milliseconds: 2600)) {
        return;
      }
      _lastStallNudgeAt = now;
      _stallFrozenSince = now;
      debugPrint(
        '[ReelPlayback] Mid-play stall at ${pos}ms (playing=${c.value.isPlaying}, '
        'buffering=${c.value.isBuffering}) — recovering',
      );
      unawaited(_recoverFromStall(c));
    } else {
      _stallWatchPosMs = pos;
      _stallFrozenSince = now;
    }
  }

  Future<void> _recoverFromStall(VideoPlayerController c) async {
    try {
      VideoCacheManager.cancelAllPrecachesExcept(widget.videoUrl);
      if (!c.value.isPlaying) {
        await c.play();
        return;
      }
      // ExoPlayer sometimes needs a 1ms seek to unfreeze while "playing".
      final bump = c.value.position + const Duration(milliseconds: 1);
      await c.seekTo(bump);
      if (!mounted || widget.forcePaused || widget.userPaused) return;
      await c.play();
    } catch (e) {
      debugPrint('[ReelPlayback] Stall recovery failed: $e');
      try {
        await c.play();
      } catch (_) {}
    }
  }

  /// When ExoPlayer/native looping jumps position back near zero, restart BGM
  /// so slider + video + music stay locked.
  void _maybeResyncBgmOnVideoLoop(int posMs, int durMs) {
    if (!widget.isActive || widget.forcePaused || !_hasBgm) {
      _lastVideoPosMs = posMs;
      return;
    }
    final prev = _lastVideoPosMs;
    _lastVideoPosMs = posMs;
    if (prev < 0) return;

    final looped = (prev - posMs) >= 700 && posMs <= 450;
    final completedRestart =
        durMs > 0 && prev >= (durMs - 350) && posMs <= 450;
    if (!looped && !completedRestart) return;

    final now = DateTime.now();
    if (_lastBgmLoopSyncAt != null &&
        now.difference(_lastBgmLoopSyncAt!) < const Duration(milliseconds: 350)) {
      return;
    }
    _lastBgmLoopSyncAt = now;
    debugPrint(
      '[ReelBgm] Video loop detected prev=$prev pos=$posMs — reseeding music',
    );
    _syncBgm(play: true, forceSeek: true);
  }

  @override
  void initState() {
    super.initState();
    _refreshFilterMeta();
    _logDebugInfo();
    // Initialize if this reel is visible, or is the next one up (pre-warm).
    if (_shouldHoldPlayer) {
      _initVideo();
    }
  }

  void _logDebugInfo() {
    debugPrint('=== TRENDING REEL VIDEO ===');
    debugPrint('Video URL: ${widget.videoUrl}');
    debugPrint('Thumbnail URL: ${widget.thumbnailUrl}');
    if (widget.mergedClipPaths != null) {
      debugPrint('Merged Clips: ${widget.mergedClipPaths!.length}');
    }
  }

  Duration get _playbackStart {
    if (_hasMultiClips) return Duration.zero;
    final trimStart = widget.trimStart ?? 0.0;
    if (trimStart > 0) {
      return Duration(milliseconds: (trimStart * 1000).round());
    }
    return Duration.zero;
  }

  /// Rewind to clip/trim start so a swipe-back always plays from the beginning.
  Future<void> _resetToStart({required bool thenPlay}) async {
    if (_hasMultiClips && _currentClipIndex != 0) {
      final old = _clipControllers[_currentClipIndex];
      old?.removeListener(_onVideoControllerUpdate);
      unawaited(old?.pause());
      unawaited(old?.seekTo(Duration.zero));
      _currentClipIndex = 0;
      final first = _clipControllers[0];
      if (first != null && first.value.isInitialized) {
        first.removeListener(_onVideoControllerUpdate);
        first.addListener(_onVideoControllerUpdate);
      }
      if (mounted) setState(() {});
    }

    final active = _activeController;
    if (active == null || !active.value.isInitialized) return;
    try {
      await active.seekTo(_playbackStart);
    } catch (_) {}
    if (!mounted) return;
    if (thenPlay && widget.isActive && !widget.forcePaused) {
      await _playVideoWithBgm(active);
    } else {
      unawaited(active.pause());
      if (widget.isActive) {
        _syncBgm(play: false);
      } else {
        unawaited(ReelBgmPlaybackService.deactivate(_bgmReelKey));
      }
    }
  }

  String? _resolvePlayableUrl(String rawUrl) {
    final clean = rawUrl.trim();
    if (clean.isEmpty || clean == 'null') {
      return null;
    }
    if (MediaUrlUtils.looksLikeImageUrl(clean)) {
      return null;
    }
    return MediaUrlUtils.resolve(clean);
  }

  @override
  void didUpdateWidget(covariant _ReelVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.filterId != oldWidget.filterId ||
        widget.beautyOn != oldWidget.beautyOn ||
        widget.beautyIntensity != oldWidget.beautyIntensity ||
        widget.caption != oldWidget.caption ||
        widget.videoUrl != oldWidget.videoUrl) {
      _refreshFilterMeta();
    }
    final clipsChanged = !listEquals(
      widget.mergedClipPaths,
      oldWidget.mergedClipPaths,
    );
    final mediaChanged = widget.videoUrl != oldWidget.videoUrl ||
        clipsChanged ||
        widget.reelId != oldWidget.reelId;
    if (mediaChanged) {
      _logDebugInfo();
      _currentClipIndex = 0;
      // Detach safely — never killNow (that stops the active neighbor's BGM)
      // and never dispose while VideoPlayer is still painted.
      unawaited(_reloadMedia());
    } else if (widget.isActive != oldWidget.isActive ||
        widget.preloadNext != oldWidget.preloadNext ||
        widget.preloadPrev != oldWidget.preloadPrev ||
        widget.forcePaused != oldWidget.forcePaused) {
      final active = _activeController;
      if (widget.isActive) {
        _hasError = false;
        if (active == null) {
          // If a pre-warm init is still running it will play on completion.
          if (!_isInitializing) _initVideo();
        } else if (_isInitialized) {
          if (widget.forcePaused) {
            _stopStallWatch();
            active.pause();
            _syncBgm(play: false);
          } else if (!oldWidget.isActive ||
              (oldWidget.forcePaused && !widget.forcePaused)) {
            // Swiped onto reel OR back from Share/Comments — start from beginning.
            unawaited(active.setVolume(_videoVolume));
            unawaited(_resetToStart(thenPlay: true));
          } else {
            if (widget.playbackSpeed != 1.0) {
              try {
                active.setPlaybackSpeed(widget.playbackSpeed);
              } catch (_) {}
            }
            unawaited(_playVideoWithBgm(active));
          }
        }
      } else if (widget.preloadNext || widget.preloadPrev) {
        _stopStallWatch();
        unawaited(ReelBgmPlaybackService.deactivate(_bgmReelKey));
        if (active != null && _isInitialized) {
          if (oldWidget.isActive) {
            unawaited(_resetToStart(thenPlay: false));
          } else {
            unawaited(active.pause());
          }
        } else if (active == null && !_isInitializing) {
          _initVideo();
        }
      } else {
        unawaited(ReelBgmPlaybackService.deactivate(_bgmReelKey));
        if (active != null && _isInitialized) {
          active.pause();
        }
        unawaited(_disposeControllers(safe: true));
      }
    } else if (widget.playbackSpeed != oldWidget.playbackSpeed) {
      unawaited(_applyPlaybackSpeed(widget.playbackSpeed));
    } else if (widget.isActive &&
        (widget.musicUrl != oldWidget.musicUrl ||
            widget.musicStartSeconds != oldWidget.musicStartSeconds ||
            widget.musicCropDuration != oldWidget.musicCropDuration)) {
      unawaited(_activeController?.setVolume(_videoVolume));
      _syncBgm(play: true, forceSeek: true);
    }
    updateKeepAlive();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _publishSeekController();
      }
    });
  }

  Future<void> _applyPlaybackSpeed(double speed) async {
    Future<void> applyTo(VideoPlayerController c) async {
      try {
        await c.setPlaybackSpeed(speed);
      } catch (_) {}
    }

    final active = _activeController;
    if (active != null && active.value.isInitialized) {
      await applyTo(active);
      if (!mounted) return;
      if (widget.isActive && !widget.forcePaused) {
        await _playVideoWithBgm(active);
      }
    }
    for (final c in _clipControllers.values) {
      if (identical(c, active) || !c.value.isInitialized) continue;
      unawaited(applyTo(c));
    }
  }

  Future<VideoPlayerController?> _createAndInitController(String resolvedUrl) async {
    // Free bandwidth / file locks so Full Reel can start after Video Detail.
    VideoCacheManager.cancelPrecache(resolvedUrl);
    return VideoCacheManager.createAndInitController(
      resolvedUrl,
      waitForInFlightDownload: const Duration(milliseconds: 400),
      // Buffer priming play/pause races with swipe dispose and can SIGABRT.
      primeBuffer: false,
    );
  }

  /// Disposes [controller] if the player state was reset while it was being
  /// created, returning true when the caller should bail out.
  bool _discardIfStale(int generation, VideoPlayerController? controller) {
    if (generation == _initGeneration && mounted) return false;
    controller?.dispose();
    return true;
  }

  Future<void> _initVideo() async {
    final generation = _initGeneration;
    // Warm BGM while the video decoder inits so both can start together.
    final bgmWarm = (widget.isActive && !widget.forcePaused && _hasBgm)
        ? _preloadBgmIfNeeded()
        : Future<void>.value();

    if (!_hasMultiClips) {
      final candidates = <String>[
        if (widget.videoUrl.trim().isNotEmpty) widget.videoUrl.trim(),
        ..._effectiveMergedClips,
      ];
      String? resolvedUrl;
      for (final candidate in candidates) {
        resolvedUrl = _resolvePlayableUrl(candidate);
        if (resolvedUrl != null && resolvedUrl.isNotEmpty) break;
      }

      if (resolvedUrl == null || resolvedUrl.isEmpty) {
        if (mounted) {
          setState(() {
            _isInitializing = false;
            _isInitialized = false;
            _hasError = true;
          });
        }
        return;
      }

      debugPrint('=== VIDEO PLAYBACK === Playback videoUrl: $resolvedUrl');
      if (mounted) {
        setState(() {
          _isInitializing = true;
          _hasError = false;
          _showSlowLoading = false;
        });
        _loadingHintTimer?.cancel();
        _loadingHintTimer = Timer(const Duration(milliseconds: 1800), () {
          if (mounted && _isInitializing && !_isInitialized) {
            setState(() => _showSlowLoading = true);
          }
        });
      }

      VideoPlayerController? controller;
      Object? lastError;
      final tried = <String>{};
      for (final candidate in candidates) {
        final url = _resolvePlayableUrl(candidate);
        if (url == null || url.isEmpty || tried.contains(url)) continue;
        tried.add(url);
        resolvedUrl = url;
        try {
          controller = await _createAndInitController(url);
          if (_discardIfStale(generation, controller)) return;
          if (controller != null && controller.value.isInitialized) break;
          try {
            await controller?.dispose();
          } catch (_) {}
          controller = null;
        } catch (e) {
          lastError = e;
          debugPrint('=== VIDEO PLAYBACK === Single player error ($url): $e');
          controller = null;
        }
      }

      if (controller != null && controller.value.isInitialized) {
        _controller = controller;
        controller.addListener(_onVideoControllerUpdate);
        unawaited(controller.setLooping(true));
        unawaited(controller.setVolume(_videoVolume));

        final trimStart = widget.trimStart ?? 0.0;
        if (trimStart > 0) {
          unawaited(controller.seekTo(Duration(milliseconds: (trimStart * 1000).round())));
        }
        if (widget.playbackSpeed != 1.0) {
          unawaited(controller.setPlaybackSpeed(widget.playbackSpeed));
        }
        unawaited(controller.setVolume(_videoVolume));
        unawaited(controller.pause());

        _loadingHintTimer?.cancel();
        if (mounted) {
          setState(() {
            _isInitialized = true;
            _isInitializing = false;
            _hasError = false;
            _showSlowLoading = false;
          });
          _publishSeekController();
        }
        // Don't wait out full BGM preload — picture should start ASAP.
        try {
          await bgmWarm.timeout(const Duration(milliseconds: 400));
        } catch (_) {}
        if (!mounted || generation != _initGeneration) return;
        if (widget.isActive && !widget.forcePaused) {
          final ready = _controller;
          if (ready != null && ready.value.isInitialized) {
            await _playVideoWithBgm(ready);
          }
        }
        debugPrint('=== VIDEO PLAYBACK === Single player initialized: true ($resolvedUrl)');
        return;
      }
      if (lastError != null) {
        debugPrint('=== VIDEO PLAYBACK === All single-player candidates failed: $lastError');
      }

      // Only report the failure if this init is still the current one.
      if (mounted && generation == _initGeneration) {
        setState(() {
          _isInitializing = false;
          _isInitialized = false;
          _hasError = true;
        });
      }
      return;
    }

    // MULTI-CLIP (MERGED) PLAYLIST PATH:
    final clips = _effectiveMergedClips;
    _currentClipIndex = 0;
    if (mounted) {
      setState(() {
        _isInitializing = true;
      });
    }

    // 1. Initialize Clip 0 immediately so playback starts instantly
    final firstUrl = clips.isNotEmpty ? _resolvePlayableUrl(clips[0]) : null;
    if (firstUrl == null || firstUrl.isEmpty) {
      // Broken merge metadata — fall back to primary videoUrl single player.
      debugPrint(
        '=== VIDEO PLAYBACK === Multi-clip first URL missing; falling back to videoUrl',
      );
      if (mounted && generation == _initGeneration) {
        // Force single-path retry using videoUrl only.
        final fallback = _resolvePlayableUrl(widget.videoUrl);
        if (fallback != null && fallback.isNotEmpty) {
          try {
            final c = await _createAndInitController(fallback);
            if (_discardIfStale(generation, c)) return;
            if (c != null && c.value.isInitialized) {
              _controller = c;
              c.addListener(_onVideoControllerUpdate);
              unawaited(c.setLooping(true));
              unawaited(c.setVolume(_videoVolume));
              unawaited(c.pause());
              if (mounted) {
                setState(() {
                  _isInitialized = true;
                  _isInitializing = false;
                  _hasError = false;
                });
                _publishSeekController();
              }
              try {
                await bgmWarm.timeout(const Duration(milliseconds: 400));
              } catch (_) {}
              if (!mounted || generation != _initGeneration) return;
              if (widget.isActive && !widget.forcePaused) {
                final ready = _controller;
                if (ready != null && ready.value.isInitialized) {
                  await _playVideoWithBgm(ready);
                }
              }
              return;
            }
          } catch (e) {
            debugPrint('=== VIDEO PLAYBACK === videoUrl fallback failed: $e');
          }
        }
        setState(() {
          _isInitializing = false;
          _isInitialized = false;
          _hasError = true;
        });
      }
      return;
    }

    try {
      final c0 = await _createAndInitController(firstUrl);
      if (_discardIfStale(generation, c0)) return;
      if (c0 != null && c0.value.isInitialized) {
        _clipControllers[0] = c0;
        c0.addListener(_onVideoControllerUpdate);
        c0.setLooping(false);
        c0.setVolume(_videoVolume);

        // Mount VideoPlayer immediately on screen!
        if (mounted) {
          setState(() {
            _isInitialized = true;
            _isInitializing = false;
          });
          _publishSeekController();
        }

        if (widget.playbackSpeed != 1.0) {
          unawaited(c0.setPlaybackSpeed(widget.playbackSpeed));
        }
        unawaited(c0.pause());
        try {
          await bgmWarm.timeout(const Duration(milliseconds: 400));
        } catch (_) {}
        if (!mounted || generation != _initGeneration) return;
        if (widget.isActive && !widget.forcePaused) {
          final ready = _clipControllers[0];
          if (ready != null && ready.value.isInitialized) {
            await _playVideoWithBgm(ready);
          }
        }
        _startPlaybackTimer();
      } else if (mounted) {
        // Don't leave the spinner up forever; offer the retry button.
        setState(() {
          _isInitializing = false;
          _isInitialized = false;
          _hasError = true;
        });
        return;
      }
    } catch (e) {
      debugPrint('Error initializing first clip: $e');
      if (mounted && generation == _initGeneration) {
        setState(() {
          _isInitializing = false;
          _isInitialized = false;
          _hasError = true;
        });
      }
      return;
    }

    // Bail if this reel was reset (scrolled away) while clip 0 was loading.
    if (!mounted || generation != _initGeneration) return;

    // Preload next 1–2 clips into decoders for seamless handoff.
    final preloadCount = clips.length >= 3 ? 2 : (clips.length > 1 ? 1 : 0);
    for (int i = 1; i <= preloadCount; i++) {
      final nextUrl = _resolvePlayableUrl(clips[i]);
      if (nextUrl != null && nextUrl.isNotEmpty) {
        unawaited(_preloadClip(i, nextUrl));
      }
    }
    // Disk-cache the rest in background (no extra decoders).
    for (int i = preloadCount + 1; i < clips.length; i++) {
      final clipUrl = _resolvePlayableUrl(clips[i]);
      if (clipUrl != null && clipUrl.isNotEmpty) {
        unawaited(VideoCacheManager.precacheVideo(clipUrl));
      }
    }
  }

  Future<void> _preloadClip(int index, String url) async {
    final generation = _initGeneration;
    try {
      final c = await _createAndInitController(url);
      if (_discardIfStale(generation, c)) return;
      if (c != null && c.value.isInitialized) {
        c.setLooping(false);
        c.setVolume(_videoVolume);
        if (widget.playbackSpeed != 1.0) {
          try {
            await c.setPlaybackSpeed(widget.playbackSpeed);
          } catch (_) {}
        }
        await c.pause();
        await c.seekTo(Duration.zero);
        if (_discardIfStale(generation, c)) return;
        _clipControllers[index] = c;
        debugPrint('Preloaded clip #$index successfully: $url');
      }
    } catch (e) {
      debugPrint('Error preloading clip #$index ($url): $e');
    }
  }

  void _warmStartUpcomingClip(int durMs, int posMs) {
    if (!_hasMultiClips || _isSwitchingClip || _nextClipWarmStarted) return;
    if (!widget.isActive || widget.forcePaused) return;
    final warmLead = (320 * widget.playbackSpeed).clamp(220, 500).round();
    if (durMs <= 0 || posMs < durMs - warmLead) return;
    final clips = _effectiveMergedClips;
    final nextIndex = (_currentClipIndex + 1) % clips.length;
    final next = _clipControllers[nextIndex];
    if (next == null || !next.value.isInitialized) return;
    _nextClipWarmStarted = true;
    // Seek+pause only — never play() the next clip while current is live.
    // Dual ExoPlayer decode was starving the active stream mid-play.
    try {
      unawaited(next.pause());
      if (next.value.position.inMilliseconds > 40) {
        unawaited(next.seekTo(Duration.zero));
      }
    } catch (_) {}
  }

  void _startPlaybackTimer() {
    _playbackTimer?.cancel();
    if (!_hasMultiClips) return;
    _playbackTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted || !_hasMultiClips || !widget.isActive) {
        return;
      }
      if (!_isSwitchingClip) {
        _publishSeekController();
      }
      if (_isSwitchingClip) return;
      final controller = _activeController;
      if (controller != null && controller.value.isInitialized) {
        final posMs = controller.value.position.inMilliseconds;
        final durMs = controller.value.duration.inMilliseconds;
        final isPlaying = controller.value.isPlaying;
        final isCompleted = controller.value.isCompleted;
        final leadMargin = (90 * widget.playbackSpeed).clamp(60, 220).round();
        _warmStartUpcomingClip(durMs, posMs);

        if (durMs > 0 && (isCompleted || posMs >= durMs - leadMargin || (!isPlaying && posMs >= durMs - (leadMargin + 80) && posMs > 0))) {
          _advanceToNextClip();
        }
      }
    });
  }

  void _onVideoControllerUpdate() {
    final controller = _activeController;
    if (controller == null || !mounted || _isSwitchingClip) return;

    // Covered by Share/Comments/etc. — keep video+music hard-stopped.
    // Only forcePaused owns the video pause. A leaked navigation lock must not
    // freeze the player after Rating / overlays (see _closeRating unlock).
    if (widget.forcePaused) {
      _stopStallWatch();
      if (controller.value.isPlaying) {
        unawaited(controller.pause());
      }
      ReelBgmPlaybackService.killNow();
      return;
    }

    if (widget.isActive) {
      _publishSeekController(force: false);
      if (_stallWatchTimer == null) _startStallWatch();
      if (controller.value.isBuffering) {
        VideoCacheManager.cancelAllPrecachesExcept(widget.videoUrl);
      }
      if (_hasBgm && !widget.userPaused) {
        final isVideoReady =
            controller.value.isPlaying && !controller.value.isBuffering;
        if (!isVideoReady) {
          if (!_bgmPausedForBuffering) {
            _bgmPausedForBuffering = true;
            ReelBgmPlaybackService.killNow();
            unawaited(ReelBgmPlaybackService.pause());
          }
        } else if (_bgmPausedForBuffering) {
          _bgmPausedForBuffering = false;
          _syncBgm(play: true, forceSeek: true);
        }
      }
    }

    final trimStart = widget.trimStart ?? 0.0;
    final trimEnd = widget.trimEnd;
    final posMs = controller.value.position.inMilliseconds;
    final durMs = controller.value.duration.inMilliseconds;

    // Native setLooping(true) wrap — keep music with the slider/video restart.
    if (!_hasMultiClips) {
      _maybeResyncBgmOnVideoLoop(posMs, durMs);
    }

    // Smooth bounded looping for trimmed reels:
    // Only seek back to trimStart when playback has genuinely reached or exceeded trimEnd
    if (trimEnd != null && trimEnd > trimStart && !_hasMultiClips) {
      final startMs = (trimStart * 1000).round();
      final endMs = (trimEnd * 1000).round();

      if (!_isSeekingToStart && posMs >= endMs - 50 && posMs > startMs + 300) {
        _isSeekingToStart = true;
        controller.seekTo(Duration(milliseconds: startMs)).then((_) {
          if (mounted) {
            Future.delayed(const Duration(milliseconds: 150), () {
              if (mounted) _isSeekingToStart = false;
            });
            // Seek often clears isPlaying — always resume if reel is live.
            if (widget.isActive && !widget.forcePaused && !widget.userPaused) {
              unawaited(controller.play());
            }
            // Trim loop: video went back to start — music must too.
            _lastVideoPosMs = startMs;
            _syncBgm(play: true, forceSeek: true);
          }
        }).catchError((_) {
          if (mounted) _isSeekingToStart = false;
        });
      }
    }

    if (_hasMultiClips && widget.isActive && !widget.forcePaused) {
      final isPlaying = controller.value.isPlaying;
      final isCompleted = controller.value.isCompleted;
      final leadMargin = (90 * widget.playbackSpeed).clamp(60, 220).round();
      _warmStartUpcomingClip(durMs, posMs);
      if (durMs > 0 && (isCompleted || posMs >= durMs - leadMargin || (!isPlaying && posMs >= durMs - (leadMargin + 80) && posMs > 0))) {
        _advanceToNextClip();
      }
    }
  }

  Future<void> _advanceToNextClip() async {
    final clips = _effectiveMergedClips;
    if (_isSwitchingClip || clips.isEmpty || !_hasMultiClips) return;
    _isSwitchingClip = true;

    final oldIndex = _currentClipIndex;
    final nextIndex = (_currentClipIndex + 1) % clips.length;
    final oldController = _clipControllers[oldIndex];
    var nextController = _clipControllers[nextIndex];

    try {
      if (nextController == null || !nextController.value.isInitialized) {
        final nextUrl = _resolvePlayableUrl(clips[nextIndex]);
        if (nextUrl != null && nextUrl.isNotEmpty) {
          nextController = await _createAndInitController(nextUrl);
          if (nextController != null && mounted) {
            nextController.setLooping(false);
            nextController.setVolume(_videoVolume);
            try {
              await nextController.seekTo(Duration.zero);
            } catch (_) {}
            _clipControllers[nextIndex] = nextController;
          }
        }
      }

      if (nextController != null && nextController.value.isInitialized && mounted) {
        oldController?.removeListener(_onVideoControllerUpdate);

        nextController.removeListener(_onVideoControllerUpdate);
        nextController.addListener(_onVideoControllerUpdate);
        nextController.setLooping(false);
        nextController.setVolume(_videoVolume);
        if (widget.playbackSpeed != 1.0) {
          try {
            unawaited(nextController.setPlaybackSpeed(widget.playbackSpeed));
          } catch (_) {}
        }

        // Prefer already-warm playing next clip; only kick play if still paused.
        if (widget.isActive && !widget.forcePaused) {
          if (!nextController.value.isPlaying) {
            try {
              if (nextController.value.position.inMilliseconds > 80) {
                unawaited(nextController.seekTo(Duration.zero));
              }
            } catch (_) {}
            unawaited(nextController.play());
          }
        }

        _currentClipIndex = nextIndex;
        _nextClipWarmStarted = false;
        if (mounted) {
          // Lightweight rebuild — VideoPlayers stay mounted in the stack.
          setState(() {});
          _publishSeekController(force: true);
        }

        // Mid-playlist handoff: keep music flowing. Playlist wrap (last→first):
        // restart music with the video/slider from the beginning.
        if (_hasBgm && widget.isActive && !widget.forcePaused) {
          if (nextIndex == 0 && oldIndex == clips.length - 1 && clips.length > 1) {
            _lastVideoPosMs = 0;
            _syncBgm(play: true, forceSeek: true);
          } else {
            ReelBgmPlaybackService.ensurePlaying(reelId: _bgmReelKey);
          }
        } else if (widget.forcePaused || !widget.isActive) {
          unawaited(ReelBgmPlaybackService.pause());
        }

        unawaited(oldController?.pause());
        unawaited(oldController?.seekTo(Duration.zero));

        // Prime next-next clip for continuous smooth play.
        final upcomingIndex = (nextIndex + 1) % clips.length;
        final upcomingController = _clipControllers[upcomingIndex];
        if (upcomingController != null && upcomingController.value.isInitialized) {
          if (widget.playbackSpeed != 1.0) {
            try {
              unawaited(upcomingController.setPlaybackSpeed(widget.playbackSpeed));
            } catch (_) {}
          }
          unawaited(upcomingController.seekTo(Duration.zero));
        } else {
          final upcomingUrl = _resolvePlayableUrl(clips[upcomingIndex]);
          if (upcomingUrl != null && upcomingUrl.isNotEmpty) {
            unawaited(_preloadClip(upcomingIndex, upcomingUrl));
          }
        }
        // Also warm +2 when playlist is long enough.
        if (clips.length > 2) {
          final warmIndex = (nextIndex + 2) % clips.length;
          if (_clipControllers[warmIndex] == null) {
            final warmUrl = _resolvePlayableUrl(clips[warmIndex]);
            if (warmUrl != null && warmUrl.isNotEmpty) {
              unawaited(_preloadClip(warmIndex, warmUrl));
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Error advancing reel clip: $e');
    } finally {
      Future.delayed(const Duration(milliseconds: 40), () {
        if (mounted) _isSwitchingClip = false;
      });
    }
  }

  Future<void> _reloadMedia() async {
    await _disposeControllers(safe: true);
    if (!mounted) return;
    if (_shouldHoldPlayer) {
      await _initVideo();
    }
  }

  /// Disposes players. When [safe] is true, detaches from the tree first and
  /// disposes on the next frame — avoids native "No active player" crashes.
  Future<void> _disposeControllers({bool safe = false}) async {
    final notifier = widget.seekController;
    final current = notifier?.value;
    if (notifier != null &&
        current != null &&
        (identical(current.controller, _controller) ||
            identical(current.controller, _activeController) ||
            _clipControllers.values.any((c) => identical(current.controller, c)))) {
      notifier.value = null;
    }
    // Only silence BGM if THIS reel owned it — never killNow here or a
    // preloaded neighbor dispose would cut the active reel's music.
    _syncBgm(play: false);
    _initGeneration++;
    _loadingHintTimer?.cancel();
    _loadingHintTimer = null;
    _showSlowLoading = false;
    _playbackTimer?.cancel();
    _playbackTimer = null;
    _stopStallWatch();

    final oldController = _controller;
    final oldClips = Map<int, VideoPlayerController>.from(_clipControllers);
    _controller = null;
    _clipControllers.clear();
    _isInitialized = false;
    _isInitializing = false;

    oldController?.removeListener(_onVideoControllerUpdate);
    for (final c in oldClips.values) {
      c.removeListener(_onVideoControllerUpdate);
    }

    if (safe && mounted) {
      setState(() {});
      await Future<void>.delayed(Duration.zero);
      await WidgetsBinding.instance.endOfFrame;
    }

    try {
      await oldController?.pause();
    } catch (_) {}
    try {
      await oldController?.dispose();
    } catch (_) {}
    for (final c in oldClips.values) {
      try {
        await c.pause();
      } catch (_) {}
      try {
        await c.dispose();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _playbackTimer?.cancel();
    _loadingHintTimer?.cancel();
    _stopStallWatch();
    _initGeneration++;
    _syncBgm(play: false);
    // Detach first; dispose AFTER this frame so VideoPlayer is unmounted.
    // Sync dispose here caused intermittent native "No active player" crashes.
    final oldController = _controller;
    final oldClips = List<VideoPlayerController>.from(_clipControllers.values);
    _controller = null;
    _clipControllers.clear();
    _isInitialized = false;
    _isInitializing = false;
    oldController?.removeListener(_onVideoControllerUpdate);
    for (final c in oldClips) {
      c.removeListener(_onVideoControllerUpdate);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await oldController?.pause();
      } catch (_) {}
      try {
        await oldController?.dispose();
      } catch (_) {}
      for (final c in oldClips) {
        try {
          await c.pause();
        } catch (_) {}
        try {
          await c.dispose();
        } catch (_) {}
      }
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Stack(
        fit: StackFit.expand,
        children: [
          // 1. Thumbnail Image Preview (shown initially as background/preview)
          if (widget.thumbnailUrl.trim().isNotEmpty &&
              widget.thumbnailUrl.trim() != 'null')
            _withRecordingFilter(
              AppImage(
                url: widget.thumbnailUrl,
                videoUrl: widget.videoUrl,
                fit: BoxFit.cover,
                isVideo: true,
              ),
            )
          else
            const ColoredBox(color: Color(0xFF140A28)),

          // 2. Loading overlay only if init is actually slow (thumbnail stays visible).
          if (_showSlowLoading && _isInitializing && !_isInitialized)
            const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white70),
                  strokeWidth: 2.2,
                ),
              ),
            ),

          // 3. Actual Video Player View
          // Multi-clip: keep current + next mounted so handoff does not remount textures.
          if (_isInitialized) _buildActiveVideoLayer(),

          // 4. Play / Pause Overlay Icon (Only when user explicitly paused)
          if (_isInitialized &&
              _activeController != null &&
              widget.userPaused &&
              !_activeController!.value.isPlaying)
            Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black.withValues(alpha: 0.45),
                  border: Border.all(
                      color: Colors.white.withValues(alpha: 0.8), width: 2),
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 40,
                ),
              ),
            ),

          // 4c. Error Retry Overlay
          if (_hasError && widget.isActive && !_isInitialized && !_isInitializing)
            Center(
              child: GestureDetector(
                onTap: _initVideo,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: Colors.white38),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.refresh_rounded, color: Colors.white, size: 20),
                      SizedBox(width: 8),
                      Text(
                        'Tap to reload video',
                        style: TextStyle(
                          fontFamily: 'Inter',
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
    );
  }
}

class _ReelSeekInfo {
  const _ReelSeekInfo({
    required this.reelKey,
    required this.controller,
    required this.positionMs,
    required this.durationMs,
    this.seekToProgress,
  });

  final String reelKey;
  final VideoPlayerController controller;
  final int positionMs;
  final int durationMs;
  final Future<void> Function(double progress)? seekToProgress;

  double get progress {
    if (durationMs <= 0) return 0;
    return (positionMs / durationMs).clamp(0.0, 1.0);
  }

  void pause() {
    try {
      controller.pause();
    } catch (_) {}
  }

  Future<void> play() async {
    try {
      await controller.play();
    } catch (_) {}
  }
}

class _InstagramSeekBar extends StatefulWidget {
  const _InstagramSeekBar({
    super.key,
    required this.seek,
    required this.enabled,
    this.onScrubStart,
    this.onScrubEnd,
  });

  final _ReelSeekInfo seek;
  final bool enabled;
  final VoidCallback? onScrubStart;
  final VoidCallback? onScrubEnd;

  @override
  State<_InstagramSeekBar> createState() => _InstagramSeekBarState();
}

class _InstagramSeekBarState extends State<_InstagramSeekBar> {
  bool _dragging = false;
  double? _dragValue;

  double _progressFromSeek() => widget.seek.progress;

  Future<void> _seekTo(double t) async {
    final seekFn = widget.seek.seekToProgress;
    if (seekFn != null) {
      await seekFn(t.clamp(0.0, 1.0));
      return;
    }
    final c = widget.seek.controller;
    final dur = widget.seek.durationMs > 0
        ? widget.seek.durationMs
        : c.value.duration.inMilliseconds;
    if (dur <= 0) return;
    final ms = (t.clamp(0.0, 1.0) * dur).round();
    try {
      await c.seekTo(Duration(milliseconds: ms));
    } catch (_) {}
  }

  void _handleDragStart(DragStartDetails details, double width) {
    if (!widget.enabled || width <= 0) return;
    setState(() {
      _dragging = true;
      _dragValue = (details.localPosition.dx / width).clamp(0.0, 1.0);
    });
    widget.onScrubStart?.call();
    unawaited(_seekTo(_dragValue!));
  }

  void _handleDragUpdate(DragUpdateDetails details, double width) {
    if (!_dragging || width <= 0) return;
    setState(() {
      _dragValue = (details.localPosition.dx / width).clamp(0.0, 1.0);
    });
    unawaited(_seekTo(_dragValue!));
  }

  void _handleDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    final value = _dragValue ?? _progressFromSeek();
    setState(() {
      _dragging = false;
      _dragValue = null;
    });
    unawaited(() async {
      await _seekTo(value);
      widget.onScrubEnd?.call();
    }());
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) => _handleDragStart(d, width),
          onHorizontalDragUpdate: (d) => _handleDragUpdate(d, width),
          onHorizontalDragEnd: _handleDragEnd,
          onTapUp: widget.enabled
              ? (d) {
                  final t = (d.localPosition.dx / width).clamp(0.0, 1.0);
                  unawaited(() async {
                    await _seekTo(t);
                    widget.onScrubEnd?.call();
                  }());
                }
              : null,
          child: SizedBox(
            height: 20,
            width: double.infinity,
            child: Align(
              alignment: Alignment.topCenter,
              child: Builder(
                builder: (context) {
                  final progress = _dragging
                      ? (_dragValue ?? 0)
                      : _progressFromSeek();
                  final barHeight = _dragging ? 6.0 : 3.5;
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 80),
                    height: barHeight,
                    width: double.infinity,
                    color: Colors.white.withValues(alpha: 0.28),
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: progress,
                      child: Container(
                        color: Colors.white.withValues(alpha: 0.92),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class _FeedItem {
  const _FeedItem.reel(this.reel)
      : isAd = false,
        isBannerAd = false,
        isNativeAd = false;

  const _FeedItem.bannerAd()
      : reel = null,
        isAd = true,
        isBannerAd = true,
        isNativeAd = false;

  const _FeedItem.nativeAd()
      : reel = null,
        isAd = true,
        isBannerAd = false,
        isNativeAd = true;

  final Map<String, dynamic>? reel;
  final bool isAd;
  final bool isBannerAd;
  final bool isNativeAd;
}

class _ActionBtn extends StatelessWidget {
  const _ActionBtn({
    required this.icon,
    required this.count,
    this.active = false,
    this.rateStyle = false,
    this.muted = false,
    required this.onTap,
  });

  final IconData icon;
  final String count;
  final bool active;
  final bool rateStyle;
  final bool muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: rateStyle ? AppGradients.button : null,
              color: rateStyle
                  ? null
                  : (muted
                      ? Colors.grey.withValues(alpha: 0.35)
                      : Colors.black.withValues(alpha: 0.4)),
              border: Border.all(
                color: rateStyle
                    ? const Color(0xFFFF5487)
                    : (muted
                        ? Colors.white.withValues(alpha: 0.2)
                        : Colors.white.withValues(alpha: 0.25)),
              ),
            ),
            child: Icon(
              icon,
              size: 22,
              color: muted
                  ? Colors.white54
                  : (active
                      ? (icon == Icons.favorite ? const Color(0xFFFF3D77) : Colors.white)
                      : Colors.white),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            count,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: muted
                  ? Colors.white54
                  : (active ? const Color(0xFFFF5487) : Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.icon,
    required this.text,
    this.muted = false,
  });

  final IconData icon;
  final String text;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    return Row(
      children: [
        Icon(
          icon,
          size: 13,
          color: muted ? Colors.white70 : const Color(0xFFFF5487),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: muted ? FontWeight.w500 : FontWeight.w700,
              color: muted ? Colors.white70 : Colors.white,
            ),
          ),
        ),
      ],
    );
  }
}

class _AdReelCard extends StatelessWidget {
  const _AdReelCard();

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        AppNetworkImage(
          url:
              'https://images.unsplash.com/photo-1519389950473-47ba0277781c?w=700&h=1200&q=80&auto=format&fit=crop',
          fit: BoxFit.cover,
          alt: 'ad',
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                const Color(0x590A0514),
                const Color(0xEB06030E),
              ],
            ),
          ),
        ),
        Positioned(
          top: 68,
          left: 18,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(999),
            ),
            child: const Text(
              'Ad',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: Color(0xFF170B33),
              ),
            ),
          ),
        ),
        Positioned(
          left: 18,
          right: 18,
          bottom: 96,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Go Prime — Ad-Free Viewing',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 19,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Remove ads and get the diamond badge',
                style: TextStyle(
                  fontSize: 12.5,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                decoration: BoxDecoration(
                  gradient: AppGradients.button,
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFFF3D77).withValues(alpha: 0.35),
                      blurRadius: 16,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: const Text(
                  'Upgrade Now',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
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

String _formatCount(int count) {
  if (count >= 1000000) {
    final val = count / 1000000;
    return '${val.toStringAsFixed(1).replaceAll('.0', '')}M';
  }
  if (count >= 1000) {
    final val = count / 1000;
    return '${val.toStringAsFixed(1).replaceAll('.0', '')}K';
  }
  return count.toString();
}

