import 'dart:io';

import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'package:artable_app/core/utils/media_url_utils.dart';
import 'package:artable_app/core/utils/video_cache_manager.dart';
import 'package:artable_app/features/reels/data/services/reel_bgm_playback_service.dart';

class _ClipProbe {
  const _ClipProbe({
    required this.hasAudio,
    this.videoCodec,
    this.width,
    this.height,
    this.durationSec = 15.0,
  });

  final bool hasAudio;
  final String? videoCodec;
  final int? width;
  final int? height;
  final double durationSec;
}

/// Export-time FFmpeg helpers to merge multi-clip timelines and bake
/// original audio + background music into a single faststart MP4 for upload.
abstract final class VideoExportUtils {
  VideoExportUtils._();

  static Future<String?> _resolveLocalVideo(String rawPath) async {
    var clean = rawPath.trim();
    if (clean.isEmpty || clean == 'null') return null;

    if (clean.startsWith('file://')) {
      clean = clean.replaceFirst('file://', '');
    }
    final directFile = File(clean);
    if (await directFile.exists() && await directFile.length() > 0) {
      return directFile.path;
    }

    final resolved = MediaUrlUtils.resolve(rawPath).trim();
    if (resolved.startsWith('http://') || resolved.startsWith('https://')) {
      final cached = await VideoCacheManager.findCachedVideoFile(resolved) ??
          await VideoCacheManager.precacheVideo(resolved);
      if (cached != null && await cached.exists() && await cached.length() > 0) {
        return cached.path;
      }
      return null;
    }

    if (resolved.isNotEmpty) {
      final f = File(resolved.replaceFirst('file://', ''));
      if (await f.exists() && await f.length() > 0) return f.path;
    }
    return null;
  }

  static Future<_ClipProbe> _probeMedia(String path) async {
    try {
      final session = await FFprobeKit.getMediaInformation(path);
      final info = session.getMediaInformation();
      if (info == null) return const _ClipProbe(hasAudio: true);

      bool hasAudio = false;
      String? videoCodec;
      int? width;
      int? height;

      for (final stream in info.getStreams()) {
        final type = stream.getType();
        if (type == 'audio') {
          hasAudio = true;
        } else if (type == 'video' && videoCodec == null) {
          videoCodec = stream.getCodec();
          width = stream.getWidth();
          height = stream.getHeight();
        }
      }

      final dur = double.tryParse(info.getDuration() ?? '') ?? 15.0;
      return _ClipProbe(
        hasAudio: hasAudio,
        videoCodec: videoCodec,
        width: width,
        height: height,
        durationSec: dur > 0 ? dur : 15.0,
      );
    } catch (_) {
      return const _ClipProbe(hasAudio: true);
    }
  }

  /// Concatenates [clipPaths] (applying optional per-clip trims) into one MP4.
  /// Always normalizes video (720x1280, 30fps, yuv420p) and audio (44.1kHz stereo,
  /// synthesizing silence via anullsrc for silent clips) so mixed camera/draft
  /// clips always play seamlessly from start to finish.
  static Future<File?> mergeClipsToSingleMp4({
    required List<String> clipPaths,
    List<double>? trimStarts,
    List<double>? trimEnds,
  }) async {
    final resolvedList = await Future.wait(clipPaths.map(_resolveLocalVideo));
    final localPaths = <String>[];
    final starts = <double>[];
    final ends = <double>[];

    for (int i = 0; i < resolvedList.length; i++) {
      final resolved = resolvedList[i];
      if (resolved == null) {
        debugPrint('VideoExportUtils: could not resolve clip $i (${clipPaths[i]})');
        continue;
      }
      localPaths.add(resolved);
      final s = (trimStarts != null && i < trimStarts.length) ? trimStarts[i] : 0.0;
      final e = (trimEnds != null && i < trimEnds.length) ? trimEnds[i] : 0.0;
      starts.add(s > 0 ? s : 0.0);
      ends.add(e > s ? e : 0.0);
    }

    if (localPaths.length < 2) return null;

    final tempDir = await getTemporaryDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final outFile = File('${tempDir.path}/merged_export_$ts.mp4');

    final probes = await Future.wait(localPaths.map(_probeMedia));

    // Normalized re-encode path (handles mismatched resolutions/codecs, trims,
    // and clips without an audio stream via anullsrc).
    final inputArgs = StringBuffer();
    final filterParts = StringBuffer();
    final concatInputs = StringBuffer();
    int nextInputIdx = 0;

    for (int i = 0; i < localPaths.length; i++) {
      final escaped = localPaths[i].replaceAll('"', '\\"');
      final videoInputIdx = nextInputIdx++;
      if (starts[i] > 0) {
        inputArgs.write('-ss ${starts[i].toStringAsFixed(3)} ');
      }
      if (ends[i] > starts[i]) {
        inputArgs.write('-to ${ends[i].toStringAsFixed(3)} ');
      }
      inputArgs.write('-i "$escaped" ');

      int audioInputIdx = videoInputIdx;
      if (!probes[i].hasAudio) {
        final dur = (ends[i] > starts[i])
            ? (ends[i] - starts[i])
            : (probes[i].durationSec - starts[i]).clamp(0.5, 3600.0);
        audioInputIdx = nextInputIdx++;
        inputArgs.write(
          '-f lavfi -t ${dur.toStringAsFixed(3)} '
          '-i anullsrc=channel_layout=stereo:sample_rate=44100 ',
        );
      }

      filterParts.write(
        '[$videoInputIdx:v]scale=720:1280:force_original_aspect_ratio=decrease,'
        'pad=720:1280:(ow-iw)/2:(oh-ih)/2:black,setsar=1,fps=30,format=yuv420p[v$i];',
      );
      filterParts.write(
        '[$audioInputIdx:a]aformat=sample_rates=44100:channel_layouts=stereo[a$i];',
      );
      concatInputs.write('[v$i][a$i]');
    }

    filterParts.write('${concatInputs}concat=n=${localPaths.length}:v=1:a=1[outv][outa]');

    final cmd =
        '$inputArgs-filter_complex "$filterParts" '
        '-map "[outv]" -map "[outa]" '
        '-c:v libx264 -preset ultrafast -crf 26 -threads 0 '
        '-c:a aac -b:a 128k -movflags +faststart '
        '-y "${outFile.path}"';

    debugPrint('VideoExportUtils: normalized merging ${localPaths.length} clips...');
    final session = await FFmpegKit.execute(cmd);
    final rc = await session.getReturnCode();
    if (ReturnCode.isSuccess(rc) &&
        await outFile.exists() &&
        await outFile.length() > 1024) {
      debugPrint('VideoExportUtils: merged MP4 ready (${await outFile.length()} bytes)');
      return outFile;
    }

    final logs = await session.getOutput();
    debugPrint('VideoExportUtils merge failed ($rc): $logs');
    return null;
  }

  /// Mixes [originalAudioVolume] from [videoPath] and [musicVolume] from
  /// [musicUrl] (starting at [musicStartSeconds]) into a single MP4.
  static Future<File?> mixVideoAndMusic({
    required String videoPath,
    required String musicUrl,
    required double originalAudioVolume,
    required double musicVolume,
    double musicStartSeconds = 0.0,
  }) async {
    final localVideo = await _resolveLocalVideo(videoPath);
    if (localVideo == null) return null;

    final musicFile = await ReelBgmPlaybackService.precacheAudioUrl(musicUrl);
    if (musicFile == null || !await musicFile.exists()) return null;

    final tempDir = await getTemporaryDirectory();
    final outFile = File(
      '${tempDir.path}/mixed_export_${DateTime.now().millisecondsSinceEpoch}.mp4',
    );

    final probe = await _probeMedia(localVideo);
    final origVol = originalAudioVolume.clamp(0.0, 1.0).toStringAsFixed(2);
    final clampedMus = musicVolume.clamp(0.0, 1.0);
    final musVol = (clampedMus * clampedMus).toStringAsFixed(3);
    final startSec = musicStartSeconds > 0 ? musicStartSeconds.toStringAsFixed(3) : '0';

    final filterComplex = probe.hasAudio
        ? '[0:a]aformat=sample_rates=44100:channel_layouts=stereo,volume=$origVol[a0];'
          '[1:a]aformat=sample_rates=44100:channel_layouts=stereo,volume=$musVol[a1];'
          '[a0][a1]amix=inputs=2:duration=first:dropout_transition=0[outa]'
        : '[1:a]aformat=sample_rates=44100:channel_layouts=stereo,volume=$musVol[outa]';

    final cmd =
        '-i "$localVideo" '
        '-ss $startSec -stream_loop -1 -i "${musicFile.path}" '
        '-filter_complex "$filterComplex" '
        '-map 0:v:0 -map "[outa]" '
        '-c:v copy -c:a aac -b:a 128k -shortest -movflags +faststart '
        '-y "${outFile.path}"';

    debugPrint('VideoExportUtils: mixing original ($origVol) + music ($musVol)...');
    final session = await FFmpegKit.execute(cmd);
    final rc = await session.getReturnCode();
    if (ReturnCode.isSuccess(rc) &&
        await outFile.exists() &&
        await outFile.length() > 1024) {
      debugPrint('VideoExportUtils: mixed MP4 ready (${await outFile.length()} bytes)');
      return outFile;
    }

    final logs = await session.getOutput();
    debugPrint('VideoExportUtils mix failed ($rc): $logs');
    return null;
  }
}
