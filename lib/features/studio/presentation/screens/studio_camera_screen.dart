import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';
import 'package:artable_app/app/theme/app_colors.dart';
import 'package:artable_app/app/theme/app_gradients.dart';
import 'package:artable_app/features/studio/presentation/bloc/studio_cubit.dart';
import 'package:artable_app/features/studio/presentation/bloc/studio_state.dart';
import 'package:artable_app/app/routes/app_routes.dart';
import 'package:artable_app/core/utils/app_filter_utils.dart';
import 'package:artable_app/features/studio/data/models/studio_filters_response.dart';
import 'package:artable_app/core/utils/reel_helpers.dart';
import 'package:artable_app/data/datasources/music_api_service.dart';
import 'package:artable_app/features/studio/data/services/studio_music_playback_service.dart';
import 'package:artable_app/core/utils/studio_video_player_utils.dart';
import 'package:artable_app/features/studio/presentation/widgets/song_trimmer_sheet.dart';
import 'package:artable_app/core/widgets/app_image.dart';
import 'package:artable_app/features/studio/data/services/video_thumbnail_generator.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

enum _CameraState { idle, recording, recorded }

class StudioCameraScreen extends StatefulWidget {
  const StudioCameraScreen({super.key, this.challengeId});

  final String? challengeId;

  @override
  State<StudioCameraScreen> createState() => _StudioCameraScreenState();
}

class _StudioCameraScreenState extends State<StudioCameraScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _ringLength = 264.0;

  List<CameraDescription> _cameras = [];
  CameraController? _cameraController;
  bool _isCameraInitializing = false;
  String? _cameraError;

  int _seconds = 0;
  final ValueNotifier<int> _secondsNotifier = ValueNotifier(0);
  Timer? _timer;
  _CameraState _state = _CameraState.idle;
  bool _flashOn = false;
  bool _timerActive = false;
  final _speeds = ['0.4x', '0.5x', '0.75x', '1x', '1.5x', '2x', '3x', '4x'];
  late AnimationController _spinController;
  VideoPlayerController? _recordedVideoController;
  bool _recordedVideoReady = false;
  bool _recordedVideoPlaying = false;
  bool _recordedVideoError = false;
  StudioCubit? _studioCubit;
  StreamSubscription<StudioState>? _studioSubscription;
  String? _lastPreloadedTrackId;
  int _cameraSetupGeneration = 0;
  int _livePreviewToken = 0;
  bool _isSwitchingCamera = false;
  bool _isStartingRecording = false;
  bool _isStoppingRecording = false;
  bool _isFilterSheetOpen = false;
  VoidCallback? _cameraValueListener;
  double _minZoom = 1.0;
  double _maxZoom = 1.0;
  double _currentZoom = 1.0;
  double _baseZoom = 1.0;
  Offset? _focusIndicatorOffset;
  Timer? _focusIndicatorTimer;
  Timer? _zoomBadgeTimer;
  bool _showZoomBadge = false;
  bool _isSettingZoom = false;
  double? _pendingZoom;
  DateTime? _lastFocusTapAt;

  Map<String, dynamic> get _challenge {
    final cid = widget.challengeId?.trim() ?? '';
    if (cid.isEmpty) {
      return {
        'id': '',
        'title': 'Upload Video',
        'category': 'Dance',
        'status': 'active',
        'prize': '',
        'maxVideoDuration': 60,
      };
    }
    return ReelHelpers.challengeById(cid) ??
        {
          'id': cid,
          'title': 'Upload Video',
          'category': 'Dance',
          'status': 'active',
          'prize': '',
          'maxVideoDuration': 60,
        };
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(WakelockPlus.enable());
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _studioCubit = context.read<StudioCubit>();
      _studioCubit?.setMuted(false);
      _studioSubscription = _studioCubit!.stream.listen((_) => _preloadSelectedMusic());
      _preloadSelectedMusic();
    });
    _initDeviceCamera();
  }

  void _preloadSelectedMusic() {
    final studio = _studioCubit;
    if (studio == null) return;
    final trackId = studio.selectedTrack?.id;
    if (trackId == null) {
      _lastPreloadedTrackId = null;
      return;
    }
    if (trackId == _lastPreloadedTrackId) return;
    _lastPreloadedTrackId = trackId;
    unawaited(StudioMusicPlaybackService.preloadForStudio(studio));
  }

  @override
  void dispose() {
    unawaited(WakelockPlus.disable());
    WidgetsBinding.instance.removeObserver(this);
    _studioSubscription?.cancel();
    _timer?.cancel();
    _focusIndicatorTimer?.cancel();
    _zoomBadgeTimer?.cancel();
    _secondsNotifier.dispose();
    _spinController.dispose();
    _detachCameraListener();
    unawaited(StudioMusicPlaybackService.stop());
    final cam = _cameraController;
    _cameraController = null;
    try {
      cam?.dispose();
    } catch (_) {}
    final oldRec = _recordedVideoController;
    _recordedVideoController = null;
    _recordedVideoReady = false;
    try {
      oldRec?.dispose();
    } catch (_) {}
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _cameraController;

    if (state == AppLifecycleState.paused) {
      unawaited(WakelockPlus.disable());
      unawaited(StudioMusicPlaybackService.pause());
      if (controller != null) {
        unawaited(_detachAndDisposeCamera(controller));
      }
    } else if (state == AppLifecycleState.resumed) {
      unawaited(WakelockPlus.enable());
      if (_recordedVideoController == null &&
          (controller == null || !controller.value.isInitialized)) {
        _initDeviceCamera();
      }
    }
  }

  Future<void> _detachAndDisposeCamera(CameraController? controller) async {
    if (controller == null) return;
    _detachCameraListener();
    if (identical(_cameraController, controller)) {
      _cameraController = null;
    }
    if (mounted) setState(() {});
    await WidgetsBinding.instance.endOfFrame;
    try {
      await controller.dispose();
    } catch (_) {}
  }

  CameraDescription? _cameraForDirection(CameraLensDirection direction) {
    for (final camera in _cameras) {
      if (camera.lensDirection == direction) {
        return camera;
      }
    }
    return null;
  }

  CameraDescription? _pickAlternateCamera() {
    if (_cameras.length < 2) return null;

    final current = _cameraController?.description;
    final currentDirection = current?.lensDirection ??
        (context.read<StudioCubit>().isFrontCamera
            ? CameraLensDirection.front
            : CameraLensDirection.back);

    final nextDirection = currentDirection == CameraLensDirection.front
        ? CameraLensDirection.back
        : CameraLensDirection.front;

    return _cameraForDirection(nextDirection);
  }

  Future<void> _refreshCameras() async {
    try {
      _cameras = await availableCameras().timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('Camera refresh error: $e');
    }
  }

  Future<void> _initDeviceCamera() async {
    if (_isCameraInitializing) return;
    setState(() {
      _isCameraInitializing = true;
      _cameraError = null;
    });

    try {
      _cameras = await availableCameras().timeout(const Duration(seconds: 5));
      if (_cameras.isNotEmpty) {
        if (!mounted) return;
        final studioProvider = context.read<StudioCubit>();
        final targetDirection = studioProvider.isFrontCamera
            ? CameraLensDirection.front
            : CameraLensDirection.back;

        CameraDescription? selectedCamera = _cameraForDirection(targetDirection);
        selectedCamera ??= _cameras.first;

        await _setupCameraController(selectedCamera);
        if (mounted) {
          context.read<StudioCubit>().setCameraMode(
                selectedCamera.lensDirection == CameraLensDirection.front
                    ? StudioCameraMode.front
                    : StudioCameraMode.back,
              );
        }
        return;
      }
    } catch (e) {
      debugPrint('Camera list error or timeout: $e');
    }

    if (mounted) {
      setState(() {
        _isCameraInitializing = false;
        _cameraError = 'Camera not available on this device.';
      });
    }
  }

  void _detachCameraListener() {
    final listener = _cameraValueListener;
    final controller = _cameraController;
    if (listener != null && controller != null) {
      controller.removeListener(listener);
    }
    _cameraValueListener = null;
  }

  bool _isIgnorableCameraError(String? error) {
    if (error == null || error.isEmpty) return false;
    final lower = error.toLowerCase();
    return lower.contains('flash') ||
        lower.contains('no flash unit') ||
        lower.contains('focus') ||
        lower.contains('metering') ||
        lower.contains('canceled');
  }

  Future<void> _disableFlashBeforeFrontSwitch(CameraController controller) async {
    _flashOn = false;
    if (controller.description.lensDirection == CameraLensDirection.back &&
        controller.value.isInitialized) {
      try {
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {}
    }
    if (mounted) {
      setState(() => _cameraError = null);
    }
  }

  void _attachCameraListener(CameraController controller) {
    _detachCameraListener();
    _cameraValueListener = () {
      if (!mounted || !controller.value.hasError) return;
      final error = controller.value.errorDescription;
      debugPrint('[STUDIO_CAMERA][CONTROLLER_ERROR] $error');
      if (_isIgnorableCameraError(error)) {
        final isFlashErr = (error ?? '').toLowerCase().contains('flash');
        if (mounted) {
          setState(() {
            if (isFlashErr) _flashOn = false;
            _cameraError = null;
          });
        }
        return;
      }
      setState(() {
        _cameraError = error ?? 'Camera error. Please try again.';
        _isCameraInitializing = false;
      });
    };
    controller.addListener(_cameraValueListener!);
  }

  List<ResolutionPreset> _presetsForCamera(CameraDescription description) {
    return [
      ResolutionPreset.veryHigh,
      ResolutionPreset.high,
      ResolutionPreset.medium,
      ResolutionPreset.low,
    ];
  }

  ImageFormatGroup _imageFormatForCamera(CameraDescription description) {
    if (description.lensDirection == CameraLensDirection.front) {
      return ImageFormatGroup.unknown;
    }
    return ImageFormatGroup.yuv420;
  }

  Future<void> _applyCameraRecordingSettings(CameraController controller) async {
    try {
      await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
    } catch (_) {}
    if (controller.description.lensDirection == CameraLensDirection.back) {
      try {
        await controller.setVideoStabilizationMode(VideoStabilizationMode.level1);
      } catch (_) {}
    }
  }

  Future<void> _setZoom(double zoom) async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    if (_maxZoom <= _minZoom) return;
    final clamped = zoom.clamp(_minZoom, _maxZoom);
    if ((clamped - _currentZoom).abs() < 0.01) return;
    _currentZoom = clamped;
    _zoomBadgeTimer?.cancel();
    if (mounted) {
      setState(() => _showZoomBadge = true);
    }
    _zoomBadgeTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _showZoomBadge = false);
    });
    _pendingZoom = clamped;
    if (_isSettingZoom) return;
    _isSettingZoom = true;
    try {
      while (_pendingZoom != null) {
        final target = _pendingZoom!;
        _pendingZoom = null;
        final active = _cameraController;
        if (active == null || !active.value.isInitialized) break;
        try {
          await active.setZoomLevel(target);
        } catch (e) {
          debugPrint('[STUDIO_CAMERA][ZOOM_ERROR] $e');
        }
      }
    } finally {
      _isSettingZoom = false;
    }
  }

  Future<void> _handleTapToFocus(
    TapUpDetails details,
    BoxConstraints constraints,
  ) async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) return;

    final now = DateTime.now();
    if (_lastFocusTapAt != null &&
        now.difference(_lastFocusTapAt!) < const Duration(milliseconds: 350)) {
      return;
    }
    _lastFocusTapAt = now;

    final local = details.localPosition;
    final normalized = Offset(
      (local.dx / constraints.maxWidth).clamp(0.0, 1.0),
      (local.dy / constraints.maxHeight).clamp(0.0, 1.0),
    );

    _focusIndicatorTimer?.cancel();
    if (mounted) {
      setState(() => _focusIndicatorOffset = local);
    }
    _focusIndicatorTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _focusIndicatorOffset = null);
    });

    try {
      await controller.setFocusPoint(normalized);
    } catch (e) {
      debugPrint('[STUDIO_CAMERA][FOCUS_ERROR] $e');
    }
  }

  Future<void> _applyFlashForCamera(CameraController controller, CameraDescription description) async {
    if (description.lensDirection == CameraLensDirection.front) {
      if (_flashOn && mounted) {
        setState(() => _flashOn = false);
      } else {
        _flashOn = false;
      }
      return;
    }

    if (_flashOn) {
      try {
        await controller.setFlashMode(FlashMode.torch);
      } catch (_) {
        if (mounted) setState(() => _flashOn = false);
      }
    } else {
      try {
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {}
    }
  }

  Future<bool> _setupCameraController(CameraDescription description) async {
    final setupId = ++_cameraSetupGeneration;

    final oldController = _cameraController;
    _detachCameraListener();
    _cameraController = null;
    if (mounted) {
      setState(() {
        _isCameraInitializing = true;
        _cameraError = null;
      });
    }
    if (oldController != null) {
      if (description.lensDirection == CameraLensDirection.front && _flashOn) {
        await _disableFlashBeforeFrontSwitch(oldController);
      }
      try {
        if (oldController.value.isRecordingVideo) {
          final partial = await oldController.stopVideoRecording();
          try {
            await File(partial.path).delete();
          } catch (_) {}
        }
      } catch (_) {}
      await WidgetsBinding.instance.endOfFrame;
      try {
        await oldController.dispose();
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    final presets = _presetsForCamera(description);
    final isAudioMuted = mounted ? context.read<StudioCubit>().isMuted : false;
    for (final preset in presets) {
      try {
        final newController = CameraController(
          description,
          preset,
          enableAudio: !isAudioMuted,
          imageFormatGroup: _imageFormatForCamera(description),
        );
        await newController.initialize().timeout(const Duration(seconds: 6));
        if (!mounted || setupId != _cameraSetupGeneration) {
          try {
            await newController.dispose();
          } catch (_) {}
          return false;
        }
        await _applyFlashForCamera(newController, description);
        await _applyCameraRecordingSettings(newController);
        var minZoom = 1.0;
        var maxZoom = 1.0;
        try {
          minZoom = await newController.getMinZoomLevel();
          maxZoom = await newController.getMaxZoomLevel();
        } catch (_) {}
        _livePreviewToken++;
        setState(() {
          _cameraController = newController;
          _isCameraInitializing = false;
          _cameraError = null;
          _minZoom = minZoom;
          _maxZoom = maxZoom;
          _currentZoom = 1.0.clamp(minZoom, maxZoom);
          _baseZoom = _currentZoom;
          _focusIndicatorOffset = null;
          _showZoomBadge = false;
        });
        _attachCameraListener(newController);
        debugPrint('Camera initialized with $preset preset');
        return true;
      } catch (e) {
        debugPrint('Camera init error ($preset): $e');
      }
    }

    if (!mounted || setupId != _cameraSetupGeneration) return false;

    if (mounted) {
      setState(() {
        _isCameraInitializing = false;
        _cameraError = 'Could not switch camera. Please try again.';
      });
    }
    return false;
  }

  String get _timerText {
    final m = (_seconds ~/ 60).toString().padLeft(2, '0');
    final s = (_seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _startRecording() async {
    if (_isStartingRecording || _isStoppingRecording) return;
    _isStartingRecording = true;

    if (_isFilterSheetOpen && mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      _isFilterSheetOpen = false;
    }

    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) {
      _isStartingRecording = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Camera is not ready. Please wait and try again.')),
        );
      }
      return;
    }

    var started = false;
    try {
      await StudioMusicPlaybackService.prepareForRecordingStart();
      await _applyCameraRecordingSettings(controller);
      await controller.startVideoRecording(enablePersistentRecording: true);
      started = controller.value.isRecordingVideo;
    } catch (e) {
      debugPrint('Error starting video recording (persistent): $e');
    }

    if (!started) {
      try {
        await controller.startVideoRecording();
        started = controller.value.isRecordingVideo;
      } catch (e) {
        debugPrint('Error starting video recording (standard): $e');
      }
    }

    if (!started) {
      _isStartingRecording = false;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not start recording. Please try again.')),
        );
      }
      return;
    }

    if (mounted) {
      context.read<StudioCubit>().snapshotRecordingEffects();
    }

    _timer?.cancel();
    _seconds = 0;
    _secondsNotifier.value = 0;

    // BGM plays whenever a track is selected — independent of mic mute.
    if (mounted) {
      final studio = context.read<StudioCubit>();
      if (studio.selectedTrack != null || studio.selectedMusic != null) {
        unawaited(StudioMusicPlaybackService.playForRecording(studio));
      }
    }

    if (mounted) {
      setState(() => _state = _CameraState.recording);
    }
    _isStartingRecording = false;

    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _seconds++;
      _secondsNotifier.value = _seconds;
    });
  }

  Future<void> _releaseCameraForPlayback() async {
    await _detachAndDisposeCamera(_cameraController);
  }

  Future<void> _stopRecording() async {
    if (_isStoppingRecording) return;
    _isStoppingRecording = true;
    _timer?.cancel();

    // 1. Instantly pause background music synchronously so sound stops without delay
    StudioMusicPlaybackService.directPause();
    unawaited(StudioMusicPlaybackService.pause());

    final controller = _cameraController;
    String? savedPath;

    // 2. Stop camera video recording cleanly while session is active
    if (controller != null && controller.value.isRecordingVideo) {
      try {
        final XFile videoFile = await controller.stopVideoRecording();
        savedPath = videoFile.path;
        debugPrint('Recorded video saved to: $savedPath');
      } catch (e) {
        debugPrint('Error stopping video recording: $e');
      }
    }

    // 3. Release camera hardware
    await _releaseCameraForPlayback();
    // Give CameraX / MediaCodec time to fully release before ExoPlayer opens the file.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    _isStoppingRecording = false;

    if (!mounted) return;

    if (savedPath == null || savedPath.isEmpty) {
      _seconds = 0;
      _secondsNotifier.value = 0;
      setState(() {
        _state = _CameraState.idle;
        _recordedVideoReady = false;
        _recordedVideoPlaying = false;
        _recordedVideoError = false;
      });
      await _initDeviceCamera();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Recording failed. Please try again.')),
      );
      return;
    }

    final durationSecs = _seconds > 0 ? _seconds.toDouble() : 10.0;
    final playablePath =
        await StudioVideoPlayerUtils.prepareLocalRecordingForPlayback(savedPath) ??
            savedPath;
    savedPath = playablePath;
    if (!mounted) return;
    context.read<StudioCubit>().setRecordedVideoPath(
          savedPath,
          clearMergedClips: true,
          resetTrim: true,
        );
    context.read<StudioCubit>().setRecordedDuration(_timerText, resetTrim: true);

    final studio = context.read<StudioCubit>();
    if (studio.selectedTrack != null || studio.selectedMusic != null) {
      studio.updateMusicCrop(studio.musicStartSeconds, durationSecs);
      // Keep clip audio muted for edit (speaker bleed); leave mic mute alone.
      studio.setOriginalAudioVolume(0.0);
    }

    // Release music playback so preview screen audio starts fresh without conflict
    await StudioMusicPlaybackService.releaseForVideoPlayback();

    // Clear any previous cached frames for this path so new recording never reuses old frames
    VideoThumbnailGenerator.clearCacheForVideo(savedPath);

    // Pre-generate and cache thumbnail for the newly recorded video immediately
    try {
      final thumbFile = await VideoThumbnailGenerator.generateThumbnailFromVideo(savedPath);
      if (thumbFile != null && await thumbFile.exists()) {
        final bytes = await thumbFile.readAsBytes();
        if (bytes.isNotEmpty) {
          studio.setSelectedThumbnailPath(thumbFile.path);
          AppImage.cacheThumbnail(savedPath, bytes);
          AppImage.cacheThumbnail(thumbFile.path, bytes);
        }
      }
    } catch (e) {
      debugPrint('Pre-generating thumbnail in camera error: $e');
    }

    if (mounted) {
      if (_isFilterSheetOpen) {
        Navigator.of(context, rootNavigator: true).pop();
        _isFilterSheetOpen = false;
      }
      setState(() {
        _state = _CameraState.idle;
        _seconds = 0;
        _secondsNotifier.value = 0;
      });
      final editId = _challenge['id']?.toString().trim() ?? '';
      await context.push(
        editId.isNotEmpty
            ? '${AppRoutes.studioEditVideo}?id=$editId'
            : AppRoutes.studioEditVideo,
      );
      if (mounted) {
        _retake();
      }
    }
  }

  void setRecordedDuration(String duration) {
    if (mounted) {
      context.read<StudioCubit>().setRecordedDuration(duration);
    }
  }

  Future<void> _initRecordedVideoPreview(String path) async {
    final oldController = _recordedVideoController;
    _recordedVideoController = null;

    if (mounted) {
      setState(() {
        _recordedVideoReady = false;
        _recordedVideoPlaying = false;
        _recordedVideoError = false;
      });
    }

    if (oldController != null) {
      try {
        await oldController.dispose();
      } catch (_) {}
    }

    VideoPlayerController? controller;
    // Outer retries on top of utils retries — covers flaky CameraX handoff.
    for (var attempt = 1; attempt <= 3; attempt++) {
      try {
        controller = await StudioVideoPlayerUtils.initializeRecordedVideo(
          path,
          autoPlay: true,
          loop: true,
          copyToStableTemp: true,
        );
      } catch (e) {
        debugPrint('Recorded preview init error (attempt $attempt): $e');
        controller = null;
      }
      if (controller != null && controller.value.isInitialized) break;
      controller = null;
      if (attempt < 3) {
        await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
      }
    }

    if (!mounted) {
      await controller?.dispose();
      return;
    }

    if (controller != null && controller.value.isInitialized) {
      final studio = context.read<StudioCubit>();
      final hasBgm = studio.selectedMusic != null || studio.selectedTrack != null;
      try {
        await controller.setVolume((studio.isMuted || hasBgm) ? 0.0 : 1.0);
      } catch (_) {}
      try {
        await controller.setPlaybackSpeed(studio.speedMultiplier);
      } catch (_) {}
      if (!controller.value.isPlaying) {
        try {
          await controller.play();
        } catch (_) {}
      }
      if (hasBgm) {
        unawaited(StudioMusicPlaybackService.playForEditor(studio, 0));
      }
      setState(() {
        _recordedVideoController = controller;
        _recordedVideoReady = true;
        _recordedVideoPlaying = controller!.value.isPlaying;
        _recordedVideoError = false;
      });
    } else {
      setState(() {
        _recordedVideoReady = false;
        _recordedVideoError = true;
      });
    }
  }

  void _toggleRecordedVideoPlayback() {
    final controller = _recordedVideoController;
    if (controller == null || !_recordedVideoReady) return;

    final studio = context.read<StudioCubit>();
    final hasBgm = studio.selectedMusic != null || studio.selectedTrack != null;

    if (controller.value.isPlaying) {
      controller.pause();
      if (hasBgm) {
        unawaited(StudioMusicPlaybackService.pause());
      }
      setState(() => _recordedVideoPlaying = false);
    } else {
      controller.play();
      if (hasBgm) {
        unawaited(StudioMusicPlaybackService.playForEditor(
          studio,
          controller.value.position.inMilliseconds,
        ));
      }
      setState(() => _recordedVideoPlaying = true);
    }
  }

  void _retake() async {
    _timer?.cancel();
    final oldController = _recordedVideoController;
    _recordedVideoController = null;
    _recordedVideoReady = false;
    _recordedVideoPlaying = false;
    if (mounted) setState(() {});

    await StudioMusicPlaybackService.stop();
    try {
      await oldController?.dispose();
    } catch (_) {}
    if (mounted) {
      final studio = context.read<StudioCubit>();
      studio.setRecordedVideoPath(null);
      studio.setMuted(false);
    }
    try {
      await _cameraController?.resumePreview();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _seconds = 0;
        _secondsNotifier.value = 0;
        _state = _CameraState.idle;
        _recordedVideoReady = false;
        _recordedVideoPlaying = false;
        _recordedVideoError = false;
      });
      await _initDeviceCamera();
    }
  }

  Future<bool> _switchActiveCamera(
    CameraDescription nextCam, {
    required bool resumeRecording,
  }) async {
    final controller = _cameraController;
    if (controller != null && controller.value.isInitialized) {
      try {
        if (nextCam.lensDirection == CameraLensDirection.front) {
          await _disableFlashBeforeFrontSwitch(controller);
        }

        await controller.setDescription(nextCam);
        if (!mounted) return false;

        await _applyFlashForCamera(controller, nextCam);
        await _applyCameraRecordingSettings(controller);
        _livePreviewToken++;
        if (mounted) {
          setState(() {
            _cameraError = null;
          });
        }
        return true;
      } catch (e) {
        debugPrint('In-place camera switch failed: $e');
        if (nextCam.lensDirection == CameraLensDirection.front) {
          try {
            await _disableFlashBeforeFrontSwitch(controller);
            await controller.setDescription(nextCam);
            if (!mounted) return false;
            await _applyFlashForCamera(controller, nextCam);
            await _applyCameraRecordingSettings(controller);
            _livePreviewToken++;
            if (mounted) {
              setState(() {
                _cameraError = null;
              });
            }
            return true;
          } catch (retryError) {
            debugPrint('Front camera switch retry failed: $retryError');
          }
        }
      }
    }

    final switched = await _setupCameraController(nextCam);
    if (!switched || !resumeRecording) return switched;

    final newController = _cameraController;
    if (newController == null || !newController.value.isInitialized) return false;

    try {
      await _applyCameraRecordingSettings(newController);
      await newController.startVideoRecording(enablePersistentRecording: true);
      return newController.value.isRecordingVideo;
    } catch (e) {
      debugPrint('Resume recording after camera setup failed: $e');
      return false;
    }
  }

  Future<void> _handleFlipCamera() async {
    if (_isSwitchingCamera) return;
    if (_state == _CameraState.recorded) return;
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;

    final resumeRecording = _state == _CameraState.recording;

    _spinController.forward(from: 0);
    if (mounted) setState(() => _isSwitchingCamera = true);

    try {
      if (!mounted) return;
      final studioProvider = context.read<StudioCubit>();

      if (_cameras.length < 2) {
        await _refreshCameras();
      }

      final nextCam = _pickAlternateCamera();
      if (nextCam == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not switch camera on this device.')),
          );
        }
        return;
      }

      final switched = await _switchActiveCamera(
        nextCam,
        resumeRecording: resumeRecording,
      );
      if (!mounted) return;

      if (switched) {
        studioProvider.setCameraMode(
          nextCam.lensDirection == CameraLensDirection.front
              ? StudioCameraMode.front
              : StudioCameraMode.back,
        );
        setState(() {});
      } else {
        if (resumeRecording) {
          _timer?.cancel();
          setState(() => _state = _CameraState.idle);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not switch camera. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _isSwitchingCamera = false);
    }
  }

  Future<void> _toggleFlash() async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.description.lensDirection == CameraLensDirection.front) {
      if (_flashOn && mounted) setState(() => _flashOn = false);
      return;
    }

    final turnOn = !_flashOn;
    if (mounted) setState(() => _flashOn = turnOn);
    try {
      await controller.setFlashMode(turnOn ? FlashMode.torch : FlashMode.off);
    } catch (e) {
      debugPrint('Flash mode error: $e');
      if (mounted) setState(() => _flashOn = false);
    }
  }

  void _showSpeedPickerSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1B0E36),
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        final bottomInset = MediaQuery.of(ctx).padding.bottom;
        final speedsRow1 = _speeds.sublist(0, 4);
        final speedsRow2 = _speeds.sublist(4, 8);

        return BlocBuilder<StudioCubit, StudioState>(
          builder: (context, state) {
            final currentSpeed = state.selectedSpeed;

            Widget buildSpeedBtn(String s) {
              final isSelected = s == currentSpeed;
              return Expanded(
                child: GestureDetector(
                  onTap: () {
                    context.read<StudioCubit>().setSpeed(s);
                    try {
                      final multiplier = context.read<StudioCubit>().speedMultiplier;
                      _recordedVideoController?.setPlaybackSpeed(multiplier);
                    } catch (_) {}
                    Navigator.of(ctx).pop();
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: isSelected ? AppGradients.button : null,
                      color: isSelected ? null : Colors.white.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(
                        color: isSelected
                            ? Colors.white.withValues(alpha: 0.8)
                            : Colors.white.withValues(alpha: 0.18),
                        width: isSelected ? 1.5 : 1.0,
                      ),
                      boxShadow: isSelected
                          ? [
                              BoxShadow(
                                color: const Color(0xFFFF3D77).withValues(alpha: 0.4),
                                blurRadius: 10,
                                offset: const Offset(0, 4),
                              ),
                            ]
                          : null,
                    ),
                    child: Text(
                      s,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              );
            }

            return Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 24 + bottomInset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Camera Recording Speed',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      GestureDetector(
                        onTap: () => Navigator.of(ctx).pop(),
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(alpha: 0.12),
                          ),
                          child: const Icon(Icons.close, size: 16, color: Colors.white70),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      for (int i = 0; i < speedsRow1.length; i++) ...[
                        buildSpeedBtn(speedsRow1[i]),
                        if (i < speedsRow1.length - 1) const SizedBox(width: 8),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      for (int i = 0; i < speedsRow2.length; i++) ...[
                        buildSpeedBtn(speedsRow2[i]),
                        if (i < speedsRow2.length - 1) const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _showFiltersPickerSheet(BuildContext context) async {
    if (_state == _CameraState.recording) return;

    final studio = context.read<StudioCubit>();
    if (studio.state.filtersConfig == null) {
      unawaited(studio.loadFiltersConfig());
    }

    _isFilterSheetOpen = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: const Color(0xFF1B0E36).withValues(alpha: 0.95),
        barrierColor: Colors.black.withValues(alpha: 0.25),
        isScrollControlled: true,
        useSafeArea: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (sheetContext) {
          return BlocBuilder<StudioCubit, StudioState>(
            bloc: studio,
            builder: (context, state) {
              final bottomInset = MediaQuery.of(sheetContext).padding.bottom;
              final config = state.filtersConfig;
              final List<StudioFilterItem> filtersList = () {
                final baseList = (config != null && config.filters.isNotEmpty)
                    ? config.filters
                    : AppFilterUtils.presets
                        .map((p) => StudioFilterItem(key: p.id, name: p.label))
                        .toList();

                final existingKeys = baseList.map((f) => f.key.toLowerCase()).toSet();
                final merged = List<StudioFilterItem>.from(baseList);
                for (final preset in AppFilterUtils.presets) {
                  if (!existingKeys.contains(preset.id.toLowerCase())) {
                    merged.add(StudioFilterItem(key: preset.id, name: preset.label));
                  }
                }
                return merged;
              }();

              final selectedFilter = state.selectedFilter;
              final beautyOn = state.beautyOn;
              final beautyIntensity = state.beautyIntensity;
              final showBeauty = config?.beautyFilterAvailable ?? true;

              return Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + bottomInset),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.auto_awesome, color: AppColors.purple, size: 18),
                            const SizedBox(width: 8),
                            const Text(
                              'Filters & Effects',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            if (selectedFilter != 'natural' || beautyOn)
                              GestureDetector(
                                onTap: () {
                                  studio.setFilter('natural');
                                  studio.setBeautyOn(false);
                                },
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 12),
                                  child: Text(
                                    'Reset',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.7),
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            GestureDetector(
                              onTap: () => Navigator.of(sheetContext).pop(),
                              child: Container(
                                padding: const EdgeInsets.all(4),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white.withValues(alpha: 0.12),
                                ),
                                child: const Icon(Icons.close, size: 16, color: Colors.white70),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      height: 94,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                        itemCount: filtersList.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 14),
                        itemBuilder: (context, i) {
                          final item = filtersList[i];
                          final preset = AppFilterUtils.presets.firstWhere(
                            (p) => p.id.toLowerCase() == item.key.toLowerCase(),
                            orElse: () => FilterPreset(
                              id: item.key,
                              label: item.name,
                              icon: Icons.auto_awesome,
                              gradient: const [Color(0xFFC9C2FF), Color(0xFF8B3DFF)],
                            ),
                          );
                          final active = selectedFilter == preset.id;
                          return GestureDetector(
                            onTap: () => studio.setFilter(preset.id),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  width: 54,
                                  height: 54,
                                  padding: const EdgeInsets.all(2.5),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: active ? AppColors.purple : Colors.white.withValues(alpha: 0.2),
                                      width: active ? 2.5 : 1.2,
                                    ),
                                    boxShadow: active
                                        ? [
                                            BoxShadow(
                                              color: AppColors.purple.withValues(alpha: 0.45),
                                              blurRadius: 10,
                                              spreadRadius: 2,
                                            ),
                                          ]
                                        : null,
                                  ),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: LinearGradient(colors: preset.gradient),
                                    ),
                                    child: Icon(
                                      preset.icon,
                                      size: 22,
                                      color: active ? Colors.white : Colors.white.withValues(alpha: 0.9),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                SizedBox(
                                  width: 62,
                                  child: Text(
                                    item.name.isNotEmpty ? item.name : preset.label,
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                                      color: active ? AppColors.purple : Colors.white70,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    if (showBeauty) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.face_retouching_natural,
                                      size: 18,
                                      color: beautyOn ? AppColors.purple : Colors.white70,
                                    ),
                                    const SizedBox(width: 8),
                                    const Text(
                                      'Beauty Smooth',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                                Transform.scale(
                                  scale: 0.8,
                                  child: Switch(
                                    value: beautyOn,
                                    activeThumbColor: AppColors.purple,
                                    activeTrackColor: AppColors.purple.withValues(alpha: 0.4),
                                    onChanged: (v) => studio.setBeautyOn(v),
                                  ),
                                ),
                              ],
                            ),
                            if (beautyOn) ...[
                              Row(
                                children: [
                                  const Text(
                                    'Smoothness',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.white60,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    '${beautyIntensity.round()}%',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.purple,
                                    ),
                                  ),
                                ],
                              ),
                              SliderTheme(
                                data: SliderTheme.of(sheetContext).copyWith(
                                  trackHeight: 3,
                                  activeTrackColor: AppColors.purple,
                                  inactiveTrackColor: Colors.white.withValues(alpha: 0.15),
                                  thumbColor: Colors.white,
                                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                                ),
                                child: Slider(
                                  value: beautyIntensity,
                                  min: 0,
                                  max: 100,
                                  onChanged: (v) => studio.setBeautyIntensity(v),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          );
        },
      );
    } finally {
      _isFilterSheetOpen = false;
    }
  }

  Widget _buildCameraViewfinder() {
    final controller = _cameraController;
    final hasFatalError = controller != null &&
        controller.value.hasError &&
        !_isIgnorableCameraError(controller.value.errorDescription);
    final isLiveReady = controller != null &&
        controller.value.isInitialized &&
        !hasFatalError &&
        !_isSwitchingCamera;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Base studio viewfinder background with animated live feel
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF100727),
                Color(0xFF1F0C48),
                Color(0xFF140833),
              ],
            ),
          ),
          child: Stack(
            children: [
              // Rule of thirds grid lines
              Positioned.fill(
                child: CustomPaint(
                  painter: _StudioGridPainter(),
                ),
              ),
              // Center focus reticle
              Center(
                child: Container(
                  width: 90,
                  height: 90,
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.25),
                      width: 1.2,
                    ),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Center(
                    child: Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: AppColors.purple,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Live camera texture when ready (with pinch-to-zoom & tap-to-focus)
        if (isLiveReady)
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onScaleStart: (_) => _baseZoom = _currentZoom,
                  onScaleUpdate: (details) {
                    if (details.scale != 1.0 && _maxZoom > _minZoom) {
                      unawaited(_setZoom(_baseZoom * details.scale));
                    }
                  },
                  onTapUp: (details) => _handleTapToFocus(details, constraints),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      IgnorePointer(
                        child: _LiveCameraPreview(
                          key: ValueKey(_livePreviewToken),
                          controller: controller,
                          isActive: () => identical(_cameraController, controller),
                          isIgnorableError: _isIgnorableCameraError,
                        ),
                      ),
                      if (_focusIndicatorOffset != null)
                        Positioned(
                          left: (_focusIndicatorOffset!.dx - 32).clamp(
                            8.0,
                            (constraints.maxWidth - 72).clamp(8.0, double.infinity),
                          ),
                          top: (_focusIndicatorOffset!.dy - 32).clamp(
                            8.0,
                            (constraints.maxHeight - 72).clamp(8.0, double.infinity),
                          ),
                          child: IgnorePointer(
                            child: Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: const Color(0xFFFFD600),
                                  width: 2,
                                ),
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                        ),
                      if (_showZoomBadge && _maxZoom > _minZoom)
                        Positioned(
                          bottom: 155,
                          left: 0,
                          right: 0,
                          child: IgnorePointer(
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Text(
                                  '${_currentZoom.toStringAsFixed(1)}x',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),

        if (_isCameraInitializing && !isLiveReady)
          const Center(
            child: CircularProgressIndicator(
              color: AppColors.purple,
              strokeWidth: 3,
            ),
          ),

        if (_cameraError != null && !isLiveReady)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.videocam_off, color: Colors.white54, size: 40),
                  const SizedBox(height: 12),
                  Text(
                    _cameraError!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextButton(
                    onPressed: _initDeviceCamera,
                    child: const Text('Retry Camera'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildRecordedVideoPreview() {
    final controller = _recordedVideoController;
    final isReady = controller != null &&
        _recordedVideoReady &&
        controller.value.isInitialized;

    if (!isReady) {
      return Container(
        color: const Color(0xFF150C2B),
        child: Center(
          child: _recordedVideoError
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline, color: Colors.white54, size: 36),
                    const SizedBox(height: 10),
                    Text(
                      'Could not play video preview',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.8),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextButton(
                      onPressed: () {
                        final path = context.read<StudioCubit>().recordedVideoPath;
                        if (path != null) {
                          setState(() => _recordedVideoError = false);
                          _initRecordedVideoPreview(path);
                        }
                      },
                      child: const Text('Retry'),
                    ),
                  ],
                )
              : const CircularProgressIndicator(
                  color: AppColors.purple,
                  strokeWidth: 3,
                ),
        ),
      );
    }

    final readyController = controller;

    return LayoutBuilder(
      builder: (context, constraints) {
        var videoAspectRatio = readyController.value.aspectRatio;
        final size = readyController.value.size;
        if (size.width > 0 && size.height > 0) {
          videoAspectRatio = size.width / size.height;
        }

        if (constraints.maxHeight > constraints.maxWidth && videoAspectRatio > 1.0) {
          videoAspectRatio = 1 / videoAspectRatio;
        } else if (constraints.maxWidth > constraints.maxHeight && videoAspectRatio < 1.0 && videoAspectRatio > 0) {
          videoAspectRatio = 1 / videoAspectRatio;
        }

        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.center,
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: constraints.maxWidth,
                height: videoAspectRatio > 0
                    ? constraints.maxWidth / videoAspectRatio
                    : constraints.maxHeight,
                child: VideoPlayer(readyController),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildMainViewfinder(StudioCubit studioProvider) {
    if (_state == _CameraState.recorded) {
      return AppFilterUtils.buildFilteredView(
        filterId: studioProvider.recordingFilter,
        beautyOn: studioProvider.recordingBeautyOn,
        beautyIntensity: studioProvider.recordingBeautyIntensity,
        child: _buildRecordedVideoPreview(),
      );
    }

    final activeFilter = _state == _CameraState.recording
        ? studioProvider.recordingFilter
        : studioProvider.selectedFilter;
    final activeBeautyOn = _state == _CameraState.recording
        ? studioProvider.recordingBeautyOn
        : studioProvider.beautyOn;
    final activeBeautyIntensity = _state == _CameraState.recording
        ? studioProvider.recordingBeautyIntensity
        : studioProvider.beautyIntensity;

    return AppFilterUtils.buildFilteredView(
      filterId: activeFilter,
      beautyOn: activeBeautyOn,
      beautyIntensity: activeBeautyIntensity,
      performanceMode: _state == _CameraState.recording,
      child: _buildCameraViewfinder(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final challenge = _challenge;
    final studioProvider = context.watch<StudioCubit>();
    final isFrontCamera = studioProvider.isFrontCamera;

    return Scaffold(
      backgroundColor: const Color(0xFF150C2B),
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildMainViewfinder(studioProvider),

          if (_state == _CameraState.recorded)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _toggleRecordedVideoPlayback,
                child: Center(
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _recordedVideoPlaying ? 0.0 : 1.0,
                      duration: const Duration(milliseconds: 200),
                      child: Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.black.withValues(alpha: 0.4),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.7),
                            width: 1.5,
                          ),
                        ),
                        child: const Icon(
                          Icons.play_arrow,
                          color: Colors.white,
                          size: 32,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

          // Gradient overlay & recording border indicator
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x8C0A0519),
                    Color(0x0D0A0519),
                    Color(0x1A0A0519),
                    Color(0xBF0A0519),
                  ],
                  stops: [0, 0.2, 0.6, 1],
                ),
                border: _state == _CameraState.recording
                    ? Border.all(color: const Color(0xD9FF3D77), width: 3.5)
                    : null,
              ),
            ),
          ),

          SafeArea(
            child: Column(
              children: [
                // Top Header Bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _CircleBtn(icon: Icons.chevron_left, onTap: () => context.pop()),
                      Column(
                        children: [
                          const Text(
                            'Artable Studio',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 2),
                          // Camera Position Badge
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  isFrontCamera ? Icons.person : Icons.photo_camera,
                                  size: 10,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  isFrontCamera ? 'FRONT CAM' : 'BACK CAM',
                                  style: const TextStyle(
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 38),
                    ],
                  ),
                ),
                const SizedBox(height: 10),

                // Selected Music Banner Button (Instagram Style)
                if (_state != _CameraState.recorded) ...[
                  BlocSelector<StudioCubit, StudioState, (FreeToUseTrack?, String?, int)>(
                    selector: (studio) => (
                      studio.selectedTrack,
                      studio.selectedMusic,
                      studio.musicCropDuration.toInt(),
                    ),
                    builder: (context, musicData) {
                      final selectedTrack = musicData.$1;
                      final selectedMusic = musicData.$2;
                      final cropDuration = musicData.$3;

                      return GestureDetector(
                        onTap: () async {
                          await context.push('${AppRoutes.studioMusic}?id=${challenge['id']}');
                          if (mounted) {
                            _lastPreloadedTrackId = null;
                            _preloadSelectedMusic();
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.music_note, size: 14, color: Color(0xFFFF528E)),
                              const SizedBox(width: 6),
                              ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 180),
                                child: Text(
                                  selectedMusic ?? 'Add Music',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (selectedTrack != null) ...[
                                const SizedBox(width: 6),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    final studio = context.read<StudioCubit>();
                                    SongTrimmerSheet.show(
                                      context,
                                      track: selectedTrack,
                                      initialStart: studio.musicStartSeconds,
                                      initialDuration: studio.musicCropDuration,
                                      popParentOnApply: false,
                                      onApplied: () {
                                        final s = context.read<StudioCubit>();
                                        StudioMusicPlaybackService.invalidateLoadedTrack();
                                        unawaited(StudioMusicPlaybackService.preloadForStudio(s));
                                      },
                                    );
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: AppColors.purple,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '${cropDuration}s',
                                      style: const TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.w800,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    final studio = context.read<StudioCubit>();
                                    studio.setSelectedTrack(null);
                                    _lastPreloadedTrackId = null;
                                    unawaited(StudioMusicPlaybackService.stop());
                                  },
                                  child: const Icon(
                                    Icons.close_rounded,
                                    size: 14,
                                    color: Colors.white70,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                ],

                // Live Recording Timer Indicator
                ValueListenableBuilder<int>(
                  valueListenable: _secondsNotifier,
                  builder: (context, seconds, _) {
                    final m = (seconds ~/ 60).toString().padLeft(2, '0');
                    final s = (seconds % 60).toString().padLeft(2, '0');
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (_state == _CameraState.recording)
                          Container(
                            width: 8,
                            height: 8,
                            margin: const EdgeInsets.only(right: 7),
                            decoration: const BoxDecoration(
                              color: Color(0xFFFF3D3D),
                              shape: BoxShape.circle,
                            ),
                          ),
                        Text(
                          '$m:$s',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                            color: Colors.white,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const Spacer(),

                // Control Bar (hidden when video is recorded)
                if (_state != _CameraState.recorded) ...[
                  BlocBuilder<StudioCubit, StudioState>(
                    builder: (context, studioState) {
                      final isMuted = studioState.isMuted;
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            // Flip Camera Button
                            _ControlItem(
                              icon: Icons.cameraswitch,
                              label: isFrontCamera ? 'Back' : 'Front',
                              spinning: _isSwitchingCamera ? _spinController : null,
                              onTap: !_isSwitchingCamera &&
                                      (_cameraController?.value.isInitialized ?? false)
                                  ? () => unawaited(_handleFlipCamera())
                                  : null,
                            ),
                            const SizedBox(width: 14),
                            _ControlItem(
                              icon: _flashOn ? Icons.flash_on : Icons.flash_off,
                              label: 'Flash',
                              active: _flashOn,
                              onTap: _toggleFlash,
                            ),
                            const SizedBox(width: 14),
                            // Mute / Unmute Button
                            _ControlItem(
                              icon: isMuted ? Icons.volume_off : Icons.volume_up,
                              label: isMuted ? 'Muted' : 'Mute',
                              active: isMuted,
                              disabled: _state == _CameraState.recording,
                              onTap: _state == _CameraState.recording
                                  ? null
                                  : () async {
                                      final studio = context.read<StudioCubit>();
                                      studio.toggleMute();
                                      if (_cameraController != null &&
                                          _cameraController!.value.isInitialized) {
                                        await _setupCameraController(_cameraController!.description);
                                      }
                                    },
                            ),
                            const SizedBox(width: 14),
                            _ControlItem(
                              icon: Icons.timer_outlined,
                              label: 'Timer',
                              active: _timerActive,
                              disabled: _state == _CameraState.recording,
                              onTap: _state == _CameraState.recording
                                  ? null
                                  : () => setState(() => _timerActive = !_timerActive),
                            ),
                            const SizedBox(width: 14),
                            _ControlItem(
                              icon: Icons.auto_awesome,
                              label: 'Filters',
                              active: studioState.selectedFilter != 'natural' || studioState.beautyOn,
                              disabled: _state == _CameraState.recording,
                              onTap: _state == _CameraState.recording
                                  ? null
                                  : () => _showFiltersPickerSheet(context),
                            ),
                            const SizedBox(width: 14),
                            _ControlItem(
                              icon: Icons.bolt,
                              label: studioState.selectedSpeed,
                              active: studioState.selectedSpeed != '1x',
                              disabled: _state == _CameraState.recording,
                              onTap: _state == _CameraState.recording
                                  ? null
                                  : () => _showSpeedPickerSheet(context),
                            ),
                            const SizedBox(width: 14),
                            _ControlItem(
                              icon: Icons.music_note,
                              label: 'Music',
                              active: studioState.selectedTrack != null,
                              disabled: _state == _CameraState.recording,
                              onTap: _state == _CameraState.recording
                                  ? null
                                  : () async {
                                      await context.push(
                                        '${AppRoutes.studioMusic}?id=${challenge['id']}',
                                      );
                                      if (mounted) {
                                        _lastPreloadedTrackId = null;
                                        _preloadSelectedMusic();
                                      }
                                    },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 14),
                ],

                // Record Shutter Button
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_state == _CameraState.recorded)
                        _SideBtn(icon: Icons.refresh, onTap: _retake)
                      else
                        const SizedBox(width: 52),
                      const SizedBox(width: 34),
                      if (_state != _CameraState.recorded)
                        GestureDetector(
                          onTap: _isCameraInitializing ||
                                  _cameraController == null ||
                                  !(_cameraController?.value.isInitialized ?? false)
                              ? null
                              : () {
                                  if (_state == _CameraState.idle) {
                                    _startRecording();
                                  } else if (_state == _CameraState.recording) {
                                    _stopRecording();
                                  }
                                },
                          child: SizedBox(
                            width: 76,
                            height: 76,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                ValueListenableBuilder<int>(
                                  valueListenable: _secondsNotifier,
                                  builder: (context, seconds, _) {
                                    final cycleSeconds = seconds == 0
                                        ? 0
                                        : (seconds % 60 == 0 ? 60 : seconds % 60);
                                    final ringOffset =
                                        _ringLength - (_ringLength * cycleSeconds / 60);
                                    return Transform.rotate(
                                      angle: -math.pi / 2,
                                      child: CustomPaint(
                                        size: const Size(76, 76),
                                        painter: _RecordRingPainter(
                                          progressOffset: ringOffset,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  width: _state == _CameraState.recording ? 30 : 56,
                                  height: _state == _CameraState.recording ? 30 : 56,
                                  decoration: BoxDecoration(
                                    gradient: AppGradients.button,
                                    borderRadius: BorderRadius.circular(
                                      _state == _CameraState.recording ? 8 : 28,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0xFFFF3D77).withValues(alpha: 0.45),
                                        blurRadius: 16,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        const SizedBox(width: 76),
                      const SizedBox(width: 34),
                      if (_state == _CameraState.recorded)
                        _SideBtn(
                          icon: Icons.check,
                          gradient: true,
                          onTap: () async {
                            final oldRec = _recordedVideoController;
                            _recordedVideoController = null;
                            _recordedVideoReady = false;
                            if (mounted) setState(() {});

                            await StudioMusicPlaybackService.releaseForVideoPlayback();
                            try {
                              await oldRec?.dispose();
                            } catch (_) {}

                            if (!context.mounted) return;
                            final studio = context.read<StudioCubit>();
                            if (studio.recordedVideoPath == null || studio.recordedVideoPath!.isEmpty) {
                              final controller = _cameraController;
                              if (controller != null && controller.value.isRecordingVideo) {
                                await _stopRecording();
                              }
                            }
                            final videoPath = studio.recordedVideoPath;
                            if (context.mounted && videoPath != null && videoPath.isNotEmpty) {
                              final editId =
                                  challenge['id']?.toString().trim() ?? '';
                              context.push(
                                editId.isNotEmpty
                                    ? '${AppRoutes.studioEditVideo}?id=$editId'
                                    : AppRoutes.studioEditVideo,
                              );
                            } else if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Recorded video not found. Please retake.')),
                              );
                            }
                          },
                        )
                      else
                        const SizedBox(width: 52),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveCameraPreview extends StatelessWidget {
  const _LiveCameraPreview({
    super.key,
    required this.controller,
    required this.isActive,
    required this.isIgnorableError,
  });

  final CameraController controller;
  final bool Function() isActive;
  final bool Function(String?) isIgnorableError;

  bool get _hasFatalError =>
      controller.value.hasError &&
      !isIgnorableError(controller.value.errorDescription);

  @override
  Widget build(BuildContext context) {
    if (!isActive() || !controller.value.isInitialized || _hasFatalError) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (!isActive() || !controller.value.isInitialized || _hasFatalError) {
          return const SizedBox.shrink();
        }

        final previewSize = controller.value.previewSize;
        var cameraAspectRatio = controller.value.aspectRatio;
        if (cameraAspectRatio <= 0 && previewSize != null && previewSize.height > 0) {
          cameraAspectRatio = previewSize.width / previewSize.height;
        }
        if (constraints.maxHeight > constraints.maxWidth && cameraAspectRatio > 1.0) {
          cameraAspectRatio = 1 / cameraAspectRatio;
        } else if (constraints.maxWidth > constraints.maxHeight && cameraAspectRatio < 1.0 && cameraAspectRatio > 0) {
          cameraAspectRatio = 1 / cameraAspectRatio;
        }

        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.center,
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: constraints.maxWidth,
                height: cameraAspectRatio > 0
                    ? constraints.maxWidth / cameraAspectRatio
                    : constraints.maxHeight,
                child: CameraPreview(controller),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RecordRingPainter extends CustomPainter {
  _RecordRingPainter({required this.progressOffset});
  final double progressOffset;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    const radius = 42.0;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = Colors.white.withValues(alpha: 0.25),
    );
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawArc(
      rect,
      0,
      2 * math.pi * (1 - progressOffset / 264),
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round
        ..shader = const SweepGradient(
          colors: [Color(0xFFFF3D77), Color(0xFF8B3DFF)],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _RecordRingPainter oldDelegate) =>
      oldDelegate.progressOffset != progressOffset;
}

class _CircleBtn extends StatelessWidget {
  const _CircleBtn({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
        ),
        child: Icon(icon, size: 17, color: Colors.white),
      ),
    );
  }
}

class _SideBtn extends StatelessWidget {
  const _SideBtn({required this.icon, required this.onTap, this.gradient = false});
  final IconData icon;
  final VoidCallback onTap;
  final bool gradient;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: gradient ? AppGradients.button : null,
          color: gradient ? null : Colors.white.withValues(alpha: 0.14),
          border: gradient ? null : Border.all(color: Colors.white.withValues(alpha: 0.24)),
        ),
        child: Icon(icon, size: 20, color: Colors.white),
      ),
    );
  }
}

class _ControlItem extends StatelessWidget {
  const _ControlItem({
    required this.icon,
    required this.label,
    this.onTap,
    this.active = false,
    this.disabled = false,
    this.spinning,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;
  final bool disabled;
  final AnimationController? spinning;

  @override
  Widget build(BuildContext context) {
    final effectiveActive = active && !disabled;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Opacity(
        opacity: (disabled || onTap == null) ? 0.38 : 1.0,
        child: Column(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: effectiveActive ? AppGradients.button : null,
                color: effectiveActive ? null : Colors.white.withValues(alpha: 0.14),
                border: effectiveActive ? null : Border.all(color: Colors.white.withValues(alpha: 0.2)),
              ),
              child: spinning != null
                  ? RotationTransition(
                      turns: spinning!,
                      child: Icon(icon, size: 15, color: Colors.white),
                    )
                  : Icon(icon, size: 15, color: Colors.white),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w700,
                color: effectiveActive ? Colors.white : Colors.white.withValues(alpha: 0.85),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StudioGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.1)
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;

    final x1 = size.width / 3;
    final x2 = size.width * 2 / 3;
    final y1 = size.height / 3;
    final y2 = size.height * 2 / 3;

    canvas.drawLine(Offset(x1, 0), Offset(x1, size.height), paint);
    canvas.drawLine(Offset(x2, 0), Offset(x2, size.height), paint);
    canvas.drawLine(Offset(0, y1), Offset(size.width, y1), paint);
    canvas.drawLine(Offset(0, y2), Offset(size.width, y2), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}


