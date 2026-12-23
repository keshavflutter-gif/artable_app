import 'package:flutter/foundation.dart';

import 'package:artable_app/core/utils/media_url_utils.dart';

class MusicTrack {
  static bool _looksLikeImage(String value) {
    final lower = value.toLowerCase().split('?').first;
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.bmp') ||
        lower.contains('/thumb') ||
        lower.contains('thumbnail');
  }

  static bool _looksLikeAudio(String value) {
    final lower = value.toLowerCase().split('?').first;
    return lower.endsWith('.mp3') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.aac') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.ogg') ||
        lower.endsWith('.flac') ||
        lower.contains('/music/') ||
        lower.contains('/audio/') ||
        lower.contains('audio') ||
        lower.contains('stream');
  }

  static String _asCandidate(dynamic value) {
    if (value == null) return '';
    if (value is String) {
      final t = value.trim();
      if (t.isEmpty || t.toLowerCase() == 'null') return '';
      return t;
    }
    if (value is Map) {
      return _firstAudioCandidate(
        Map<String, dynamic>.from(value),
        const ['url', 'path', 'src', 'fileUrl', 'file_url', 'location', 'key'],
      );
    }
    return '';
  }

  static String _firstAudioCandidate(
    Map<String, dynamic> json,
    List<String> keys,
  ) {
    String? weak;
    for (final key in keys) {
      final candidate = _asCandidate(json[key]);
      if (candidate.isEmpty) continue;
      if (_looksLikeImage(candidate) && !_looksLikeAudio(candidate)) {
        continue;
      }
      if (_looksLikeAudio(candidate)) return candidate;
      weak ??= candidate;
    }
    return weak ?? '';
  }

  /// Prefer a non-empty audio URL / better metadata when merging list + detail.
  static MusicTrack merge(MusicTrack primary, MusicTrack secondary) {
    final primaryAudio = primary.audioUrl.trim();
    final secondaryAudio = secondary.audioUrl.trim();
    final audio = primaryAudio.isNotEmpty
        ? primaryAudio
        : secondaryAudio.isNotEmpty
            ? secondaryAudio
            : '';
    return primary.copyWith(
      title: primary.title.trim().isNotEmpty && primary.title != 'Untitled'
          ? primary.title
          : secondary.title,
      artist: primary.artist.trim().isNotEmpty &&
              primary.artist != 'Unknown Artist'
          ? primary.artist
          : secondary.artist,
      duration: primary.duration > 0 ? primary.duration : secondary.duration,
      coverUrl: primary.coverUrl.trim().isNotEmpty
          ? primary.coverUrl
          : secondary.coverUrl,
      audioUrl: audio,
      category: primary.category.trim().isNotEmpty
          ? primary.category
          : secondary.category,
      waveform:
          primary.waveform.isNotEmpty ? primary.waveform : secondary.waveform,
      saved: primary.saved || secondary.saved,
    );
  }

  const MusicTrack({
    required this.id,
    required this.title,
    required this.artist,
    this.duration = 0,
    this.coverUrl = '',
    this.audioUrl = '',
    this.category = 'All',
    this.waveform = const [],
    this.saved = false,
  });

  final String id;
  final String title;
  final String artist;
  final double duration;
  final String coverUrl;
  final String audioUrl;
  final String category;
  final List<int> waveform;
  final bool saved;

  MusicTrack copyWith({
    String? id,
    String? title,
    String? artist,
    double? duration,
    String? coverUrl,
    String? audioUrl,
    String? category,
    List<int>? waveform,
    bool? saved,
  }) {
    return MusicTrack(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      duration: duration ?? this.duration,
      coverUrl: coverUrl ?? this.coverUrl,
      audioUrl: audioUrl ?? this.audioUrl,
      category: category ?? this.category,
      waveform: waveform ?? this.waveform,
      saved: saved ?? this.saved,
    );
  }

  String get formattedDuration {
    if (duration <= 0) return '--:--';
    final secs = duration.round();
    final mins = (secs ~/ 60).toString();
    final rem = (secs % 60).toString().padLeft(2, '0');
    return '$mins:$rem';
  }

  factory MusicTrack.fromJson(Map<String, dynamic> raw) {
    // Flatten common admin wrappers: { track: {...} }, { song: {...} }
    var json = Map<String, dynamic>.from(raw);
    for (final key in const ['track', 'song', 'music', 'item', 'data']) {
      final nested = json[key];
      if (nested is Map) {
        json = {...json, ...Map<String, dynamic>.from(nested)};
      }
    }

    final dur = json['duration'] ??
        json['durationSeconds'] ??
        json['duration_seconds'] ??
        json['durationSec'] ??
        json['durationMs'] ??
        json['duration_ms'] ??
        json['length'] ??
        json['audioDuration'];
    double durationVal = 0;
    if (dur is num) {
      durationVal = dur.toDouble();
    } else if (dur is String) {
      if (dur.contains(':')) {
        final parts = dur.split(':');
        if (parts.length == 2) {
          final m = double.tryParse(parts[0]) ?? 0;
          final s = double.tryParse(parts[1]) ?? 0;
          durationVal = (m * 60) + s;
        } else if (parts.length == 3) {
          final h = double.tryParse(parts[0]) ?? 0;
          final m = double.tryParse(parts[1]) ?? 0;
          final s = double.tryParse(parts[2]) ?? 0;
          durationVal = (h * 3600) + (m * 60) + s;
        }
      } else {
        durationVal = double.tryParse(dur) ?? 0;
      }
    }
    // ms → seconds (e.g. 30000), keep short second values as-is
    final usedMsKey = json.containsKey('durationMs') ||
        json.containsKey('duration_ms');
    if (usedMsKey || (durationVal > 1000 && durationVal % 1000 == 0)) {
      durationVal = durationVal / 1000;
    }

    final id = json['id']?.toString() ?? json['_id']?.toString() ?? '';
    final title =
        json['title']?.toString() ?? json['name']?.toString() ?? 'Untitled';

    String artistName = json['artist']?.toString() ??
        json['artistName']?.toString() ??
        json['artist_name']?.toString() ??
        json['singer']?.toString() ??
        '';
    if (artistName.isEmpty &&
        json['artists'] is List &&
        (json['artists'] as List).isNotEmpty) {
      final firstArtist = (json['artists'] as List).first;
      if (firstArtist is List &&
          firstArtist.length > 1 &&
          firstArtist[1] is Map) {
        artistName = (firstArtist[1] as Map)['name']?.toString() ?? '';
      } else if (firstArtist is Map) {
        artistName = firstArtist['name']?.toString() ?? '';
      }
    }
    if (artistName.isEmpty) {
      artistName = 'Unknown Artist';
    }

    String cover = '';
    for (final key in const [
      'coverUrl',
      'cover_url',
      'thumbnailUrl',
      'thumbnail_url',
      'imageUrl',
      'image_url',
      'posterUrl',
      'poster_url',
      'thumbnail',
      'image',
      'cover',
      'artwork',
      'artworkUrl',
    ]) {
      final c = _asCandidate(json[key]);
      if (c.isNotEmpty) {
        cover = c;
        break;
      }
    }
    if (cover.isEmpty && json['thumbnails'] is Map) {
      final thumbs = Map<String, dynamic>.from(json['thumbnails'] as Map);
      cover = _asCandidate(thumbs['md']) != ''
          ? _asCandidate(thumbs['md'])
          : _asCandidate(thumbs['sm']) != ''
              ? _asCandidate(thumbs['sm'])
              : _asCandidate(thumbs['lg']);
    }

    String audio = _firstAudioCandidate(json, const [
      'audioUrl',
      'audio_url',
      'streamUrl',
      'stream_url',
      'fileUrl',
      'file_url',
      'musicUrl',
      'music_url',
      'songUrl',
      'song_url',
      'trackUrl',
      'track_url',
      'downloadUrl',
      'download_url',
      'src',
      'source',
      'path',
      'filePath',
      'file_path',
      'audioPath',
      'audio_path',
      'audioFile',
      'audio_file',
      'musicFile',
      'music_file',
      'audio',
      'mediaUrl',
      'media_url',
      'url',
    ]);
    if (audio.isEmpty && json['files'] is Map) {
      final files = Map<String, dynamic>.from(json['files'] as Map);
      audio = _firstAudioCandidate(files, const [
        'mp3',
        'm4a',
        'aac',
        'wav',
        'ogg',
        'audio',
        'url',
        'path',
        'file',
        'fileUrl',
        'file_url',
      ]);
    }
    if (audio.isEmpty && json['file'] != null) {
      audio = _asCandidate(json['file']);
      if (audio.isNotEmpty &&
          _looksLikeImage(audio) &&
          !_looksLikeAudio(audio)) {
        audio = '';
      }
    }
    if (audio.isEmpty && json['music'] is Map) {
      final m = Map<String, dynamic>.from(json['music'] as Map);
      audio = _firstAudioCandidate(m, const [
        'url',
        'audioUrl',
        'audio_url',
        'fileUrl',
        'file_url',
        'path',
        'src',
      ]);
    }
    if (audio.isEmpty && json['audio'] is Map) {
      final a = Map<String, dynamic>.from(json['audio'] as Map);
      audio = _firstAudioCandidate(a, const [
        'url',
        'path',
        'fileUrl',
        'file_url',
        'src',
      ]);
    }

    final resolvedCover = MediaUrlUtils.resolve(cover);
    final resolvedAudio = MediaUrlUtils.resolve(audio);

    // Never substitute FreeToUse / random fallback audio for API tracks.
    final coverOut = resolvedCover.isNotEmpty
        ? resolvedCover
        : 'https://images.unsplash.com/photo-1511671782779-c97d3d27a1d4?w=300';

    if (kDebugMode && id.isNotEmpty && resolvedAudio.isEmpty) {
      debugPrint(
        'MusicTrack: missing audioUrl for id=$id title=$title keys=${json.keys.toList()}',
      );
    }

    final waveRaw = json['waveform'];
    final waveform = waveRaw is List
        ? waveRaw.map((e) => (e as num).toInt()).toList()
        : <int>[];

    return MusicTrack(
      id: id,
      title: title,
      artist: artistName,
      duration: durationVal,
      coverUrl: coverOut,
      audioUrl: resolvedAudio,
      category: json['category']?.toString() ??
          json['genre']?.toString() ??
          'All',
      waveform: waveform,
      saved: json['saved'] == true ||
          json['isSaved'] == true ||
          json['isFavorite'] == true,
    );
  }
}
