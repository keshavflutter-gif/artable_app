import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:artable_app/app/theme/app_colors.dart';
import 'package:artable_app/app/theme/app_gradients.dart';
import 'package:artable_app/app/theme/app_text_styles.dart';
import 'package:artable_app/features/studio/presentation/bloc/studio_cubit.dart';
import 'package:artable_app/features/studio/data/services/studio_music_playback_service.dart';
import 'package:artable_app/data/datasources/music_api_service.dart';
import 'package:artable_app/features/auth/presentation/bloc/auth_cubit.dart';
import 'package:artable_app/features/music/data/repositories/music_repository.dart';
import 'package:artable_app/core/widgets/app_network_image.dart';
import 'package:artable_app/core/widgets/app_screen_header.dart';
import 'package:artable_app/core/widgets/gradient_button.dart';
import 'package:artable_app/features/studio/presentation/widgets/song_trimmer_sheet.dart';

class StudioMusicScreen extends StatefulWidget {
  const StudioMusicScreen({super.key, this.challengeId});

  final String? challengeId;

  @override
  State<StudioMusicScreen> createState() => _StudioMusicScreenState();
}

class _StudioMusicScreenState extends State<StudioMusicScreen>
    with WidgetsBindingObserver {
  List<FreeToUseTrack> _tracks = [];
  bool _isRefreshing = false;
  bool _isInitialLoad = true;
  String? _loadError;
  String _activeCategory = 'All';
  String _query = '';
  String? _playingTrackId;
  final _likedIds = <String>{};
  static const _likedPrefsKey = 'studio_liked_music_ids';

  List<FreeToUseTrack> _libraryTracks = [];
  bool _isLoadingLibrary = false;
  String? _libraryError;
  MusicRepository? _musicRepo;

  AudioPlayer? _audioPlayer;
  StreamSubscription<PlayerState>? _playerStateSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initAudioPlayer();
    final cached = MusicApiService.cachedTracks;
    _tracks = (cached != null && cached.isNotEmpty)
        ? cached
        : MusicApiService.fallbackTracks;
    _isInitialLoad = false;
    unawaited(_loadSavedLikes());
    _loadTracks();
    unawaited(_loadLibraryTracks());
  }

  Future<void> _loadSavedLikes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedList = prefs.getStringList(_likedPrefsKey) ?? const [];
      if (!mounted || savedList.isEmpty) return;
      setState(() {
        _likedIds.addAll(savedList);
      });
    } catch (_) {}
  }

  Future<void> _persistLikes() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_likedPrefsKey, _likedIds.toList());
    } catch (_) {}
  }

  Future<void> _toggleLikeTrack(FreeToUseTrack track) async {
    final wasLiked = _likedIds.contains(track.id);
    setState(() {
      if (wasLiked) {
        _likedIds.remove(track.id);
      } else {
        _likedIds.add(track.id);
      }
    });
    unawaited(_persistLikes());

    if (!track.id.startsWith('lib_')) return;
    final rawId = track.id.substring(4).trim();
    if (rawId.isEmpty) return;

    try {
      String? sessionToken;
      String? refreshToken;
      try {
        final auth = context.read<AuthCubit>();
        sessionToken = auth.sessionToken;
        refreshToken = auth.refreshToken;
      } catch (_) {}

      final serverSaved = await _repository().toggleSaveMusic(
        id: rawId,
        sessionToken: sessionToken,
        refreshToken: refreshToken,
      );
      if (!mounted || serverSaved == null) return;
      setState(() {
        if (serverSaved) {
          _likedIds.add(track.id);
        } else {
          _likedIds.remove(track.id);
        }
      });
      unawaited(_persistLikes());
    } catch (_) {}
  }

  void _initAudioPlayer() {
    _audioPlayer = AudioPlayer();
    _playerStateSub = _audioPlayer?.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        if (mounted) {
          setState(() {
            _playingTrackId = null;
          });
        }
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      try {
        _audioPlayer?.pause();
      } catch (_) {}
      if (mounted && _playingTrackId != null) {
        setState(() => _playingTrackId = null);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _playerStateSub?.cancel();
    try {
      _audioPlayer?.stop();
      _audioPlayer?.dispose();
    } catch (_) {}
    _audioPlayer = null;
    super.dispose();
  }

  MusicRepository _repository() {
    if (_musicRepo != null) return _musicRepo!;
    try {
      final auth = context.read<AuthCubit>();
      return _musicRepo = MusicRepository(
        onTokensRefreshed: auth.applyRefreshedTokens,
        onSessionRefreshFailed: auth.handleSessionRefreshFailed,
      );
    } catch (_) {
      return _musicRepo = MusicRepository();
    }
  }

  Future<void> _loadLibraryTracks({bool forceRefresh = false}) async {
    if (_isLoadingLibrary) return;
    if (_libraryTracks.isNotEmpty && !forceRefresh) return;

    if (mounted) {
      setState(() {
        _isLoadingLibrary = true;
        _libraryError = null;
      });
    }

    try {
      String? sessionToken;
      String? refreshToken;
      try {
        final auth = context.read<AuthCubit>();
        sessionToken = auth.sessionToken;
        refreshToken = auth.refreshToken;
      } catch (_) {}

      final items = await _repository().getMusic(
        sessionToken: sessionToken,
        refreshToken: refreshToken,
      );

      final apiSavedIds = <String>{};
      final apiUnsavedIds = <String>{};
      final converted = items.map((m) {
        // Prefix ids so library tracks never collide with FreeToUse catalog ids.
        // Default duration when API omits it — duration 0 crashes selection/clamp.
        final rawId = m.id.trim();
        final id = rawId.isEmpty
            ? 'lib_${m.title.hashCode}'
            : (rawId.startsWith('lib_') ? rawId : 'lib_$rawId');
        if (m.saved) {
          apiSavedIds.add(id);
        } else {
          apiUnsavedIds.add(id);
        }
        return FreeToUseTrack(
          id: id,
          title: m.title,
          artist: m.artist,
          duration: m.duration > 0 ? m.duration : 180.0,
          coverUrl: m.coverUrl,
          audioUrl: m.audioUrl,
          waveform: m.waveform,
          category: 'Music Library',
        );
      }).toList();

      if (mounted) {
        setState(() {
          _libraryTracks = converted;
          _likedIds.removeAll(apiUnsavedIds);
          _likedIds.addAll(apiSavedIds);
          _isLoadingLibrary = false;
        });
        unawaited(_persistLikes());
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingLibrary = false;
          _libraryError = 'Failed to load music library.';
        });
      }
    }
  }

  Future<void> _loadTracks({bool forceRefresh = false}) async {
    final hasVisibleTracks = _tracks.isNotEmpty;
    if (mounted) {
      setState(() {
        _isRefreshing = !hasVisibleTracks;
        _loadError = null;
      });
    }

    if (forceRefresh) {
      unawaited(_loadLibraryTracks(forceRefresh: true));
    }

    try {
      final fetched = await MusicApiService.fetchTracks(forceRefresh: forceRefresh);
      if (mounted) {
        setState(() {
          _tracks = fetched;
          _isRefreshing = false;
          _isInitialLoad = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = 'Failed to load music. Tap retry.';
          _isRefreshing = false;
          _isInitialLoad = false;
        });
      }
    }
  }

  List<String> get _categories {
    final cats = {'All', 'Music Library', 'Ambient', 'Chill', 'Easy Listening', 'Pop'};
    for (final t in _tracks) {
      if (t.category.isNotEmpty &&
          t.category != 'All' &&
          t.category.toLowerCase() != 'music library') {
        cats.add(t.category);
      }
    }
    return cats.toList();
  }

  List<FreeToUseTrack> get _filtered {
    final isLibrary = _activeCategory.toLowerCase() == 'music library';
    final isAll = _activeCategory == 'All';
    // Admin-uploaded library tracks first in All; FreeToUse catalog after.
    final source = isLibrary
        ? _libraryTracks
        : isAll
            ? <FreeToUseTrack>[..._libraryTracks, ..._tracks]
            : _tracks;
    return source.where((t) {
      final matchesQuery = _query.isEmpty ||
          t.title.toLowerCase().contains(_query.toLowerCase()) ||
          t.artist.toLowerCase().contains(_query.toLowerCase()) ||
          t.category.toLowerCase().contains(_query.toLowerCase());
      final matchesCategory = isAll ||
          isLibrary ||
          t.category.toLowerCase() == _activeCategory.toLowerCase();
      return matchesQuery && matchesCategory;
    }).toList();
  }

  Future<void> _openTrimmer(FreeToUseTrack track) async {
    final audioUrl = track.audioUrl.trim();
    if (audioUrl.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Audio is not available for this track.'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    try {
      await _audioPlayer?.stop();
    } catch (_) {}
    // Stop editor BGM before trimmer preview so old/new tracks don't fight.
    StudioMusicPlaybackService.directPause();
    await StudioMusicPlaybackService.stop();
    if (!mounted) return;
    setState(() => _playingTrackId = null);
    final studio = context.read<StudioCubit>();
    final isCurrentTrack = studio.selectedTrack?.id == track.id;
    // Apply immediately so music sticks even if the trimmer is dismissed.
    // Always re-apply when switching tracks so service invalidates cleanly.
    try {
      studio.setSelectedTrack(
        track,
        start: isCurrentTrack ? studio.musicStartSeconds : 0.0,
        duration: isCurrentTrack
            ? studio.musicCropDuration
            : studio.playbackDurationSeconds,
      );
    } catch (e) {
      debugPrint('setSelectedTrack failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not select "${track.title}". Please try again.'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }
    if (!mounted) return;
    SongTrimmerSheet.show(
      context,
      track: track.duration > 0
          ? track
          : FreeToUseTrack(
              id: track.id,
              title: track.title,
              artist: track.artist,
              duration: 180.0,
              coverUrl: track.coverUrl,
              audioUrl: track.audioUrl,
              waveform: track.waveform,
              category: track.category,
            ),
      initialStart: isCurrentTrack ? studio.musicStartSeconds : 0.0,
      initialDuration: isCurrentTrack
          ? studio.musicCropDuration
          : studio.playbackDurationSeconds,
      popParentOnApply: true,
    );
  }

  Future<void> _togglePlayTrack(FreeToUseTrack track) async {
    final player = _audioPlayer ??= AudioPlayer();
    // Keep editor BGM out of the way while previewing list tracks.
    StudioMusicPlaybackService.directPause();

    if (_playingTrackId == track.id) {
      try {
        await player.pause();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _playingTrackId = null;
        });
      }
      return;
    }

    final audioUrl = track.audioUrl.trim();
    if (audioUrl.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Audio URL is not available for this track.')),
      );
      return;
    }

    final previewId = track.id;
    if (mounted) {
      setState(() {
        _playingTrackId = previewId;
      });
    }
    try {
      await player.stop();
      await player.setUrl(audioUrl);
      // User may have tapped another track (or cancelled) while URL was loading.
      if (!mounted || _playingTrackId != previewId) return;
      await player.play();
    } catch (e) {
      debugPrint('Error playing audio track: $e');
      if (mounted && _playingTrackId == previewId) {
        setState(() {
          _playingTrackId = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedTrack = context.select<StudioCubit, FreeToUseTrack?>(
      (s) => s.state.selectedTrack,
    );
    final cropDuration = context.select<StudioCubit, int>(
      (s) => s.state.musicCropDuration.toInt(),
    );
    final selectedMusic = context.select<StudioCubit, String?>(
      (s) => s.state.selectedMusic,
    );

    final filtered = _filtered;
    final isLibraryActive = _activeCategory.toLowerCase() == 'music library';
    final isAllActive = _activeCategory == 'All';
    final showSkeleton = (_isInitialLoad && _tracks.isEmpty) ||
        ((isLibraryActive || isAllActive) &&
            _isLoadingLibrary &&
            _libraryTracks.isEmpty);

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                const AppScreenHeader(
                  title: 'Add Music',
                ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () async {
                      await Future.wait([
                        _loadTracks(forceRefresh: true),
                        _loadLibraryTracks(forceRefresh: true),
                      ]);
                    },
                    child: CustomScrollView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                          sliver: SliverList(
                            delegate: SliverChildListDelegate([
                              Container(
                                height: 46,
                                padding: const EdgeInsets.symmetric(horizontal: 16),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF6F3FC),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.search,
                                      size: 18,
                                      color: Color(0xFF9E95B4),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: TextField(
                                        style: const TextStyle(
                                          fontSize: 13,
                                          color: Color(0xFF1E1633),
                                          fontWeight: FontWeight.w500,
                                        ),
                                        decoration: const InputDecoration(
                                          filled: false,
                                          hintText: 'Search music',
                                          hintStyle: TextStyle(
                                            fontSize: 13,
                                            color: Color(0xFFB3A9C9),
                                            fontWeight: FontWeight.w400,
                                          ),
                                          border: InputBorder.none,
                                          enabledBorder: InputBorder.none,
                                          focusedBorder: InputBorder.none,
                                          isDense: true,
                                          contentPadding: EdgeInsets.zero,
                                        ),
                                        onChanged: (v) => setState(() => _query = v.trim()),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: _categories.map((cat) {
                                    final active =
                                        _activeCategory.toLowerCase() ==
                                            cat.toLowerCase();
                                    return Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: GestureDetector(
                                        onTap: () {
                                          setState(() => _activeCategory = cat);
                                          if (cat.toLowerCase() == 'music library' &&
                                              _libraryTracks.isEmpty) {
                                            unawaited(_loadLibraryTracks());
                                          }
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 18,
                                            vertical: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            gradient:
                                                active ? AppGradients.button : null,
                                            color: active
                                                ? null
                                                : Colors.white,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            border: active
                                                ? null
                                                : Border.all(
                                                    color: const Color(0xFFEFEBF7),
                                                    width: 1.2,
                                                  ),
                                          ),
                                          child: Text(
                                            cat,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: active
                                                  ? FontWeight.w700
                                                  : FontWeight.w600,
                                              color: active
                                                  ? Colors.white
                                                  : const Color(0xFF6E6485),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                              const SizedBox(height: 16),
                              if ((isLibraryActive ? _libraryError : _loadError) != null) ...[
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: Text(
                                    (isLibraryActive ? _libraryError : _loadError)!,
                                    style: AppTextStyles.hint12.copyWith(
                                      color: AppColors.pink,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ],
                            ]),
                          ),
                        ),
                        if (showSkeleton)
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 22),
                            sliver: SliverList(
                              delegate: SliverChildBuilderDelegate(
                                (context, index) => const _TrackSkeleton(),
                                childCount: 6,
                              ),
                            ),
                          )
                        else if (filtered.isEmpty)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.all(32),
                              child: Text(
                                isLibraryActive
                                    ? (_isLoadingLibrary
                                        ? 'Loading library tracks...'
                                        : (_query.isNotEmpty
                                            ? 'No library tracks found for "$_query".'
                                            : 'No tracks in Music Library yet.'))
                                    : (_isRefreshing
                                        ? 'Loading tracks...'
                                        : (_query.isNotEmpty
                                            ? 'No tracks found for "$_query".'
                                            : 'No tracks found.')),
                                style: AppTextStyles.hint12,
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        else
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              22,
                              0,
                              22,
                              selectedTrack != null ? 110 : 24,
                            ),
                            sliver: SliverList(
                              delegate: SliverChildBuilderDelegate(
                                (context, index) {
                                  final t = filtered[index];
                                  final isSelected = selectedTrack?.id == t.id;
                                  final isPlaying = _playingTrackId == t.id;
                                  final isLiked = _likedIds.contains(t.id);

                                  return _TrackCard(
                                    track: t,
                                    selected: isSelected,
                                    playing: isPlaying,
                                    liked: isLiked,
                                    onPlay: () => _togglePlayTrack(t),
                                    onLike: () => _toggleLikeTrack(t),
                                    onUse: () => _openTrimmer(t),
                                    onSelect: () => _openTrimmer(t),
                                  );
                                },
                                childCount: filtered.length,
                              ),
                            ),
                          ),
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              22,
                              14,
                              22,
                              selectedTrack != null ? 120 : 24,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.info_outline,
                                  size: 13,
                                  color: Color(0xFF9B90B2),
                                ),
                                const SizedBox(width: 6),
                                const Flexible(
                                  child: Text(
                                    'All music is from the Artable music library.',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Color(0xFF9B90B2),
                                      fontWeight: FontWeight.w500,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (selectedTrack != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 10,
                        offset: const Offset(0, -3),
                      ),
                    ],
                    border: const Border(
                      top: BorderSide(color: AppColors.inputBorder),
                    ),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: AppNetworkImage(
                          url: selectedTrack.coverUrl,
                          width: 36,
                          height: 36,
                          alt: selectedTrack.title,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              selectedMusic ??
                                  '${selectedTrack.title} — ${selectedTrack.artist}',
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Cropped: ${cropDuration}s clip',
                              style: const TextStyle(
                                fontSize: 10.5,
                                color: AppColors.purple,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () => _openTrimmer(selectedTrack),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.purple,
                          side: const BorderSide(color: AppColors.purple),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text(
                          'Edit Crop',
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GradientButton(
                        label: 'Use',
                        fullWidth: false,
                        height: 38,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        onPressed: () async {
                          try {
                            await _audioPlayer?.stop();
                            await _audioPlayer?.dispose();
                          } catch (_) {}
                          _audioPlayer = null;
                          // Leave editor free to force-reload the chosen track.
                          // Do not start playback here — edit screen owns BGM.
                          StudioMusicPlaybackService.directPause();
                          await StudioMusicPlaybackService.stop();
                          StudioMusicPlaybackService.invalidateLoadedTrack();
                          if (context.mounted) {
                            context.pop();
                          }
                        },
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TrackSkeleton extends StatelessWidget {
  const _TrackSkeleton();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.inputBorder),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: const Color(0xFFF0ECFA),
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          const SizedBox(width: 10),
          Container(
            width: 32,
            height: 32,
            decoration: const BoxDecoration(
              color: Color(0xFFF5F2FC),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  height: 12,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0ECFA),
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  height: 10,
                  width: 120,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF5F2FC),
                    borderRadius: BorderRadius.circular(6),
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

class _TrackCard extends StatelessWidget {
  const _TrackCard({
    required this.track,
    required this.selected,
    required this.playing,
    required this.liked,
    required this.onPlay,
    required this.onLike,
    required this.onUse,
    required this.onSelect,
  });

  final FreeToUseTrack track;
  final bool selected;
  final bool playing;
  final bool liked;
  final VoidCallback onPlay;
  final VoidCallback onLike;
  final VoidCallback onUse;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onSelect,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? AppColors.purple : const Color(0xFFF1ECFA),
              width: selected ? 1.8 : 1.0,
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: AppNetworkImage(
                  url: track.coverUrl,
                  width: 44,
                  height: 44,
                  alt: track.title,
                ),
              ),
              const SizedBox(width: 10),
              GestureDetector(
                onTap: onPlay,
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: const BoxDecoration(
                    color: Color(0xFFF6F2FC),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    playing ? Icons.pause : Icons.play_arrow,
                    size: 16,
                    color: AppColors.purple,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: Color(0xFF1E1633),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${track.artist} · ${track.formattedDuration}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF9B90B2),
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              GestureDetector(
                onTap: onLike,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    liked ? Icons.favorite : Icons.favorite_border,
                    size: 18,
                    color: liked ? AppColors.pink : const Color(0xFFC0B5D7),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              GestureDetector(
                onTap: onUse,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
                  decoration: BoxDecoration(
                    gradient: selected ? null : AppGradients.button,
                    color: selected ? const Color(0xFFE9E4F7) : null,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    selected ? 'Selected' : 'Use',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppColors.purple : Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
