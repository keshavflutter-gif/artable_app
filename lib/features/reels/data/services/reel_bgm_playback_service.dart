import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import 'package:artable_app/core/utils/media_url_utils.dart';

/// Shared BGM player for Challenge Arena / trending reels / video detail.
///
/// Rules:
/// - Only one reel owns playback (`_activeReelId`).
/// - `_wantPlaying` gates ALL resume paths — pause / close / ads / swipe must
///   clear it (via [killNow]) so in-flight [sync] cannot revive audio after exit.
/// - Landing on a reel with no music must [silenceForReel].
/// - Video loop / scrub must call [sync] with `forceSeek: true` so music
///   restarts at `startMs + videoPosition` with the slider.
class ReelBgmPlaybackService {
  ReelBgmPlaybackService._();

  static AudioPlayer? _player;
  static String? _loadedUrl;
  static int _loadedStartMs = -1;
  static int _loadedCropMs = -1;
  static String? _activeReelId;
  static bool _wantPlaying = false;
  static int _epoch = 0;
  static bool _sessionConfigured = false;
  static Future<void> _chain = Future.value();
  /// While true, [sync]/[ensurePlaying] are no-ops — used when Share/Comments
  /// cover the feed before widgets rebuild with forcePaused.
  static bool _navigationLocked = false;
  static final Map<String, Future<File?>> _audioCacheInFlight = {};
  static final Map<String, String> _audioLocalPaths = {};
  static Directory? _bgmCacheDir;

  static Future<Directory> _getBgmCacheDir() async {
    if (_bgmCacheDir != null) return _bgmCacheDir!;
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}/bgm_cache');
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return _bgmCacheDir = dir;
  }

  static String _cacheKey(String url) =>
      md5.convert(utf8.encode(url.trim())).toString();

  static Future<File?> _getCachedAudioFile(String url) async {
    final resolved = MediaUrlUtils.resolve(url).trim();
    if (resolved.isEmpty) return null;
    if (!resolved.startsWith('http://') && !resolved.startsWith('https://')) {
      final f = File(resolved.replaceFirst('file://', ''));
      if (f.existsSync() && f.lengthSync() > 1024) return f;
      return null;
    }
    final knownPath = _audioLocalPaths[resolved];
    if (knownPath != null) {
      final f = File(knownPath);
      if (f.existsSync() && f.lengthSync() > 4096) return f;
    }
    try {
      final dir = await _getBgmCacheDir();
      final f = File('${dir.path}/${_cacheKey(resolved)}.audio');
      if (f.existsSync() && f.lengthSync() > 4096) {
        _audioLocalPaths[resolved] = f.path;
        return f;
      }
    } catch (_) {}
    return null;
  }

  /// Downloads [rawUrl] into local disk cache so subsequent plays start with 0 lag.
  static Future<File?> precacheAudioUrl(String? rawUrl) async {
    if (rawUrl == null || rawUrl.trim().isEmpty || rawUrl.trim() == 'null') {
      return null;
    }
    final resolved = MediaUrlUtils.resolve(rawUrl).trim();
    if (!resolved.startsWith('http://') && !resolved.startsWith('https://')) {
      return _getCachedAudioFile(resolved);
    }
    final existing = await _getCachedAudioFile(resolved);
    if (existing != null) return existing;

    final inflight = _audioCacheInFlight[resolved];
    if (inflight != null) return inflight;

    final future = () async {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client.getUrl(Uri.parse(resolved));
        final res = await req.close().timeout(const Duration(seconds: 20));
        if (res.statusCode < 200 || res.statusCode >= 300) return null;
        final dir = await _getBgmCacheDir();
        final tmpFile = File('${dir.path}/${_cacheKey(resolved)}.part');
        final outFile = File('${dir.path}/${_cacheKey(resolved)}.audio');
        final sink = tmpFile.openWrite();
        await res.forEach(sink.add);
        await sink.flush();
        await sink.close();
        if (tmpFile.existsSync() && tmpFile.lengthSync() > 4096) {
          if (outFile.existsSync()) outFile.deleteSync();
          tmpFile.renameSync(outFile.path);
          _audioLocalPaths[resolved] = outFile.path;
          return outFile;
        }
        if (tmpFile.existsSync()) tmpFile.deleteSync();
      } catch (e) {
        debugPrint('ReelBgmPlaybackService precache error: $e');
      } finally {
        client.close(force: true);
        _audioCacheInFlight.remove(resolved);
      }
      return null;
    }();

    _audioCacheInFlight[resolved] = future;
    return future;
  }

  static String? get activeReelId => _activeReelId;
  static bool get isWantPlaying => _wantPlaying;
  static bool get isNavigationLocked => _navigationLocked;

  static Future<T?> _enqueue<T>(Future<T> Function() action) {
    final result = _chain.then<T?>((_) => action()).catchError((Object e, StackTrace st) {
      debugPrint('ReelBgmPlaybackService op error: $e');
      return null;
    });
    _chain = result.then((_) {}, onError: (_, _) {});
    return result;
  }

  static AudioPlayer _ensurePlayer() => _player ??= AudioPlayer(
        handleInterruptions: false,
      );

  /// Immediate, synchronous kill — call this on back / close / pause / dispose
  /// BEFORE any async work so a queued [sync] cannot restart audio.
  static void killNow() {
    _epoch++;
    _wantPlaying = false;
    _activeReelId = null;
    try {
      _player?.pause();
    } catch (_) {}
  }

  /// Call when leaving a video screen (share / comments / search / etc.).
  /// Locks sync so an under-route reel timer cannot restart audio.
  ///
  /// Do NOT enqueue [halt] here — a queued halt can finish *after* resume
  /// [sync] on back-navigation and leave video playing with no music.
  static void silenceForNavigation() {
    _navigationLocked = true;
    killNow();
    // Force a fresh load on next sync after back-navigation.
    _loadedUrl = null;
    _loadedStartMs = -1;
    _loadedCropMs = -1;
    try {
      _player?.pause();
    } catch (_) {}
  }

  /// Call when returning to the video screen after a covered route pops.
  static void unlockNavigation() {
    _navigationLocked = false;
  }

  static Future<void> _configureSession() async {
    if (_sessionConfigured) return;
    try {
      final session = await AudioSession.instance;
      await session.configure(
        const AudioSessionConfiguration(
          avAudioSessionCategory: AVAudioSessionCategory.playback,
          avAudioSessionCategoryOptions:
              AVAudioSessionCategoryOptions.mixWithOthers,
          avAudioSessionMode: AVAudioSessionMode.defaultMode,
          androidAudioAttributes: AndroidAudioAttributes(
            contentType: AndroidAudioContentType.music,
            usage: AndroidAudioUsage.media,
          ),
          androidAudioFocusGainType: AndroidAudioFocusGainType.gainTransientMayDuck,
          androidWillPauseWhenDucked: false,
        ),
      );
      _sessionConfigured = true;
    } catch (e) {
      debugPrint('ReelBgmPlaybackService session config error: $e');
    }
  }

  static Future<void> sync({
    required String reelId,
    required String url,
    required int startMs,
    required int videoPositionMs,
    required bool shouldPlay,
    double speed = 1.0,
    bool forceSeek = false,
    int cropDurationMs = 0,
  }) async {
    if (_navigationLocked) {
      killNow();
      return;
    }
    await _enqueue(() => _syncLocked(
          reelId: reelId,
          url: url,
          startMs: startMs,
          videoPositionMs: videoPositionMs,
          shouldPlay: shouldPlay,
          speed: speed,
          forceSeek: forceSeek,
          cropDurationMs: cropDurationMs,
        ));
  }

  /// Warm the BGM decoder for [url] without playing — call while video inits
  /// so music is ready when video starts (avoids multi-second late audio).
  static Future<void> preload({
    required String url,
    required int startMs,
    int cropDurationMs = 0,
  }) async {
    if (_navigationLocked) return;
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty) return;
    await _enqueue(() => _preloadLocked(
          url: cleanUrl,
          startMs: startMs,
          cropDurationMs: cropDurationMs,
        ));
  }

  static Future<void> _preloadLocked({
    required String url,
    required int startMs,
    int cropDurationMs = 0,
  }) async {
    if (_navigationLocked) return;
    try {
      await _configureSession();
      final player = _ensurePlayer();
      final safeStart = startMs < 0 ? 0 : startMs;
      final safeCrop = cropDurationMs > 250 ? cropDurationMs : 0;
      final needsLoad = _loadedUrl != url ||
          _loadedStartMs != safeStart ||
          _loadedCropMs != safeCrop;
      if (needsLoad) {
        await _loadSource(
          player: player,
          url: url,
          startMs: safeStart,
          cropDurationMs: safeCrop,
        );
      }
      try {
        await player.seek(Duration(milliseconds: safeStart));
      } catch (_) {}
      try {
        await player.pause();
      } catch (_) {}
    } catch (e) {
      debugPrint('ReelBgmPlaybackService preload error: $e');
    }
  }

  /// Active reel has no BGM — claim ownership and kill any previous track.
  static Future<void> silenceForReel(String reelId) async {
    killNow();
    _activeReelId = reelId;
    await _enqueue(() => _silenceLocked(reelId));
  }

  /// Soft leave: pause only if [reelId] still owns the player.
  /// Never kill when ownership is unset — that aborts an in-flight first [sync].
  static Future<void> deactivate(String reelId) async {
    if (_activeReelId == reelId) {
      killNow();
    }
    await _enqueue(() => _deactivateLocked(reelId));
  }

  /// Hard stop for ads / page changes / screen exit.
  static Future<void> halt() async {
    killNow();
    await _enqueue(_haltLocked);
  }

  static Future<void> _silenceLocked(String reelId) async {
    _wantPlaying = false;
    _activeReelId = reelId;
    _loadedUrl = null;
    _loadedStartMs = -1;
    _loadedCropMs = -1;
    await _stopPlayerLocked();
  }

  static Future<void> _deactivateLocked(String reelId) async {
    // Another reel already owns audio — leave it alone.
    if (_activeReelId != null && _activeReelId != reelId) return;
    _wantPlaying = false;
    if (_activeReelId == reelId) {
      _activeReelId = null;
    }
    await _pauseLocked();
  }

  static Future<void> _haltLocked() async {
    _wantPlaying = false;
    _activeReelId = null;
    await _stopPlayerLocked();
  }

  static Future<void> _stopPlayerLocked() async {
    try {
      await _player?.pause();
    } catch (_) {}
    try {
      await _player?.stop();
    } catch (_) {}
  }

  static Future<void> _loadSource({
    required AudioPlayer player,
    required String url,
    required int startMs,
    required int cropDurationMs,
  }) async {
    try {
      await player.stop();
    } catch (_) {}
    final safeStart = startMs < 0 ? 0 : startMs;
    final resolvedUrl = MediaUrlUtils.resolve(url).trim();
    final cachedFile = await _getCachedAudioFile(resolvedUrl);
    if (cachedFile != null) {
      await player.setFilePath(cachedFile.path);
    } else {
      unawaited(precacheAudioUrl(resolvedUrl));
      // Prefer plain URL load — ClippingAudioSource often fails on remote MP3s
      // (end beyond stream length), which left video muted with no BGM.
      await player.setUrl(resolvedUrl).timeout(const Duration(seconds: 8));
    }
    await player.setLoopMode(LoopMode.one);
    _loadedUrl = url;
    _loadedStartMs = safeStart;
    // Crop is only used for video-window modulo when seeking, not for clipping.
    _loadedCropMs = cropDurationMs > 250 ? cropDurationMs : 0;
  }

  static Future<void> _syncLocked({
    required String reelId,
    required String url,
    required int startMs,
    required int videoPositionMs,
    required bool shouldPlay,
    double speed = 1.0,
    bool forceSeek = false,
    int cropDurationMs = 0,
  }) async {
    if (_navigationLocked) {
      _wantPlaying = false;
      await _stopPlayerLocked();
      return;
    }
    final cleanUrl = url.trim();
    if (cleanUrl.isEmpty || !shouldPlay) {
      await _silenceLocked(reelId);
      return;
    }

    final epoch = ++_epoch;
    final reelChanged = _activeReelId != reelId;
    _activeReelId = reelId;
    _wantPlaying = true;
    try {
      await _configureSession();
      if (epoch != _epoch || !_wantPlaying) return;

      final player = _ensurePlayer();
      final safeStart = startMs < 0 ? 0 : startMs;
      final safeCrop = cropDurationMs > 250 ? cropDurationMs : 0;
      final urlChanged = _loadedUrl != cleanUrl;
      final windowChanged =
          _loadedStartMs != safeStart || _loadedCropMs != safeCrop;
      if (urlChanged || windowChanged) {
        await _loadSource(
          player: player,
          url: cleanUrl,
          startMs: safeStart,
          cropDurationMs: safeCrop,
        );
        if (epoch != _epoch || !_wantPlaying) return;
      }
      if (epoch != _epoch || !_wantPlaying || _activeReelId != reelId) return;

      // Position inside the music window that should match the video clock.
      final posInWindow = safeCrop > 0
          ? (videoPositionMs % safeCrop)
          : (videoPositionMs < 0 ? 0 : videoPositionMs);
      // Absolute seek into the full track (startMs + offset in crop window).
      final targetMs = (safeStart + posInWindow).clamp(0, 3600000);

      try {
        await player.setSpeed(speed.clamp(0.4, 4.0));
      } catch (_) {}
      final currentMs = player.position.inMilliseconds;
      final drift = (currentMs - targetMs).abs();
      // Tight threshold so slider/video/music stay locked; forceSeek on loops.
      if (forceSeek ||
          urlChanged ||
          windowChanged ||
          reelChanged ||
          !player.playing ||
          drift > 250) {
        try {
          await player.seek(Duration(milliseconds: targetMs));
        } catch (_) {}
      }
      if (epoch != _epoch || !_wantPlaying || _activeReelId != reelId) return;
      await player.setVolume(1.0);
      if (epoch != _epoch || !_wantPlaying || _activeReelId != reelId) return;
      if (!player.playing) {
        // Do not await play() — it completes only when playback ends.
        unawaited(player.play());
      }
    } catch (e) {
      debugPrint('ReelBgmPlaybackService sync error: $e');
    }
  }

  /// Resume only while the owning reel still wants audio.
  static void ensurePlaying({String? reelId}) {
    try {
      if (_navigationLocked) return;
      if (!_wantPlaying || _loadedUrl == null || _activeReelId == null) return;
      if (reelId != null && _activeReelId != reelId) return;
      final player = _player;
      if (player != null && !player.playing) {
        unawaited(player.play());
      }
    } catch (_) {}
  }

  static Future<void> pause() async {
    killNow();
    await _enqueue(_pauseLocked);
  }

  static Future<void> _pauseLocked() async {
    try {
      await _player?.pause();
    } catch (_) {}
  }

  static Future<void> stop() async {
    killNow();
    _loadedUrl = null;
    _loadedStartMs = -1;
    _loadedCropMs = -1;
    await _enqueue(() async {
      _wantPlaying = false;
      _activeReelId = null;
      _loadedUrl = null;
      _loadedStartMs = -1;
      _loadedCropMs = -1;
      final player = _player;
      _player = null;
      if (player == null) return;
      try {
        await player.stop();
      } catch (_) {}
      try {
        await player.dispose();
      } catch (_) {}
    });
  }
}
