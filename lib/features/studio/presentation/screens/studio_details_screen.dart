import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import 'package:artable_app/app/theme/app_colors.dart';
import 'package:artable_app/app/theme/app_text_styles.dart';
import 'package:artable_app/features/studio/presentation/bloc/studio_cubit.dart';
import 'package:artable_app/app/routes/app_routes.dart';
import 'package:artable_app/core/utils/studio_video_player_utils.dart';
import 'package:artable_app/core/utils/video_speed_utils.dart';
import 'package:artable_app/core/widgets/app_screen_header.dart';
import 'package:artable_app/core/widgets/secondary_outline_button.dart';
import 'package:artable_app/core/widgets/gradient_button.dart';
import 'package:artable_app/features/studio/presentation/widgets/recorded_video_preview.dart';
import 'package:artable_app/features/studio/presentation/widgets/studio_shared_widgets.dart';
import 'package:artable_app/features/challenges/presentation/bloc/challenges_cubit.dart';
import 'package:artable_app/features/studio/data/services/studio_music_playback_service.dart';
import 'package:artable_app/core/utils/validators.dart';

class StudioDetailsScreen extends StatefulWidget {
  const StudioDetailsScreen({
    super.key,
    this.challengeId,
    this.draftId,
  });

  final String? challengeId;
  final String? draftId;

  @override
  State<StudioDetailsScreen> createState() => _StudioDetailsScreenState();
}

class _StudioDetailsScreenState extends State<StudioDetailsScreen> {
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _hashtagsController = TextEditingController();
  VideoPlayerController? _videoController;
  bool _isVideoInitialized = false;
  bool _videoError = false;
  bool _confirmed = false;
  bool _playing = false;
  late String _categoryId;
  late String _challengeId;
  List<String> _mergedClipPaths = [];
  List<String> _mergedClipFilterIds = [];
  final List<VideoPlayerController> _clipControllers = [];
  int _currentClipIndex = 0;
  bool _isSwitchingClip = false;
  bool _playlistLoadComplete = false;
  bool _waitingForNextClip = false;
  int _playerGen = 0;
  Timer? _playbackTimer;
  int _lastVideoPosMs = 0;
  int _displayPosMs = 0;
  int _displayPosSec = -1;
  bool _isLooping = false;
  bool _userPaused = false;
  bool _saveDraftBusy = false;
  bool _nextClipWarmStarted = false;

  Map<String, dynamic>? get _draft {
    if (widget.draftId == null) return null;
    final studioDrafts = context.read<StudioCubit>().state.drafts;
    for (final d in studioDrafts) {
      if (d['id'] == widget.draftId) return d;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    final studio = context.read<StudioCubit>();
    final challengesCubit = context.read<ChallengesCubit>();
    final draft = _draft;

    final rawChallengeId = (studio.videoChallengeId != null && studio.videoChallengeId!.isNotEmpty)
        ? studio.videoChallengeId!
        : (draft != null
            ? (draft['challengeId']?.toString() ?? '')
            : (widget.challengeId ?? ''));

    _challengeId = Validators.isRealDatabaseId(rawChallengeId) ? rawChallengeId : '';

    if (!challengesCubit.isLoadingCategories) {
      challengesCubit.loadCategories(forceRefresh: true);
    }

    if (Validators.isRealDatabaseId(_challengeId)) {
      final detail = challengesCubit.getChallengeDetail(_challengeId);
      if (detail == null) {
        challengesCubit.loadChallengeDetail(_challengeId).then((loadedDetail) {
          if (!mounted || loadedDetail == null) return;
          final catId = loadedDetail.category?.id;
          if (Validators.isRealDatabaseId(catId)) {
            final resolvedCatId = catId!;
            setState(() => _categoryId = resolvedCatId);
            _loadChallengesForCategory(
              resolvedCatId,
              keepSelectionIfPossible: true,
            );
          }
        });
      } else if (detail.category?.id != null && detail.category!.id.isNotEmpty) {
        _categoryId = detail.category!.id;
      }
    }

    String? catId = studio.videoCategoryId;
    if (catId == _challengeId) {
      catId = null;
    }

    if (Validators.isRealDatabaseId(catId)) {
      _categoryId = catId!;
    } else {
      final detail = challengesCubit.getChallengeDetail(_challengeId);
      if (Validators.isRealDatabaseId(detail?.category?.id)) {
        _categoryId = detail!.category!.id;
      } else if (challengesCubit.categoriesResponse?.data.isNotEmpty == true) {
        final activeCats = challengesCubit.categoriesResponse!.data
            .where((c) => c.isActive && c.liveChallenges > 0)
            .toList();
        _categoryId = activeCats.isNotEmpty ? activeCats.first.id : '';
      } else {
        _categoryId = '';
      }
    }

    // Home → upload has category from API but no challenge yet — load by categoryId.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _bootstrapCategoryAndChallenges();
    });

    _hashtagsController.addListener(() => setState(() {}));
    _titleController.addListener(() => setState(() {}));
    if (draft != null) {
      final studio = context.read<StudioCubit>();
      // Restore filter + music from draft before player starts.
      studio.applyDraftFilterToSession(draft);
      final path = draft['videoPath']?.toString();
      final cubitClips = studio.state.mergedClipPaths;
      if (path != null && path.isNotEmpty && (cubitClips == null || cubitClips.length < 2)) {
        final draftClips = draft['mergedClipPaths'] is List
            ? List<String>.from(draft['mergedClipPaths'] as List)
            : (studio.state.mergedClipPaths ?? <String>[]);
        final draftFilters = draftClips.isNotEmpty
            ? StudioCubit.clipFilterIdsOfDraft(draft, pathCount: draftClips.length)
            : (studio.state.mergedClipFilterIds ?? <String>[]);
        if (draftClips.length > 1) {
          studio.setMergedClipPaths(
            draftClips,
            null,
            draftFilters.isNotEmpty ? draftFilters : null,
          );
        }
        studio.setRecordedVideoPath(
          path,
          mergedClipPaths: draftClips.length > 1 ? draftClips : null,
          clearMergedClips: draftClips.length <= 1,
          resetTrim: false,
        );
      }
    }
    _initVideoPlayer();
  }

  Future<void> _initVideoPlayer() async {
    final studio = context.read<StudioCubit>();
    final draft = _draft;
    final gen = ++_playerGen;

    _playbackTimer?.cancel();
    _playlistLoadComplete = false;
    _waitingForNextClip = false;

    // 1. Synchronously detach old controllers from the UI FIRST
    final oldController = _videoController;
    final oldClips = List<VideoPlayerController>.from(_clipControllers);

      _videoController = null;
    _clipControllers.clear();

    if (mounted) {
      setState(() {
        _isVideoInitialized = false;
        _videoError = false;
        _playing = false;
        _userPaused = false;
        _nextClipWarmStarted = false;
        _displayPosMs = 0;
        _displayPosSec = -1;
      });
    }

    // 2. Safely dispose old controllers now that UI is detached
    for (final c in oldClips) {
      try {
      c.removeListener(_onVideoControllerUpdate);
        c.pause();
      c.dispose();
      } catch (_) {}
    }

    if (oldController != null) {
      try {
        oldController.removeListener(_onVideoControllerUpdate);
        oldController.pause();
        oldController.dispose();
      } catch (_) {}
    }

    final cubitPaths = studio.state.mergedClipPaths != null
        ? List<String>.from(studio.state.mergedClipPaths!)
        : <String>[];
    final draftPaths = (draft != null && draft['mergedClipPaths'] is List)
        ? List<String>.from(draft['mergedClipPaths'] as List)
        : <String>[];
    if (cubitPaths.length >= 2) {
      _mergedClipPaths = cubitPaths;
      _mergedClipFilterIds = studio.state.mergedClipFilterIds != null
          ? List<String>.from(studio.state.mergedClipFilterIds!)
          : (draft != null
              ? StudioCubit.clipFilterIdsOfDraft(draft, pathCount: cubitPaths.length)
              : List<String>.filled(
                  cubitPaths.length,
                  StudioCubit.normalizeFilterId(studio.recordingFilter),
                ));
    } else if (draftPaths.length >= 2) {
      _mergedClipPaths = draftPaths;
      _mergedClipFilterIds = StudioCubit.clipFilterIdsOfDraft(
        draft!,
        pathCount: draftPaths.length,
      );
    } else if (cubitPaths.isNotEmpty) {
      _mergedClipPaths = cubitPaths;
      _mergedClipFilterIds = studio.state.mergedClipFilterIds != null
          ? List<String>.from(studio.state.mergedClipFilterIds!)
          : List<String>.filled(
              cubitPaths.length,
              StudioCubit.normalizeFilterId(studio.recordingFilter),
            );
    } else if (draftPaths.isNotEmpty) {
      _mergedClipPaths = draftPaths;
      _mergedClipFilterIds = StudioCubit.clipFilterIdsOfDraft(
        draft!,
        pathCount: draftPaths.length,
      );
    } else {
      _mergedClipPaths = [];
      _mergedClipFilterIds = [];
    }

    String? path = studio.recordedVideoPath ?? draft?['videoPath']?.toString();
    debugPrint('VIDEO DETAILS PATH: $path');
    debugPrint('VIDEO DETAILS MERGED CLIPS COUNT: ${_mergedClipPaths.length}');

    if (gen != _playerGen || !mounted) return;

    // 1. Prefer clip playlist when multiple clips exist (Mp4Merger often unplayable).
    if (_mergedClipPaths.length > 1) {
      final loaded = await _loadClipPlaylist(studio, gen);
      if (loaded) return;
    }

    // 2. Single recorded / merged file
    bool hasSingleMergedFile = false;
    if (path != null && path.trim().isNotEmpty) {
      final clean = path.replaceFirst('file://', '').trim();
      if (clean.startsWith('http') || File(clean).existsSync()) {
        hasSingleMergedFile = true;
      }
    }

    if (gen != _playerGen || !mounted) return;

    if (hasSingleMergedFile && path != null) {
      debugPrint('StudioDetailsScreen initializing recorded video: $path');
      final controller = await StudioVideoPlayerUtils.initializeRecordedVideo(
        path,
        autoPlay: false,
        loop: true,
      );
      if (mounted && controller != null && controller.value.isInitialized) {
        final hasBgm =
            studio.selectedMusic != null || studio.selectedTrack != null;
        final originalVol = (hasBgm && studio.originalAudioVolume <= 0.001)
            ? 0.0
            : studio.originalAudioVolume.clamp(0.0, 1.0);
        controller.setVolume(originalVol);
        try {
          await controller.setPlaybackSpeed(studio.speedMultiplier);
        } catch (_) {}
        controller.addListener(_onVideoControllerUpdate);
        final trimStart = studio.state.videoTrimStartSeconds;
        if (trimStart > 0) {
          await controller.seekTo(Duration(milliseconds: (trimStart * 1000).round()));
        }
        await controller.play();
        setState(() {
          _videoController = controller;
          _isVideoInitialized = true;
          _videoError = false;
          _playing = true;
          _userPaused = false;
        });

        _startPlaybackTimer();
        _startBgmWhenVideoReady(studio, () => controller.value.position.inMilliseconds);
        return;
      }
      debugPrint('Single file init failed — trying clip list fallback');
    }

    if (gen != _playerGen || !mounted) return;

    // 3. Any remaining clip path(s) as last resort
    if (_mergedClipPaths.isNotEmpty) {
      final loaded = await _loadClipPlaylist(studio, gen);
      if (loaded) return;
    }

    if (mounted) {
      setState(() {
        _isVideoInitialized = false;
        _videoError = true;
        _playing = false;
      });
    }
  }

  Future<VideoPlayerController?> _initDetailsClip(
    String path,
    StudioCubit studio,
  ) async {
    try {
      final c = await StudioVideoPlayerUtils.initializeClipController(
        path,
        autoPlay: false,
        loop: false,
      );
      if (c == null || !c.value.isInitialized) return null;
      try {
        c.setVolume(studio.originalAudioVolume.clamp(0.0, 1.0));
      } catch (_) {}
      try {
        await c.setPlaybackSpeed(studio.speedMultiplier);
      } catch (_) {}
      return c;
        } catch (e) {
      debugPrint('Error initializing details clip $path: $e');
      return null;
    }
  }

  Future<bool> _loadClipPlaylist(StudioCubit studio, int gen) async {
    debugPrint(
      'StudioDetailsScreen loading clip playlist: ${_mergedClipPaths.length} clips',
    );
    if (_mergedClipPaths.isEmpty) return false;

    final first = await _initDetailsClip(_mergedClipPaths.first, studio);
    if (gen != _playerGen || !mounted) {
      try {
        await first?.dispose();
      } catch (_) {}
      return false;
    }
    if (first == null) return false;

    _clipControllers
      ..clear()
      ..add(first);
        _currentClipIndex = 0;
    _playlistLoadComplete = _mergedClipPaths.length <= 1;
    first.addListener(_onVideoControllerUpdate);
    try {
      await first.play();
    } catch (_) {}
    if (gen != _playerGen || !mounted) return false;
          setState(() {
      _videoController = first;
            _isVideoInitialized = true;
      _videoError = false;
            _playing = true;
      _userPaused = false;
          });
          _startPlaybackTimer();
    _startBgmWhenVideoReady(studio, () => first.value.position.inMilliseconds);

    if (_mergedClipPaths.length > 1) {
      unawaited(_preloadRemainingClips(studio, gen));
    }
    return true;
  }

  void _startBgmWhenVideoReady(
    StudioCubit studio,
    int Function() positionMs,
  ) {
    if (studio.selectedMusic == null && studio.selectedTrack == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _userPaused || !_playing) return;
      final c = _videoController;
      if (c == null || !c.value.isInitialized) return;
      // Prefer starting BGM once the video decoder is actually outputting frames.
      if (!c.value.isPlaying) {
        unawaited(c.play());
      }
      unawaited(StudioMusicPlaybackService.playForEditor(studio, positionMs()));
      // Retry once — first playForEditor can abort if camera/edit released the player.
      Future<void>.delayed(const Duration(milliseconds: 450), () {
        if (!mounted || _userPaused || !_playing) return;
        if (StudioMusicPlaybackService.isPlaying) return;
        unawaited(
          StudioMusicPlaybackService.playForEditor(
            studio,
            positionMs(),
            forceSeek: true,
          ),
        );
      });
    });
  }

  Future<void> _preloadRemainingClips(StudioCubit studio, int gen) async {
    for (int i = 1; i < _mergedClipPaths.length; i++) {
      if (gen != _playerGen || !mounted) return;
      final c = await _initDetailsClip(_mergedClipPaths[i], studio);
      if (gen != _playerGen || !mounted) {
        try {
          await c?.dispose();
        } catch (_) {}
        return;
      }
      if (c != null) {
        try {
          unawaited(c.seekTo(Duration.zero));
        } catch (_) {}
        _clipControllers.add(c);
      }
    }
    if (gen == _playerGen && mounted) {
      _playlistLoadComplete = true;
    }
  }

  void _startPlaybackTimer() {
    _playbackTimer?.cancel();
    _playbackTimer = Timer.periodic(const Duration(milliseconds: 40), (_) {
      if (!mounted) return;
      _tickPlayback();
    });
  }

  void _warmStartUpcomingClip(int durMs, int posMs) {
    if (_clipControllers.length <= 1 || _isSwitchingClip || _nextClipWarmStarted) {
      return;
    }
    if (_userPaused || !_playing) return;
    final warmLead = 280;
    if (durMs <= 0 || posMs < durMs - warmLead) return;
    final nextIndex = (_currentClipIndex + 1) % _clipControllers.length;
    if (nextIndex >= _clipControllers.length) return;
    final next = _clipControllers[nextIndex];
    if (!next.value.isInitialized) return;
    _nextClipWarmStarted = true;
    try {
      if (next.value.position.inMilliseconds > 40) {
        unawaited(next.seekTo(Duration.zero).then((_) {
          if (!mounted || _isSwitchingClip || _userPaused) return;
          unawaited(next.play());
        }));
      } else if (!next.value.isPlaying) {
        unawaited(next.play());
      }
    } catch (_) {}
  }

  void _tickPlayback() {
    if (_isSwitchingClip || _userPaused) return;
    final controller = _videoController;
    if (controller != null && controller.value.isInitialized) {
      final posMs = controller.value.position.inMilliseconds;
      final durMs = controller.value.duration.inMilliseconds;
      final atClipEnd = durMs > 0 &&
          (controller.value.isCompleted || posMs >= durMs - 90);

      if (_clipControllers.length > 1) {
        _warmStartUpcomingClip(durMs, posMs);
      }

      if (_clipControllers.isNotEmpty &&
          atClipEnd &&
          (_playing || controller.value.isCompleted)) {
        if (_clipControllers.length > 1) {
          unawaited(_advanceToNextMergedClip());
          return;
        }
        // Single clip playlist / non-looping controller: seamless restart.
        if (!_isLooping) {
          unawaited(_restartCurrentClipSmooth());
          return;
        }
      }

      // Single recorded file with native looping — revive if decoder hiccups.
      if (_clipControllers.isEmpty &&
          _playing &&
          !controller.value.isPlaying &&
          !_isLooping) {
        unawaited(controller.play());
        StudioMusicPlaybackService.ensurePlaying();
      }

      final studio = context.read<StudioCubit>();
      _updateDisplayTimer(studio, posMs);

      if (!_playing) return;

      final hasBgm = studio.selectedMusic != null || studio.selectedTrack != null;
      if (hasBgm) {
        final globalMs = _globalPlaybackMs(posMs);
        unawaited(StudioMusicPlaybackService.checkAndSyncVideoPosition(studio, globalMs));
      }
    }
  }

  Future<void> _restartCurrentClipSmooth() async {
    if (_isLooping || _userPaused) return;
    final controller = _videoController;
    if (controller == null || !controller.value.isInitialized) return;
    _isLooping = true;
    final studio = context.read<StudioCubit>();
    try {
      final trimStart = studio.state.videoTrimStartSeconds;
      final startMs = (trimStart * 1000).round();
      await controller.seekTo(Duration(milliseconds: startMs));
      if (!mounted || _userPaused) return;
      await controller.play();
      if (studio.selectedMusic != null || studio.selectedTrack != null) {
        unawaited(StudioMusicPlaybackService.playForEditor(
          studio,
          0,
          forceSeek: true,
        ));
      }
      if (mounted) {
        setState(() => _playing = true);
      }
    } catch (_) {
    } finally {
      Future.delayed(const Duration(milliseconds: 250), () {
        if (mounted) _isLooping = false;
      });
    }
  }

  int _globalPlaybackMs(int clipPosMs) {
    if (_clipControllers.isEmpty) {
      final studio = context.read<StudioCubit>();
      final trimStartMs = (studio.state.videoTrimStartSeconds * 1000).round();
      return (clipPosMs - trimStartMs).clamp(0, 3600000);
    }
    int accumulatedMs = 0;
    for (int i = 0; i < _currentClipIndex && i < _clipControllers.length; i++) {
      accumulatedMs += _clipControllers[i].value.duration.inMilliseconds;
    }
    return accumulatedMs + clipPosMs;
  }

  void _updateDisplayTimer(StudioCubit studio, int clipPosMs) {
    final globalMs = _globalPlaybackMs(clipPosMs);
    final totalMs = _totalDurationMs(studio);
    final clamped = totalMs > 0 ? globalMs.clamp(0, totalMs) : globalMs;
    final sec = clamped ~/ 1000;
    _displayPosMs = clamped;
    if (sec != _displayPosSec && mounted) {
      _displayPosSec = sec;
      setState(() {});
    }
  }

  int _totalDurationMs(StudioCubit studio) {
    if (_clipControllers.length > 1) {
      int totalMs = 0;
      for (final c in _clipControllers) {
        if (c.value.isInitialized) {
          totalMs += c.value.duration.inMilliseconds;
        }
      }
      if (totalMs > 0) return totalMs;
    }
    final c = _videoController;
    if (c != null && c.value.isInitialized) {
      final trimStart = studio.state.videoTrimStartSeconds;
      final trimEnd = studio.state.videoTrimEndSeconds;
      final startMs = (trimStart * 1000).round();
      final endMs = (trimEnd != null && trimEnd > trimStart)
          ? (trimEnd * 1000).round()
          : c.value.duration.inMilliseconds;
      final range = endMs - startMs;
      if (range > 0) return range;
      if (c.value.duration.inMilliseconds > 0) {
        return c.value.duration.inMilliseconds;
      }
    }
    final recorded = studio.recordedDuration.trim();
    if (recorded.isNotEmpty && recorded != '0:00') {
      final parts = recorded.split(':');
      if (parts.length == 2) {
        final m = int.tryParse(parts[0]) ?? 0;
        final s = int.tryParse(parts[1]) ?? 0;
        return (m * 60 + s) * 1000;
      }
    }
    final draft = _draft;
    final ds = (draft?['durationSeconds'] as num?)?.toDouble();
    if (ds != null && ds > 0) return (ds * 1000).round();
    return 0;
  }

  String _fmtMs(int ms) {
    final sec = (ms / 1000).floor().clamp(0, 360000);
    final m = sec ~/ 60;
    final s = sec % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  void _onVideoControllerUpdate() {
    final controller = _videoController;
    if (controller == null || !mounted || _isSwitchingClip || _isLooping) return;

    final isPlaying = controller.value.isPlaying;
    final posMs = controller.value.position.inMilliseconds;
    final durMs = controller.value.duration.inMilliseconds;
    final atClipEnd = durMs > 0 &&
        (controller.value.isCompleted || posMs >= durMs - 90);

    if (_clipControllers.length > 1) {
      _warmStartUpcomingClip(durMs, posMs);
      if (atClipEnd && (_playing || controller.value.isCompleted) && !_userPaused) {
        unawaited(_advanceToNextMergedClip());
        return;
      }
    } else if (atClipEnd && _playing && !_userPaused) {
      unawaited(_restartCurrentClipSmooth());
      return;
    }

      final studio = context.read<StudioCubit>();
    _updateDisplayTimer(studio, posMs);

    // Never pause BGM on decoder hiccups — only when the user paused.
    if (isPlaying != _playing && !_isLooping) {
      if (!isPlaying && !_userPaused && _playing) {
        unawaited(controller.play());
        StudioMusicPlaybackService.ensurePlaying();
      } else if (_userPaused || isPlaying) {
        setState(() => _playing = isPlaying);
        if (!isPlaying && _userPaused) {
          StudioMusicPlaybackService.directPause();
        }
      }
    }

    if (_clipControllers.isEmpty) {
      final hasBgm = studio.selectedMusic != null || studio.selectedTrack != null;

      final totalDurMs = controller.value.duration.inMilliseconds;
      final trimStart = studio.state.videoTrimStartSeconds;
      final trimEnd = studio.state.videoTrimEndSeconds;

        final startMs = (trimStart * 1000).round();
      final endMs = (trimEnd != null && trimEnd > trimStart)
          ? (trimEnd * 1000).round()
          : totalDurMs;

      // Detect native video loop: position dropped back near start while playing
      final didLoopBack = isPlaying && posMs < _lastVideoPosMs - 500 && posMs < 1000;
      if (didLoopBack && hasBgm && !_isLooping) {
        _isLooping = true;
        // Restart BGM with the loop — do not pause first (causes audible breaks).
        unawaited(StudioMusicPlaybackService.playForEditor(
          studio,
          0,
          forceSeek: true,
        ));
        Future.delayed(const Duration(milliseconds: 300), () {
          if (mounted) _isLooping = false;
        });
      } else if (trimEnd != null &&
          trimEnd > trimStart &&
          endMs > 0 &&
          posMs >= endMs - 120 &&
          !_isLooping &&
          !_userPaused) {
        unawaited(_restartCurrentClipSmooth());
      }

      _lastVideoPosMs = posMs;
    }
  }

  Future<void> _advanceToNextMergedClip() async {
    if (_isSwitchingClip || _clipControllers.length <= 1 || _userPaused) return;
    final isLastLoaded = _currentClipIndex >= _clipControllers.length - 1;
    if (isLastLoaded && !_playlistLoadComplete) {
      if (_waitingForNextClip) return;
      _waitingForNextClip = true;
      Future.delayed(const Duration(milliseconds: 100), () {
        _waitingForNextClip = false;
        if (mounted && !_userPaused) unawaited(_advanceToNextMergedClip());
      });
      return;
    }
    final studio = context.read<StudioCubit>();
    _isSwitchingClip = true;

    try {
      final oldIndex = _currentClipIndex;
      final oldController = _clipControllers[oldIndex];
      oldController.removeListener(_onVideoControllerUpdate);

      final nextIndex = (_currentClipIndex + 1) % _clipControllers.length;
      final nextController = _clipControllers[nextIndex];
      try {
        nextController.setVolume(studio.originalAudioVolume.clamp(0.0, 1.0));
      } catch (_) {}

      nextController.removeListener(_onVideoControllerUpdate);
      nextController.addListener(_onVideoControllerUpdate);

      // Prefer already warm-started next clip; only seek if needed.
      if (!nextController.value.isPlaying) {
        try {
          if (nextController.value.position.inMilliseconds > 80) {
      await nextController.seekTo(Duration.zero);
          }
        } catch (_) {}
      await nextController.play();
      }

      _currentClipIndex = nextIndex;
      _nextClipWarmStarted = false;
      if (mounted) {
        setState(() {
          _videoController = nextController;
          _isVideoInitialized = true;
          _playing = true;
        });
      }

      // Keep BGM continuous across clip handoffs — no seek/restart.
      StudioMusicPlaybackService.ensurePlaying();

      unawaited(oldController.pause());
      unawaited(oldController.seekTo(Duration.zero));

      final upcoming = (_currentClipIndex + 1) % _clipControllers.length;
      unawaited(_clipControllers[upcoming].seekTo(Duration.zero));
    } catch (e) {
      debugPrint('Error advancing merged clip in details: $e');
    } finally {
      Future.delayed(const Duration(milliseconds: 40), () {
        if (mounted) _isSwitchingClip = false;
      });
    }
  }

  @override
  void dispose() {
    _playerGen++;
    _playbackTimer?.cancel();
    final oldController = _videoController;
    final oldClips = List<VideoPlayerController>.from(_clipControllers);

    _videoController = null;
    _clipControllers.clear();
    _isVideoInitialized = false;

    for (final c in oldClips) {
      try {
      c.removeListener(_onVideoControllerUpdate);
      c.pause();
      c.dispose();
      } catch (_) {}
    }

    if (oldController != null) {
      try {
        oldController.removeListener(_onVideoControllerUpdate);
        oldController.pause();
        oldController.dispose();
      } catch (_) {}
    }

    _titleController.dispose();
    _descriptionController.dispose();
    _hashtagsController.dispose();
    unawaited(StudioMusicPlaybackService.stop());
    super.dispose();
  }

  void _togglePlayPause() {
    final controller = _videoController;
    if (controller != null && _isVideoInitialized) {
      final studio = context.read<StudioCubit>();
      final trimStart = studio.state.videoTrimStartSeconds;
      final trimEnd = studio.state.videoTrimEndSeconds;

      if (controller.value.isPlaying || (_playing && !_userPaused)) {
        _userPaused = true;
        controller.pause();
        unawaited(StudioMusicPlaybackService.pause());
        setState(() => _playing = false);
      } else {
        _userPaused = false;
        if (_clipControllers.length <= 1 && trimEnd != null && trimEnd > trimStart) {
          final startMs = (trimStart * 1000).round();
          final endMs = (trimEnd * 1000).round();
          final posMs = controller.value.position.inMilliseconds;

          if (posMs >= endMs || posMs < startMs) {
            controller.seekTo(Duration(milliseconds: startMs));
          }
        } else {
          final durMs = controller.value.duration.inMilliseconds;
          final posMs = controller.value.position.inMilliseconds;
          if (durMs > 0 && (controller.value.isCompleted || posMs >= durMs - 80)) {
            controller.seekTo(Duration.zero);
          }
        }
        controller.play();
        if (studio.selectedMusic != null || studio.selectedTrack != null) {
          unawaited(StudioMusicPlaybackService.playForEditor(
            studio,
            _globalPlaybackMs(controller.value.position.inMilliseconds),
          ));
        }
        setState(() => _playing = true);
      }
    }
  }

  Future<void> _handleSaveDraft(StudioCubit studio) async {
    if (_saveDraftBusy || studio.state.isSavingDraft) return;
    setState(() => _saveDraftBusy = true);

    final title = _titleController.text.trim();
    final description = _descriptionController.text.trim();
    final rawHashtags = _hashtagsController.text.trim();
    final effectiveHashtags = rawHashtags.isNotEmpty
        ? rawHashtags.split(' ')
        : (_hashtagChips.isNotEmpty
            ? _hashtagChips
            : ['dance', 'talent', 'artable']);

    final challengeObj = {
      'id': _challengeId,
      'categoryId': _categoryId,
      'title': title.isNotEmpty ? title : 'Studio Draft',
    };

    if (_mergedClipPaths.isNotEmpty) {
      studio.setMergedClipPaths(
        _mergedClipPaths,
        studio.state.mergedClipDurations,
        _mergedClipFilterIds.isNotEmpty ? _mergedClipFilterIds : null,
        studio.state.mergedClipTrimStarts,
        studio.state.mergedClipTrimEnds,
      );
      final currentRec = studio.recordedVideoPath;
      studio.setRecordedVideoPath(
        (currentRec != null && currentRec.isNotEmpty)
            ? currentRec
            : _mergedClipPaths.first,
        mergedClipPaths: _mergedClipPaths.length > 1 ? _mergedClipPaths : null,
        clearMergedClips: _mergedClipPaths.length <= 1,
        resetTrim: false,
      );
    }

    final existingDraftId = widget.draftId ?? _draft?['id'] as String?;

    final res = (existingDraftId != null && existingDraftId.isNotEmpty)
        ? await studio.updateDraftDetails(
            videoId: existingDraftId,
            challenge: challengeObj,
            title: title.isNotEmpty ? title : null,
            description: description.isNotEmpty ? description : null,
            hashtags: effectiveHashtags,
          )
        : await studio.saveDraftFromPreview(
            challenge: challengeObj,
            title: title.isNotEmpty ? title : null,
            description: description.isNotEmpty ? description : null,
            hashtags: effectiveHashtags,
          );

    if (!mounted) return;

    if (res != null) {
      _playing = false;
      _playbackTimer?.cancel();
      try {
      _videoController?.pause();
      } catch (_) {}
      StudioMusicPlaybackService.directPause();
      await StudioMusicPlaybackService.stop();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Draft saved successfully'),
          backgroundColor: AppColors.purple,
          duration: Duration(seconds: 2),
        ),
      );
      unawaited(studio.fetchDraftsList(forceRefresh: true));
      final cid = _challengeId.trim();
      context.go(
        cid.isNotEmpty
            ? '${AppRoutes.studioDrafts}?id=$cid'
            : AppRoutes.studioDrafts,
      );
    } else {
      if (mounted) setState(() => _saveDraftBusy = false);
      final errorMsg = studio.state.saveDraftError ?? 'Failed to save draft';
      if (errorMsg.contains('Draft limit') || studio.state.drafts.length >= StudioCubit.maxDraftsLimit) {
        _showDraftLimitDialog(context, _challengeId);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(errorMsg),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    }
  }

  Future<void> _showDraftLimitDialog(BuildContext context, String? challengeId) async {
    return showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Color(0xFFECE8F5), width: 1.2),
        ),
        backgroundColor: Colors.white,
        elevation: 16,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: const BoxDecoration(
                  color: Color(0xFFFFF3E0),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.warning_amber_rounded,
                  color: Color(0xFFFF9800),
                  size: 36,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Draft Limit Reached (20/20)',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.text,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              const Text(
                'Maximum 20 drafts can be saved in studio gallery. Please delete an existing draft to save a new video.',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 13,
                  color: AppColors.textSoft,
                  height: 1.4,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.purple,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        final route = (challengeId != null && challengeId.isNotEmpty)
                            ? '${AppRoutes.studioDrafts}?id=$challengeId'
                            : AppRoutes.studioDrafts;
                        context.push(route);
                      },
                      child: const Text(
                        'Manage Drafts',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const Map<String, dynamic> _emptyChallenge = {
    'id': '',
    'title': '',
    'category': '',
    'prize': '',
    'endDate': '',
    'imageUrl': '',
    'bannerUrl': '',
  };

  Map<String, dynamic> _selectedChallengeOf(ChallengesCubit cubit) {
    if (!Validators.isRealDatabaseId(_challengeId)) return _emptyChallenge;

    final fromDetail = cubit.getChallengeById(_challengeId);
    if (fromDetail != null) return fromDetail;

    if (Validators.isRealDatabaseId(_categoryId)) {
      for (final c in cubit.getChallengesForCategory(_categoryId)) {
        if (c['id']?.toString() == _challengeId) return c;
      }
    }
    return _emptyChallenge;
  }

  Future<void> _bootstrapCategoryAndChallenges() async {
    final cubit = context.read<ChallengesCubit>();

    if (!cubit.hasLoadedCategories) {
      await cubit.loadCategories();
      if (!mounted) return;
    }

    if (!Validators.isRealDatabaseId(_categoryId)) {
      final cats = (cubit.categoriesResponse?.data ?? [])
          .where((c) => c.isActive && c.liveChallenges > 0)
          .toList();
      if (cats.isNotEmpty) {
        setState(() => _categoryId = cats.first.id);
      }
    }

    if (Validators.isRealDatabaseId(_categoryId)) {
      await _loadChallengesForCategory(_categoryId);
    }
  }

  Future<void> _loadChallengesForCategory(
    String categoryId, {
    bool keepSelectionIfPossible = true,
  }) async {
    if (!Validators.isRealDatabaseId(categoryId)) return;

    final cubit = context.read<ChallengesCubit>();
    final list = await cubit.loadChallengesByCategory(categoryId);
    if (!mounted) return;

    final ids = list.map((c) => c.id).where((id) => id.isNotEmpty).toList();
    String nextChallengeId = '';
    // Keep an explicit selection; never auto-force the first challenge so
    // Home free upload can stay challenge-optional.
    if (keepSelectionIfPossible &&
        Validators.isRealDatabaseId(_challengeId) &&
        ids.contains(_challengeId)) {
      nextChallengeId = _challengeId;
    }

    if (_challengeId != nextChallengeId || _categoryId != categoryId) {
      setState(() {
        _categoryId = categoryId;
        _challengeId = nextChallengeId;
      });
    } else {
      setState(() {});
    }
  }

  String _activeClipFilterId(StudioCubit studio) {
    if (_mergedClipFilterIds.isNotEmpty) {
      final i = _currentClipIndex.clamp(0, _mergedClipFilterIds.length - 1);
      return StudioCubit.normalizeFilterId(_mergedClipFilterIds[i]);
    }
    return StudioCubit.normalizeFilterId(studio.recordingFilter);
  }

  String _getDuration(StudioCubit studio) {
    final speed = studio.speedMultiplier.clamp(0.4, 4.0);
    final totalMs = VideoSpeedUtils.adjustedMs(_totalDurationMs(studio), speed);
    final rawPos = totalMs > 0
        ? _displayPosMs.clamp(0, _totalDurationMs(studio))
        : _displayPosMs.clamp(0, 3600000);
    final posMs = VideoSpeedUtils.adjustedMs(rawPos, speed);
    return '${VideoSpeedUtils.formatMs(posMs)} / ${VideoSpeedUtils.formatMs(totalMs > 0 ? totalMs : posMs)}';
  }

  List<String> get _hashtagChips {
    return _hashtagsController.text
        .split(RegExp(r'[\s,]+'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .map((t) => t.startsWith('#') ? t : '#$t')
        .toList();
  }

  bool get _canSubmit =>
      _titleController.text.trim().isNotEmpty && _confirmed;

  Future<void> _handleSubmitEntry(String? selectedCategoryValue) async {
    if (_titleController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please give your entry a title'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    if (!_confirmed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please check the confirmation box to submit your entry'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final studioCubit = context.read<StudioCubit>();
    final router = GoRouter.of(context);
    // Stop preview audio before upload — delayed BGM retry / timer must not restart it.
    _userPaused = true;
    _playing = false;
    _playbackTimer?.cancel();
    try {
      _videoController?.pause();
    } catch (_) {}
    StudioMusicPlaybackService.directPause();
    await StudioMusicPlaybackService.stop();
    final rawHashtags = _hashtagsController.text.trim();
    final effectiveHashtags = rawHashtags.isNotEmpty
        ? rawHashtags
        : (_hashtagChips.isNotEmpty
            ? _hashtagChips.join(' ')
            : '#dance #talent #artable');

    final targetDraftId = widget.draftId ?? _draft?['id'] as String?;
    final finalCatId = Validators.isRealDatabaseId(selectedCategoryValue)
        ? selectedCategoryValue
        : (Validators.isRealDatabaseId(_categoryId) ? _categoryId : null);
    final finalChalId = Validators.isRealDatabaseId(_challengeId)
        ? _challengeId
        : null;

    if (_mergedClipPaths.isNotEmpty) {
      studioCubit.setMergedClipPaths(
        _mergedClipPaths,
        studioCubit.state.mergedClipDurations,
        _mergedClipFilterIds.isNotEmpty ? _mergedClipFilterIds : null,
        studioCubit.state.mergedClipTrimStarts,
        studioCubit.state.mergedClipTrimEnds,
      );
      final currentRec = studioCubit.recordedVideoPath;
      studioCubit.setRecordedVideoPath(
        (currentRec != null && currentRec.isNotEmpty)
            ? currentRec
            : _mergedClipPaths.first,
        mergedClipPaths: _mergedClipPaths.length > 1 ? _mergedClipPaths : null,
        clearMergedClips: _mergedClipPaths.length <= 1,
        resetTrim: false,
      );
    }

    studioCubit.setVideoSubmissionDetails(
      title: _titleController.text.trim(),
      description: _descriptionController.text.trim(),
      categoryId: finalCatId,
      hashtags: effectiveHashtags,
      challengeId: finalChalId,
      draftId: targetDraftId,
    );
    if (mounted) {
      final draftQuery = (targetDraftId != null && targetDraftId.isNotEmpty)
          ? '&draft=$targetDraftId'
          : '';
      final chalParam = finalChalId != null ? 'id=$finalChalId' : '';
      final route = chalParam.isNotEmpty
          ? '${AppRoutes.studioUpload}?$chalParam$draftQuery'
          : '${AppRoutes.studioUpload}${draftQuery.replaceFirst('&', '?')}';
      router.push(route);
    }
  }

  void _syncCategoryFromChallenge() {
    final detail =
        context.read<ChallengesCubit>().getChallengeDetail(_challengeId);
    final catId = detail?.category?.id;
    if (Validators.isRealDatabaseId(catId) && catId != _categoryId) {
      final resolvedCatId = catId!;
      setState(() => _categoryId = resolvedCatId);
      _loadChallengesForCategory(
        resolvedCatId,
        keepSelectionIfPossible: true,
      );
    }
  }

  List<DropdownMenuItem<String>> _buildCategoryDropdownItems(
    BuildContext context,
    String? currentSelectedId,
  ) {
    final Map<String, String> categoryMap = {};

    try {
      final challengesCubit = context.read<ChallengesCubit>();
      if (!challengesCubit.hasLoadedCategories && !challengesCubit.isLoadingCategories) {
        challengesCubit.loadCategories();
      }

      final apiCats = challengesCubit.categoriesResponse?.data ?? [];
      for (final c in apiCats) {
        if (c.id.isNotEmpty &&
            c.name.isNotEmpty &&
            c.isActive &&
            c.liveChallenges > 0) {
          categoryMap[c.id] = c.name;
        }
      }

      if (currentSelectedId != null &&
          currentSelectedId.isNotEmpty &&
          !categoryMap.containsKey(currentSelectedId)) {
        final detail = challengesCubit.getChallengeDetail(_challengeId);
        if (detail != null) {
          if (detail.category?.id == currentSelectedId &&
              detail.category?.name != null &&
              detail.category!.name.isNotEmpty) {
            categoryMap[currentSelectedId] = detail.category!.name;
          } else if (detail.categoryName.isNotEmpty) {
            categoryMap[currentSelectedId] = detail.categoryName;
          }
        }
      }
    } catch (_) {}

    if (currentSelectedId != null &&
        currentSelectedId.isNotEmpty &&
        !categoryMap.containsKey(currentSelectedId)) {
      try {
        final detail = context.read<ChallengesCubit>().getChallengeDetail(_challengeId);
        final name = (detail?.categoryName != null && detail!.categoryName.isNotEmpty)
            ? detail.categoryName
            : 'Dance';
        categoryMap[currentSelectedId] = name;
      } catch (_) {
        categoryMap[currentSelectedId] = 'Dance';
      }
    }

    return categoryMap.entries
        .map((e) => DropdownMenuItem<String>(
              value: e.key,
              child: Text(e.value),
            ))
        .toList();
  }

  List<DropdownMenuItem<String>> _buildChallengeDropdownItems(
    BuildContext context,
    String? currentSelectedId,
  ) {
    final Map<String, String> challengeMap = {};

    try {
      final challengesCubit = context.read<ChallengesCubit>();
      final categoryId = Validators.isRealDatabaseId(_categoryId)
          ? _categoryId
          : '';

      if (categoryId.isNotEmpty) {
        for (final c in challengesCubit.getChallengesForCategory(categoryId)) {
        final id = c['id']?.toString() ?? '';
        final title = c['title']?.toString() ?? '';
        if (id.isNotEmpty && title.isNotEmpty) challengeMap[id] = title;
        }
      }

      if (currentSelectedId != null &&
          currentSelectedId.isNotEmpty &&
          !challengeMap.containsKey(currentSelectedId)) {
        final detail = challengesCubit.getChallengeDetail(currentSelectedId);
        if (detail != null && detail.title.isNotEmpty) {
          challengeMap[currentSelectedId] = detail.title;
        } else {
          final mapped = challengesCubit.getChallengeById(currentSelectedId);
          final title = mapped?['title']?.toString() ?? '';
          if (title.isNotEmpty) challengeMap[currentSelectedId] = title;
        }
      }
    } catch (_) {}

    return challengeMap.entries
        .map((e) => DropdownMenuItem<String>(
              value: e.key,
              child: Text(e.value),
            ))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final studio = context.watch<StudioCubit>();
    final challengesCubit = context.watch<ChallengesCubit>();
    final challenge = _selectedChallengeOf(challengesCubit);
    final music = studio.selectedMusic;
    final duration = _getDuration(studio);
    final isFrontCamera = studio.isFrontCamera;
    final challengesLoading = Validators.isRealDatabaseId(_categoryId) &&
        challengesCubit.isLoadingCategoryChallenges(_categoryId);

    final categoryItems = _buildCategoryDropdownItems(context, _categoryId);
    final challengeItems = _buildChallengeDropdownItems(context, _challengeId);

    final selectedCategoryValue =
        categoryItems.any((item) => item.value == _categoryId)
            ? _categoryId
            : (categoryItems.isNotEmpty ? categoryItems.first.value : null);

    final selectedChallengeValue =
        challengeItems.any((item) => item.value == _challengeId)
            ? _challengeId
            : null;

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(
          children: [
            const AppScreenHeader(title: 'Video Details'),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const StudioStepIndicator(activeIndex: 2),
                    RecordedVideoPreview(
                      videoController: _videoController,
                      isVideoInitialized: _isVideoInitialized,
                      playing: _playing,
                      onTogglePlayPause: _togglePlayPause,
                      duration: duration,
                      isFrontCamera: isFrontCamera,
                      filterId: _activeClipFilterId(studio),
                      beautyOn: studio.recordingBeautyOn,
                      beautyIntensity: studio.recordingBeautyIntensity,
                      cropAspectRatio: studio.videoCropAspectRatio,
                      isMuted: studio.isMuted,
                      hasError: _videoError,
                      onRetry: _initVideoPlayer,
                      clipControllers:
                          _clipControllers.length > 1 ? _clipControllers : null,
                      currentClipIndex: _currentClipIndex,
                    ),
                    if (music != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              AppColors.purple.withValues(alpha: 0.1),
                              AppColors.pink.withValues(alpha: 0.1),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: AppColors.purple.withValues(alpha: 0.18)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.music_note, size: 13, color: AppColors.purple),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                              music,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.text,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    _FieldLabel('Title'),
                    _AuthInput(
                      child: TextField(
                        controller: _titleController,
                        style: AppTextStyles.body.copyWith(fontSize: 14, color: AppColors.text),
                        decoration: InputDecoration(
                          hintText: 'Give your entry a title',
                          hintStyle: AppTextStyles.body.copyWith(fontSize: 14, color: AppColors.textFaint),
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          errorBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _FieldLabel('Description'),
                    TextField(
                      controller: _descriptionController,
                      minLines: 3,
                      maxLines: 5,
                      decoration: InputDecoration(
                        hintText: 'Tell viewers about your entry',
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.all(14),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: const BorderSide(color: AppColors.inputBorder, width: 1.5),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: const BorderSide(color: AppColors.inputBorder, width: 1.5),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide(color: AppColors.purple.withValues(alpha: 0.55), width: 2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _FieldLabel('Category'),
                    _AuthInput(
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: selectedCategoryValue,
                          isExpanded: true,
                          hint: Text(
                            'Select category',
                            style: AppTextStyles.body.copyWith(
                              fontSize: 14,
                              color: AppColors.textFaint,
                            ),
                          ),
                          items: categoryItems,
                          onChanged: (v) {
                            if (v == null) return;
                            setState(() {
                              _categoryId = v;
                              _challengeId = '';
                            });
                            _loadChallengesForCategory(
                              v,
                              keepSelectionIfPossible: false,
                            );
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    _FieldLabel('Hashtags'),
                    _AuthInput(
                      child: TextField(
                        controller: _hashtagsController,
                        style: AppTextStyles.body.copyWith(fontSize: 14, color: AppColors.text),
                        decoration: InputDecoration(
                          hintText: '#dance #talent #artable',
                          hintStyle: AppTextStyles.body.copyWith(fontSize: 14, color: AppColors.textFaint),
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          errorBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    if (_hashtagChips.isNotEmpty) ...[
                      const SizedBox(height: 9),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: _hashtagChips
                            .map(
                              (tag) => Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF5F2FC),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  tag,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.purple,
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ],
                    const SizedBox(height: 14),
                    _FieldLabel('Challenge'),
                    _AuthInput(
                      child: challengesLoading
                          ? const Padding(
                              padding: EdgeInsets.symmetric(vertical: 4),
                              child: SizedBox(
                                height: 22,
                                width: 22,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          : DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: selectedChallengeValue,
                          isExpanded: true,
                                hint: Text(
                                  challengeItems.isEmpty
                                      ? 'No challenges for this category'
                                      : 'Select challenge',
                                  style: AppTextStyles.body.copyWith(
                                    fontSize: 14,
                                    color: AppColors.textFaint,
                                  ),
                                ),
                          items: challengeItems,
                                onChanged: challengeItems.isEmpty
                                    ? null
                                    : (v) {
                                        if (v == null) return;
                              setState(() => _challengeId = v);
                              _syncCategoryFromChallenge();
                          },
                        ),
                      ),
                    ),
                    if ((challenge['title'] as String? ?? '').trim().isNotEmpty) ...[
                    const SizedBox(height: 18),
                    ChallengeSummaryCard(challenge: challenge),
                    ],
                    const SizedBox(height: 26),
                    Text(
                      'Before You Submit',
                      style: AppTextStyles.displaySemiBold135.copyWith(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 14),
                    ...[
                      'My video is original content.',
                      'I followed the community guidelines.',
                      'Video is recorded in Artable Studio.',
                    ].map(
                      (text) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.check, size: 18, color: AppColors.success),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(text, style: AppTextStyles.bodyRegular145.copyWith(fontSize: 13.5)),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            AppColors.purple.withValues(alpha: 0.06),
                            const Color(0xFFFF8A3D).withValues(alpha: 0.05),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.purple.withValues(alpha: 0.14)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.star, size: 18, color: AppColors.purple),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Winners are decided by Talent Score. Likes and shares improve visibility.',
                              style: AppTextStyles.hint12.copyWith(fontSize: 12, color: AppColors.text),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Checkbox(
                          value: _confirmed,
                          activeColor: AppColors.purple,
                          onChanged: (v) => setState(() => _confirmed = v ?? false),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: 10),
                            child: Text(
                              'I confirm this is my original work recorded in Artable Studio.',
                              style: AppTextStyles.bodyRegular145.copyWith(fontSize: 13),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: SecondaryOutlineButton(
                            label: (_saveDraftBusy || studio.state.isSavingDraft) ? 'Saving...' : 'Save Draft',
                            onPressed: (_saveDraftBusy || studio.state.isSavingDraft)
                                ? null
                                : () => _handleSaveDraft(studio),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Opacity(
                            opacity: _canSubmit ? 1.0 : 0.65,
                            child: GradientButton(
                              label: 'Submit Entry',
                              onPressed: () => _handleSubmitEntry(selectedCategoryValue),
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
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Text(
        text,
        style: AppTextStyles.displaySemiBold135.copyWith(
          fontWeight: FontWeight.w700,
          fontSize: 12,
          color: AppColors.text,
        ),
      ),
    );
  }
}

class _AuthInput extends StatelessWidget {
  const _AuthInput({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: AppColors.inputBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.inputBorder, width: 1.5),
      ),
      alignment: Alignment.centerLeft,
      child: Theme(
        data: Theme.of(context).copyWith(
          inputDecorationTheme: const InputDecorationTheme(
            filled: false,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            errorBorder: InputBorder.none,
            focusedErrorBorder: InputBorder.none,
            disabledBorder: InputBorder.none,
            contentPadding: EdgeInsets.zero,
          ),
        ),
        child: child,
      ),
    );
  }
}
