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
import 'package:artable_app/features/studio/data/services/studio_music_playback_service.dart';
import 'package:artable_app/core/utils/reel_helpers.dart';
import 'package:artable_app/core/utils/studio_video_player_utils.dart';
import 'package:artable_app/core/utils/video_speed_utils.dart';
import 'package:artable_app/core/widgets/app_screen_header.dart';
import 'package:artable_app/core/widgets/gradient_button.dart';
import 'package:artable_app/core/widgets/secondary_outline_button.dart';
import 'package:artable_app/features/studio/presentation/widgets/recorded_video_preview.dart';
import 'package:artable_app/features/studio/presentation/widgets/song_trimmer_sheet.dart';
import 'package:artable_app/features/studio/presentation/widgets/video_crop_sheet.dart';
import 'package:artable_app/features/studio/presentation/widgets/video_trimmer_sheet.dart';
import 'package:artable_app/core/widgets/app_image.dart';
import 'package:artable_app/features/studio/data/services/video_thumbnail_generator.dart';

class StudioPreviewScreen extends StatefulWidget {
  const StudioPreviewScreen({
    super.key,
    this.challengeId,
    this.draftId,
    this.videoPath,
  });

  final String? challengeId;
  final String? draftId;
  final String? videoPath;

  @override
  State<StudioPreviewScreen> createState() => _StudioPreviewScreenState();
}

class _StudioPreviewScreenState extends State<StudioPreviewScreen> {
  VideoPlayerController? _videoController;
  List<VideoPlayerController> _clipControllers = [];
  bool _isVideoInitialized = false;
  bool _videoError = false;
  bool _playing = false;
  List<String> _mergedClipPaths = [];
  int _currentClipIndex = 0;
  bool _isSwitchingClip = false;
  Timer? _playbackTimer;
  int _lastVideoPosMs = 0;
  bool _isLooping = false;

  @override
  void initState() {
    super.initState();
    final studio = context.read<StudioCubit>();
    final draft = _draft;

    if (draft != null) {
      if (draft['mergedClipPaths'] is List && (draft['mergedClipPaths'] as List).isNotEmpty) {
        _mergedClipPaths = List<String>.from(draft['mergedClipPaths'] as List);
      } else {
        _mergedClipPaths = [];
      }
    } else {
      if (studio.state.mergedClipPaths != null && studio.state.mergedClipPaths!.isNotEmpty) {
        _mergedClipPaths = List<String>.from(studio.state.mergedClipPaths!);
      } else {
        _mergedClipPaths = [];
      }
    }

    if (draft != null) {
      String durStr = (draft['duration'] as String?) ?? '';
      if (durStr.isEmpty && draft['durationSeconds'] != null) {
        final sec = (draft['durationSeconds'] as num).toInt();
        durStr = '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';
      }
      if (durStr.isNotEmpty) {
        studio.setRecordedDuration(durStr);
      }

      double? trimEnd = (draft['videoTrimEndSeconds'] as num?)?.toDouble();
      if (trimEnd == null || trimEnd <= 0) {
        final parts = durStr.split(':');
        if (parts.length == 2) {
          final m = int.tryParse(parts[0]) ?? 0;
          final s = int.tryParse(parts[1]) ?? 0;
          final totalS = m * 60 + s;
          if (totalS > 0) trimEnd = totalS.toDouble();
        }
      }

      studio.restoreRecordingEffects(
        filterId: draft['filterId'] as String?,
        beautyOn: draft['beautyOn'] as bool?,
        beautyIntensity: (draft['beautyIntensity'] as num?)?.toDouble(),
        cropAspectRatio: draft['videoCropAspectRatio'] as String?,
        trimStart: (draft['videoTrimStartSeconds'] as num?)?.toDouble() ?? 0.0,
        trimEnd: trimEnd,
      );
      final path = (draft['videoPath'] as String?) ?? (draft['videoUrl'] as String?);
      if (path != null && path.isNotEmpty) {
        studio.setRecordedVideoPath(
          path,
          mergedClipPaths: _mergedClipPaths.isNotEmpty ? _mergedClipPaths : null,
          clearMergedClips: _mergedClipPaths.isEmpty,
        );
      }
    }
    _initVideoPlayer();
  }

  Future<void> _initVideoPlayer() async {
    _playbackTimer?.cancel();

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
      });
    }

    // 2. Safely dispose old controllers in the background now that UI is detached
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

    final studio = context.read<StudioCubit>();
    await StudioMusicPlaybackService.preloadForStudio(studio);
    if (!mounted) return;

    final draft = _draft;
    if (draft != null && draft['mergedClipPaths'] is List && (draft['mergedClipPaths'] as List).isNotEmpty) {
      _mergedClipPaths = List<String>.from(draft['mergedClipPaths'] as List);
    } else if (studio.state.mergedClipPaths != null && studio.state.mergedClipPaths!.isNotEmpty) {
      _mergedClipPaths = List<String>.from(studio.state.mergedClipPaths!);
    } else {
      _mergedClipPaths = [];
    }

    String? path = studio.recordedVideoPath ??
        widget.videoPath ??
        _draft?['videoPath']?.toString() ??
        _draft?['videoUrl']?.toString();

    debugPrint('StudioPreviewScreen loading recorded video path: $path');
    debugPrint('StudioPreviewScreen merged clips: ${_mergedClipPaths.length}');

    // Prefer clip playlist for multi-clip (custom merge is often unplayable).
    if (_mergedClipPaths.length > 1) {
      final loaded = await _loadPreviewClipPlaylist(studio);
      if (loaded) return;
    }

    bool hasSingleMergedFile = false;
    if (path != null && path.isNotEmpty) {
      final clean = path.replaceFirst('file://', '').trim();
      if (clean.startsWith('http') || File(clean).existsSync()) {
        hasSingleMergedFile = true;
      }
    }

    if (hasSingleMergedFile && path != null) {
      VideoPlayerController? controller;
      try {
        controller = await StudioVideoPlayerUtils.initializeRecordedVideo(
          path,
          autoPlay: false,
          loop: true,
        );
      } catch (e) {
        debugPrint('StudioPreviewScreen video init error: $e');
        controller = null;
      }

      if (!mounted) {
        await controller?.dispose();
        return;
      }

      if (controller != null && controller.value.isInitialized) {
        final validController = controller;
        final hasBgm = studio.selectedMusic != null || studio.selectedTrack != null;
        validController.setVolume(studio.originalAudioVolume.clamp(0.0, 1.0));
        try {
          await validController.setPlaybackSpeed(studio.speedMultiplier);
        } catch (_) {}
        validController.addListener(_onVideoControllerUpdate);
        final trimStart = studio.state.videoTrimStartSeconds;
        if (trimStart > 0) {
          validController.seekTo(Duration(milliseconds: (trimStart * 1000).round()));
        }
        await validController.play();
        setState(() {
          _videoController = validController;
          _isVideoInitialized = true;
          _videoError = false;
          _playing = true;
        });
        if (hasBgm) {
          final posMs = validController.value.position.inMilliseconds;
          unawaited(StudioMusicPlaybackService.playForEditor(studio, posMs));
        }
        debugPrint('VideoPlayer successfully initialized file at $path');
        return;
      }
    }

    if (_mergedClipPaths.isNotEmpty) {
      final loaded = await _loadPreviewClipPlaylist(studio);
      if (loaded) return;
    }

    if (mounted) {
      setState(() {
        _isVideoInitialized = false;
        _videoError = true;
      });
    }
  }

  Future<bool> _loadPreviewClipPlaylist(StudioCubit studio) async {
    debugPrint(
      'StudioPreviewScreen loading clip playlist: ${_mergedClipPaths.length} clips',
    );
    final loaded = <VideoPlayerController>[];
    for (final p in _mergedClipPaths) {
      final c = await StudioVideoPlayerUtils.initializeClipController(
        p,
        autoPlay: false,
        loop: false,
      );
      if (c != null) loaded.add(c);
    }

    if (!mounted) {
      for (final c in loaded) {
        await c.dispose();
      }
      return false;
    }

    if (loaded.isEmpty) return false;

    _clipControllers = loaded;
    final clipVolume = studio.originalAudioVolume.clamp(0.0, 1.0);
    for (final c in _clipControllers) {
      c.setVolume(clipVolume);
      try {
        c.setPlaybackSpeed(studio.speedMultiplier);
      } catch (_) {}
    }
    _currentClipIndex = 0;
    _videoController = _clipControllers[0];
    _videoController!.addListener(_onVideoControllerUpdate);
    await _videoController!.play();
    setState(() {
      _isVideoInitialized = true;
      _videoError = false;
      _playing = true;
    });
    _startPlaybackTimer();
    return true;
  }

  void _startPlaybackTimer() {
    _playbackTimer?.cancel();
    if (_clipControllers.isEmpty) return;
    _playbackTimer = Timer.periodic(const Duration(milliseconds: 40), (_) {
      if (!mounted || _isSwitchingClip || _clipControllers.isEmpty) return;
      final controller = _videoController;
      if (controller != null && controller.value.isInitialized) {
        final posMs = controller.value.position.inMilliseconds;
        final durMs = controller.value.duration.inMilliseconds;
        final isPlaying = controller.value.isPlaying;
        if (durMs > 0 && (posMs >= durMs - 200 || (!isPlaying && posMs >= durMs - 350 && posMs > 0))) {
          _advanceToNextMergedClip();
        }
      }
    });
  }

  void _onVideoControllerUpdate() {
    final controller = _videoController;
    if (controller == null || !mounted || _isSwitchingClip || _isLooping) return;

    final isPlaying = controller.value.isPlaying;
    if (isPlaying != _playing && !_isLooping) {
      setState(() => _playing = isPlaying);
      if (!isPlaying) {
        StudioMusicPlaybackService.directPause();
      }
    }

    final studio = context.read<StudioCubit>();
    final hasBgm = studio.selectedMusic != null || studio.selectedTrack != null;

    if (_clipControllers.isNotEmpty) {
      int accumulatedMs = 0;
      for (int i = 0; i < _currentClipIndex && i < _clipControllers.length; i++) {
        accumulatedMs += _clipControllers[i].value.duration.inMilliseconds;
      }
      final posMs = controller.value.position.inMilliseconds;
      final durMs = controller.value.duration.inMilliseconds;
      final globalMs = accumulatedMs + posMs;
      if (isPlaying && hasBgm) {
        unawaited(StudioMusicPlaybackService.checkAndSyncVideoPosition(studio, globalMs));
      }
      if (durMs > 0 && (posMs >= durMs - 200 || (!isPlaying && posMs >= durMs - 350 && posMs > 0))) {
        _advanceToNextMergedClip();
        return;
      }
    } else {
      final totalDurMs = controller.value.duration.inMilliseconds;
      final trimStart = studio.state.videoTrimStartSeconds;
      final trimEnd = studio.state.videoTrimEndSeconds;

      final startMs = (trimStart * 1000).round();
      final endMs = (trimEnd != null && trimEnd > trimStart)
          ? (trimEnd * 1000).round()
          : totalDurMs;
      final posMs = controller.value.position.inMilliseconds;

      // Detect native video loop: position dropped back near start while playing
      final didLoopBack = isPlaying && posMs < _lastVideoPosMs - 500 && posMs < 1000;
      if (didLoopBack && hasBgm && !_isLooping) {
        _isLooping = true;
        unawaited(StudioMusicPlaybackService.playForEditor(studio, 0));
        Future.delayed(const Duration(milliseconds: 300), () => _isLooping = false);
      } else if (trimEnd != null && trimEnd > trimStart && endMs > 0 && posMs >= endMs - 120 && !_isLooping) {
        // Explicit trim range reached: manually loop back to trim start
        _isLooping = true;
        controller.seekTo(Duration(milliseconds: startMs));
        if (hasBgm) {
          unawaited(StudioMusicPlaybackService.playForEditor(studio, 0));
        }
        Future.delayed(const Duration(milliseconds: 300), () => _isLooping = false);
      } else if (isPlaying && hasBgm && !_isLooping) {
        unawaited(StudioMusicPlaybackService.checkAndSyncVideoPosition(
          studio,
          (posMs - startMs).clamp(0, 3600000),
        ));
      }

      _lastVideoPosMs = posMs;
    }
  }

  Future<void> _advanceToNextMergedClip() async {
    if (_isSwitchingClip || _clipControllers.isEmpty) return;
    final studio = context.read<StudioCubit>();
    _isSwitchingClip = true;

    try {
      final oldController = _videoController;
      oldController?.removeListener(_onVideoControllerUpdate);
      await oldController?.pause();

      _currentClipIndex = (_currentClipIndex + 1) % _clipControllers.length;
      final nextController = _clipControllers[_currentClipIndex];
      if (!nextController.value.isInitialized || nextController.value.hasError) {
        _isSwitchingClip = false;
        return;
      }
      final hasBgm = studio.selectedMusic != null || studio.selectedTrack != null;
      try {
        await nextController.setVolume(studio.originalAudioVolume.clamp(0.0, 1.0));
      } catch (_) {}

      await nextController.seekTo(Duration.zero);
      nextController.addListener(_onVideoControllerUpdate);
      await nextController.play();

      if (hasBgm && _currentClipIndex == 0) {
        unawaited(StudioMusicPlaybackService.playForEditor(studio, 0));
      }

      if (mounted) {
        setState(() {
          _videoController = nextController;
          _isVideoInitialized = true;
          _playing = true;
        });
      }
    } catch (e) {
      debugPrint('Error advancing merged clip: $e');
    } finally {
      _isSwitchingClip = false;
    }
  }

  @override
  void dispose() {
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

    StudioMusicPlaybackService.directPause();
    unawaited(StudioMusicPlaybackService.stop());
    super.dispose();
  }

  void _togglePlayPause() {
    final controller = _videoController;
    if (controller != null && _isVideoInitialized) {
      final studio = context.read<StudioCubit>();
      final hasBgm = studio.selectedMusic != null || studio.selectedTrack != null;
      if (controller.value.isPlaying) {
        controller.pause();
        StudioMusicPlaybackService.directPause();
        unawaited(StudioMusicPlaybackService.pause());
        setState(() => _playing = false);
      } else {
        if (_clipControllers.isNotEmpty &&
            controller.value.position.inMilliseconds >= controller.value.duration.inMilliseconds - 250) {
          _advanceToNextMergedClip();
        } else {
          final trimStart = studio.state.videoTrimStartSeconds;
          final trimEnd = studio.state.videoTrimEndSeconds;
          final startMs = (trimStart * 1000).round();
          final totalDurMs = controller.value.duration.inMilliseconds;
          final endMs = (trimEnd != null && trimEnd > trimStart)
              ? (trimEnd * 1000).round()
              : totalDurMs;
          final posMs = controller.value.position.inMilliseconds;

          if (endMs > 0 && (posMs >= endMs - 200 || posMs < startMs)) {
            controller.seekTo(Duration(milliseconds: startMs));
          }
          controller.play();
          if (hasBgm) {
            final curPosMs = controller.value.position.inMilliseconds;
            unawaited(StudioMusicPlaybackService.playForEditor(
              studio,
              (curPosMs - startMs).clamp(0, 3600000),
            ));
          }
          setState(() => _playing = true);
        }
      }
    }
  }

  Map<String, dynamic>? get _draft {
    if (widget.draftId == null) return null;
    final studioDrafts = context.read<StudioCubit>().state.drafts;
    for (final d in studioDrafts) {
      if (d['id'] == widget.draftId) return d;
    }
    return null;
  }

  Map<String, dynamic> get _challenge {
    final draft = _draft;
    if (draft != null && draft['challengeId'] != null) {
      return ReelHelpers.challengeById(draft['challengeId'] as String) ??
          ReelHelpers.challengeById(widget.challengeId ?? 'c1')!;
    }
    return ReelHelpers.challengeById(widget.challengeId ?? 'c1')!;
  }

  String _getDuration(StudioCubit studio) {
    // Prefer source length from cubit/draft, then show speed-adjusted playback duration.
    String source = '';
    if (studio.recordedDuration.isNotEmpty && studio.recordedDuration != '0:00') {
      source = studio.recordedDuration;
    } else {
      final draft = _draft;
      source = draft?['duration'] as String? ?? studio.recordedDuration;
    }
    final parts = source.split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final s = int.tryParse(parts[1]) ?? 0;
      final sourceMs = (m * 60 + s) * 1000;
      if (sourceMs > 0) {
        return VideoSpeedUtils.formatMs(
          VideoSpeedUtils.adjustedMs(sourceMs, studio.speedMultiplier),
        );
      }
    }
    final playSec = studio.playbackDurationSeconds;
    if (playSec > 0) {
      return VideoSpeedUtils.formatMs((playSec * 1000).round());
    }
    return source;
  }

  @override
  Widget build(BuildContext context) {
    final studio = context.watch<StudioCubit>();
    final challenge = _challenge;
    final duration = _getDuration(studio);
    final music = studio.selectedMusic;
    final selectedTrack = studio.selectedTrack;
    final isFrontCamera = studio.isFrontCamera;
    final draftParam = widget.draftId != null ? '&draft=${widget.draftId}' : '';

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(
          children: [
            const AppScreenHeader(title: 'Preview'),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RecordedVideoPreview(
                      videoController: _videoController,
                      isVideoInitialized: _isVideoInitialized,
                      hasError: _videoError,
                      onRetry: _initVideoPlayer,
                      playing: _playing,
                      onTogglePlayPause: _togglePlayPause,
                      duration: duration,
                      isFrontCamera: isFrontCamera,
                      showCameraBadge: !studio.isGalleryImport,
                      filterId: studio.recordingFilter,
                      beautyOn: studio.recordingBeautyOn,
                      beautyIntensity: studio.recordingBeautyIntensity,
                      cropAspectRatio: studio.videoCropAspectRatio,
                      isMuted: studio.isMuted,
                    ),
                    const SizedBox(height: 12),
                    // Video Editing Options: Crop, Trim & Mute
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF6F3FC),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFECE6F8)),
                      ),
                      child: Row(
                        children: [
                          // Crop Option Tile
                          Expanded(
                            child: InkWell(
                              onTap: () => VideoCropSheet.show(
                                context,
                                onCropApplied: () async {
                                  if (!mounted) return;
                                  await _initVideoPlayer();
                                },
                              ),
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: const Color(0xFFE5DDF5)),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: AppColors.purple.withValues(alpha: 0.1),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(Icons.crop, size: 14, color: AppColors.purple),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Text(
                                            'Crop',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF231A38),
                                            ),
                                          ),
                                          const SizedBox(height: 1),
                                          Text(
                                            studio.videoCropAspectRatio,
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.purple,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          // Trim Option Tile
                          Expanded(
                            child: InkWell(
                              onTap: () async {
                                final studioCubit = context.read<StudioCubit>();
                                await VideoTrimmerSheet.show(
                                  context,
                                  videoController: _videoController,
                                );
                                if (mounted && _videoController != null) {
                                  final trimStart = studioCubit.state.videoTrimStartSeconds;
                                  await _videoController!.seekTo(
                                    Duration(milliseconds: (trimStart * 1000).round()),
                                  );
                                  _videoController!.play();
                                  setState(() => _playing = true);
                                }
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: const Color(0xFFE5DDF5)),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: AppColors.purple.withValues(alpha: 0.1),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(Icons.content_cut_rounded, size: 14, color: AppColors.purple),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Text(
                                            'Trim',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: Color(0xFF231A38),
                                            ),
                                          ),
                                          const SizedBox(height: 1),
                                          Text(
                                            duration,
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.purple,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          // Mute Option Tile
                          Expanded(
                            child: InkWell(
                              onTap: () {
                                final studioCubit = context.read<StudioCubit>();
                                studioCubit.toggleMute();
                                final newMuted = studioCubit.isMuted;
                                // Respect BGM: unmute uses originalAudioVolume (0 when track selected).
                                final vol = newMuted
                                    ? 0.0
                                    : studioCubit.originalAudioVolume;
                                _videoController?.setVolume(vol);
                                for (final c in _clipControllers) {
                                  c.setVolume(vol);
                                }
                                setState(() {});
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
                                decoration: BoxDecoration(
                                  color: studio.isMuted
                                      ? AppColors.purple.withValues(alpha: 0.1)
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: studio.isMuted
                                        ? AppColors.purple
                                        : const Color(0xFFE5DDF5),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: studio.isMuted
                                            ? AppColors.purple
                                            : AppColors.purple.withValues(alpha: 0.1),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        studio.isMuted ? Icons.volume_off : Icons.volume_up,
                                        size: 14,
                                        color: studio.isMuted ? Colors.white : AppColors.purple,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            studio.isMuted ? 'Muted' : 'Audio',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: studio.isMuted
                                                  ? AppColors.purple
                                                  : const Color(0xFF231A38),
                                            ),
                                          ),
                                          const SizedBox(height: 1),
                                          Text(
                                            studio.isMuted ? 'Muted' : 'Sound On',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: studio.isMuted
                                                  ? AppColors.purple
                                                  : Colors.black54,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (music != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF5F2FC),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFE9E4F7)),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: const BoxDecoration(
                                color: AppColors.purple,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(Icons.music_note, size: 16, color: Colors.white),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    music,
                                    style: AppTextStyles.bodySemiBold13.copyWith(fontSize: 12),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Cropped clip duration: ${studio.musicCropDuration.toInt()}s',
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      color: AppColors.purple,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (selectedTrack != null)
                              TextButton(
                                onPressed: () {
                                  _videoController?.pause();
                                  StudioMusicPlaybackService.directPause();
                                  if (mounted) setState(() => _playing = false);
                                  SongTrimmerSheet.show(
                                    context,
                                    track: selectedTrack,
                                    initialStart: studio.musicStartSeconds,
                                    initialDuration: studio.musicCropDuration,
                                    popParentOnApply: false,
                                    onApplied: () {
                                      if (!mounted) return;
                                      final curStudio = context.read<StudioCubit>();
                                      unawaited((() async {
                                        await StudioMusicPlaybackService.reloadForStudio(curStudio);
                                        if (!mounted) return;
                                        final vc = _videoController;
                                        if (vc != null && vc.value.isInitialized) {
                                          final posMs = vc.value.position.inMilliseconds;
                                          await StudioMusicPlaybackService.playForEditor(
                                            curStudio,
                                            posMs,
                                            forceSeek: true,
                                          );
                                          vc.play();
                                          if (mounted) setState(() => _playing = true);
                                        }
                                      })());
                                    },
                                  );
                                },
                                child: const Text(
                                  'Edit Crop',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.purple,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: SecondaryOutlineButton(
                            label: 'Retake',
                            icon: const Icon(Icons.refresh, size: 17),
                            onPressed: () {
                              _videoController?.pause();
                              context.push(
                                '${AppRoutes.studioCamera}?id=${challenge['id']}',
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: GradientButton(
                            label: 'Next',
                            icon: const Icon(Icons.arrow_forward, color: Colors.white, size: 18),
                            onPressed: () async {
                              _videoController?.pause();
                              final recPath = studio.recordedVideoPath;
                              if (recPath != null && recPath.isNotEmpty) {
                                try {
                                  final thumbFile = await VideoThumbnailGenerator.generateThumbnailFromVideo(recPath);
                                  if (thumbFile != null && await thumbFile.exists()) {
                                    studio.setSelectedThumbnailPath(thumbFile.path);
                                    final bytes = await thumbFile.readAsBytes();
                                    AppImage.cacheThumbnail(recPath, bytes);
                                    AppImage.cacheThumbnail(thumbFile.path, bytes);
                                  }
                                } catch (_) {}
                              }
                              if (context.mounted) {
                                context.push(
                                  '${AppRoutes.studioDetails}?id=${challenge['id']}$draftParam',
                                );
                              }
                            },
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 14),
                    SecondaryOutlineButton(
                      label: 'Edit Video',
                      icon: const Icon(Icons.edit_outlined, size: 17),
                      onPressed: () async {
                        _videoController?.pause();
                        await context.push(
                          '${AppRoutes.studioEditVideo}?id=${challenge['id']}$draftParam',
                        );
                        if (mounted) {
                          _initVideoPlayer();
                        }
                      },
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.info_outline, size: 14, color: AppColors.purple),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            'Review your entry before adding details.',
                            style: AppTextStyles.hint12.copyWith(fontSize: 11.5),
                            textAlign: TextAlign.center,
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
