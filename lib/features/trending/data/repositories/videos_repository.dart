import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:artable_app/core/network/api_auth_headers.dart';
import 'package:artable_app/core/network/api_client.dart';
import 'package:artable_app/core/network/api_config.dart';
import 'package:artable_app/core/network/api_session_callbacks_factory.dart';
import 'package:artable_app/core/storage/auth_storage_service.dart';
import 'package:artable_app/features/studio/data/services/video_thumbnail_generator.dart';
import 'package:artable_app/core/utils/validators.dart';
import 'package:artable_app/core/utils/reel_helpers.dart';
import 'package:artable_app/core/widgets/app_image.dart';
import 'package:artable_app/core/utils/media_url_utils.dart';
import 'package:artable_app/core/utils/studio_video_player_utils.dart';
import 'package:artable_app/core/utils/video_cache_manager.dart';
import 'package:artable_app/core/utils/video_speed_utils.dart';
import 'package:artable_app/core/utils/video_trim_utils.dart';
import '../models/trending_videos_response.dart';

class VideosRepository {
  VideosRepository({
    ApiClient? apiClient,
    AuthStorageService? storageService,
    void Function({
      required String sessionToken,
      String? refreshToken,
    })? onTokensRefreshed,
    Future<void> Function()? onSessionRefreshFailed,
  }) : _storageService = storageService ?? AuthStorageService() {
    _apiClient = apiClient ??
        ApiClient(
          sessionCallbacks: createApiSessionCallbacks(
            storage: _storageService,
            onTokensRefreshed: onTokensRefreshed,
            onSessionRefreshFailed: onSessionRefreshFailed,
          ),
        );
  }

  late final ApiClient _apiClient;
  final AuthStorageService _storageService;

  Future<TrendingVideosResponse> getTrendingVideos({
    String? tab,
    String? category,
    String? categoryId,
    int page = 1,
    int limit = 20,
    String? sessionToken,
    String? refreshToken,
  }) async {
    final cleanTab = tab?.trim();

    final queryParams = <String, String>{
      if (cleanTab != null && cleanTab.isNotEmpty) 'tab': cleanTab,
      if (category != null && category.trim().isNotEmpty)
        'category': category.trim(),
      if (categoryId != null && categoryId.trim().isNotEmpty)
        'categoryId': categoryId.trim(),
      'page': page.toString(),
      'limit': limit.toString(),
    };

    final queryString = Uri(queryParameters: queryParams).query;
    final path = queryParams.isNotEmpty
        ? '/app/videos/trending?$queryString'
        : '/app/videos/trending';

    final headers = (sessionToken != null &&
            sessionToken.isNotEmpty &&
            refreshToken != null &&
            refreshToken.isNotEmpty)
        ? ApiAuthHeaders.authenticated(
            sessionToken: sessionToken,
            refreshToken: refreshToken,
          )
        : <String, String>{};

    Map<String, dynamic> data = {};
    Object? primaryError;
    try {
      data = await _apiClient.get(
        path,
        headers: headers.isNotEmpty ? headers : null,
      );
    } catch (e) {
      primaryError = e;
      debugPrint('[VideosRepository] getTrendingVideos API error for $path: $e');
    }

    var res = TrendingVideosResponse.fromJson(data);
    final empty = res.data == null ||
        (res.data!.hero == null && res.data!.gridVideos.isEmpty);

    if (empty) {
      final altQueryParams = <String, String>{
        if (cleanTab != null && cleanTab.isNotEmpty)
          'tab': cleanTab.toLowerCase(),
        if (category != null && category.trim().isNotEmpty)
          'category': category.trim(),
        if (categoryId != null && categoryId.trim().isNotEmpty)
          'categoryId': categoryId.trim(),
        'page': page.toString(),
        'limit': limit.toString(),
      };
      final altQueryString = Uri(queryParameters: altQueryParams).query;
      final altPath = '/app/videos/trending?$altQueryString';
      try {
        final altData = await _apiClient.get(
          altPath,
          headers: headers.isNotEmpty ? headers : null,
        );
        final altRes = TrendingVideosResponse.fromJson(altData);
        if (altRes.data != null &&
            (altRes.data!.hero != null ||
                altRes.data!.gridVideos.isNotEmpty)) {
          return altRes;
        }
      } catch (e) {
        debugPrint(
          '[VideosRepository] getTrendingVideos alt API error for $altPath: $e',
        );
      }
    }

    // Primary request failed and nothing usable — let cubit show Retry.
    // A successful empty payload stays empty (no false error).
    if (primaryError != null && empty) {
      throw primaryError;
    }

    return res;
  }

  Future<TrendingVideoItem?> getVideoById(
    String videoId, {
    String? sessionToken,
    String? refreshToken,
  }) async {
    final cleanId = videoId.trim();
    if (cleanId.isEmpty) return null;

    final headers = (sessionToken != null &&
            sessionToken.isNotEmpty &&
            refreshToken != null &&
            refreshToken.isNotEmpty)
        ? ApiAuthHeaders.authenticated(
            sessionToken: sessionToken,
            refreshToken: refreshToken,
          )
        : <String, String>{};

    try {
      debugPrint('=== VIDEO DETAIL API REQUEST: GET /app/videos/$cleanId ===');
      final res = await _apiClient.get(
        '/app/videos/$cleanId',
        headers: headers.isNotEmpty ? headers : null,
      );
      debugPrint('=== VIDEO DETAIL API RESPONSE (/app/videos/$cleanId): $res ===');
      if (res['success'] == true && res['data'] is Map) {
        return TrendingVideoItem.fromJson(
          Map<String, dynamic>.from(res['data'] as Map),
        );
      }
    } catch (e, st) {
      debugPrint('=== VIDEO DETAIL API ERROR (/app/videos/$cleanId): $e\n$st ===');
    }

    // Do not fall back to the full trending list — that download/parse is
    // expensive and often runs while opening a single video detail.
    return null;
  }

  Future<Map<String, dynamic>> createVideo({
    required String title,
    required String videoPathOrUrl,
    String? manualSelectedThumbnailPath,
    String? description,
    String? categoryId,
    String? hashtags,
    String? challengeId,
    String? sessionToken,
    String? refreshToken,
    double? videoTrimStartSeconds,
    double? videoTrimEndSeconds,
    List<double>? mergedClipTrimStarts,
    List<double>? mergedClipTrimEnds,
    List<String>? mergedClipPaths,
    String? creator,
    String? handle,
    String? username,
    String? avatarUrl,
    String? userId,
    String? musicName,
    String? musicUrl,
    double? musicStartSeconds,
    double? musicCropDuration,
    String? filterId,
    bool? beautyOn,
    double? beautyIntensity,
    String? videoCropAspectRatio,
    String? playbackSpeed,
    bool muteOriginalAudio = false,
    void Function(int sent, int total)? onUploadProgress,
  }) async {
    String _normPath(String p) {
      var c = p.trim();
      if (c.startsWith('file://')) c = c.substring(7);
      return c.replaceAll('\\', '/');
    }

    final isManualValid = manualSelectedThumbnailPath != null &&
        manualSelectedThumbnailPath.trim().isNotEmpty &&
        manualSelectedThumbnailPath.trim() != 'null' &&
        !MediaUrlUtils.isDummyThumbnail(manualSelectedThumbnailPath);

    // Upload thumbnail in parallel with the video (it is tiny).
    final thumbTask = () async {
      String url = '';
      Uint8List? bytes;
      if (!isManualValid) return (url: url, bytes: bytes);
      final path = manualSelectedThumbnailPath!.trim();
      if (path.startsWith('http://') || path.startsWith('https://')) {
        return (url: path, bytes: bytes);
      }
      try {
        final file = File(path);
        if (await file.exists()) {
          bytes = await file.readAsBytes();
        }
        url = await _uploadFile(
          path,
          isVideo: false,
          sessionToken: sessionToken,
          refreshToken: refreshToken,
        );
      } catch (e) {
        debugPrint('Thumbnail upload error fallback to video frame: $e');
      }
      return (url: url, bytes: bytes);
    }();

    // 1. Bake editor trims into local files, then merge → one playable upload.
    String primaryPathOrUrl = videoPathOrUrl;
    List<String>? clipsForUpload = mergedClipPaths;

    Future<String> bakeTrimIfNeeded(String path, int index) async {
      if (path.startsWith('http://') || path.startsWith('https://')) {
        return path;
      }
      final start = (mergedClipTrimStarts != null &&
              index < mergedClipTrimStarts.length)
          ? mergedClipTrimStarts[index]
          : (index == 0 ? (videoTrimStartSeconds ?? 0.0) : 0.0);
      final end = (mergedClipTrimEnds != null &&
              index < mergedClipTrimEnds.length)
          ? mergedClipTrimEnds[index]
          : (index == 0 ? videoTrimEndSeconds : null);
      if (end == null || end <= start + 0.05) return path;
      if (start < 0.05 && end > 36000) return path;
      final trimmed = await VideoTrimUtils.trimFile(
        path,
        startSeconds: start,
        endSeconds: end,
      );
      return trimmed?.path ?? path;
    }

    if (mergedClipPaths != null && mergedClipPaths.isNotEmpty) {
      final baked = <String>[];
      for (var i = 0; i < mergedClipPaths.length; i++) {
        baked.add(await bakeTrimIfNeeded(mergedClipPaths[i], i));
      }
      clipsForUpload = baked;
      if (baked.length > 1) {
        try {
          final mergedFile =
              await StudioVideoPlayerUtils.combineVideoFiles(baked);
          if (mergedFile != null &&
              await mergedFile.exists() &&
              (await mergedFile.length()) > 0) {
            primaryPathOrUrl = mergedFile.path;
            clipsForUpload = null;
            debugPrint(
              'createVideo: merged ${baked.length} trimmed clips → ${mergedFile.path}',
            );
          } else {
            debugPrint(
              'createVideo: merge unavailable; uploading clip playlist fallback',
            );
          }
        } catch (e) {
          debugPrint('createVideo: merge error, clip playlist fallback: $e');
        }
      } else if (baked.length == 1) {
        primaryPathOrUrl = baked.first;
        clipsForUpload = null;
      }
    } else if (!primaryPathOrUrl.startsWith('http://') &&
        !primaryPathOrUrl.startsWith('https://')) {
      primaryPathOrUrl = await bakeTrimIfNeeded(primaryPathOrUrl, 0);
    }

    // 1b. Bake playback speed / mute into the file (duration = source / speed).
    // Crop is already applied in the editor via StudioCubit.applyActualVideoCrop —
    // re-cropping here always re-encodes and was the main cause of 60s+ uploads.
    final speed = VideoSpeedUtils.parseMultiplier(playbackSpeed);
    Future<String> processLocalExport(String path) async {
      final sped = await VideoSpeedUtils.applySpeedToFile(
        path,
        speed,
        muteOriginalAudio: muteOriginalAudio,
      );
      if (sped != null) {
        final playable =
            await StudioVideoPlayerUtils.canPlayVideoFile(sped.path);
        if (playable) {
          debugPrint('createVideo: speed $speed applied $path → ${sped.path}');
          return sped.path;
        }
        debugPrint(
          'createVideo: speed output unplayable, keeping original $path',
        );
        try {
          await sped.delete();
        } catch (_) {}
      }
      if ((speed - 1.0).abs() >= 0.01 || muteOriginalAudio) {
        debugPrint('createVideo: speed/mute skipped/failed for $path ($speed)');
      }
      return path;
    }

    if (!primaryPathOrUrl.startsWith('http://') &&
        !primaryPathOrUrl.startsWith('https://')) {
      primaryPathOrUrl = await processLocalExport(primaryPathOrUrl);
    }
    if (clipsForUpload != null && clipsForUpload.length > 1) {
      final processedClips = <String>[];
      for (final clip in clipsForUpload) {
        final clean = clip.trim();
        if (clean.startsWith('http://') || clean.startsWith('https://')) {
          processedClips.add(clean);
        } else {
          processedClips.add(await processLocalExport(clean));
        }
      }
      clipsForUpload = processedClips;
    }

    // 2. Ensure video URL is ready
    String finalVideoUrl = primaryPathOrUrl;
    final localPrimaryPath =
        (!finalVideoUrl.startsWith('http://') && !finalVideoUrl.startsWith('https://'))
            ? finalVideoUrl
            : null;
    if (localPrimaryPath != null) {
      finalVideoUrl = await _uploadFile(
        localPrimaryPath,
        isVideo: true,
        sessionToken: sessionToken,
        refreshToken: refreshToken,
        onProgress: onUploadProgress,
      );
    }

    // 2b. Extra clips only when merge failed — never persist local paths.
    final List<String> finalMergedClipUrls = [];
    if (clipsForUpload != null && clipsForUpload.length > 1) {
      final mainNorm = _normPath(primaryPathOrUrl);
      final pending = <int, String>{};
      final slots = List<String?>.filled(clipsForUpload.length, null);

      for (int i = 0; i < clipsForUpload.length; i++) {
        var cleanClip = clipsForUpload[i].trim();
        if (cleanClip.startsWith('file://')) cleanClip = cleanClip.replaceFirst('file://', '');
        if (cleanClip.isEmpty) continue;
        if (cleanClip.startsWith('http://') || cleanClip.startsWith('https://')) {
          slots[i] = cleanClip;
        } else if (cleanClip.startsWith('/') && !File(cleanClip).existsSync()) {
          slots[i] = '${ApiConfig.baseUrl}$cleanClip';
        } else if (cleanClip.contains('uploads/') && !File(cleanClip).existsSync()) {
          slots[i] =
              '${ApiConfig.baseUrl}/${cleanClip.replaceFirst(RegExp(r'^/+'), '')}';
        } else if (_normPath(cleanClip) == mainNorm) {
          slots[i] = finalVideoUrl;
        } else {
          pending[i] = cleanClip;
        }
      }

      if (pending.isNotEmpty) {
        final entries = pending.entries.toList();
        final uploaded = await Future.wait(entries.map((e) async {
          try {
            return await _uploadFile(
              e.value,
              isVideo: true,
              sessionToken: sessionToken,
              refreshToken: refreshToken,
            );
          } catch (err) {
            debugPrint('Error uploading clip in createVideo: $err');
            return '';
          }
        }));
        for (int j = 0; j < entries.length; j++) {
          final remote = uploaded[j];
          if (remote.isEmpty) continue;
          slots[entries[j].key] = remote;
          unawaited(VideoCacheManager.associateLocalFile(entries[j].value, remote));
        }
      }

      for (final url in slots) {
        if (url != null && url.isNotEmpty) finalMergedClipUrls.add(url);
      }
      // Playlist only if we still have multiple remote URLs.
      if (finalMergedClipUrls.length <= 1) {
        finalMergedClipUrls.clear();
      }
    }

    // 3. Resolve Thumbnail (already started in parallel with video upload)
    final thumbResult = await thumbTask;
    String finalThumbnailUrl = thumbResult.url;
    Uint8List? localThumbBytes = thumbResult.bytes;

    // If manual thumbnail is missing, dummy, or failed to upload, generate frame directly from video
    if (finalThumbnailUrl.isEmpty) {
      try {
        final generatedFile =
            await VideoThumbnailGenerator.generateThumbnailFromVideo(primaryPathOrUrl);

        if (generatedFile != null && await generatedFile.exists()) {
          localThumbBytes = await generatedFile.readAsBytes();
          finalThumbnailUrl = await _uploadFile(
            generatedFile.path,
            isVideo: false,
            sessionToken: sessionToken,
            refreshToken: refreshToken,
          );
        }
      } catch (e) {
        debugPrint('Generated thumbnail upload error: $e');
      }
    }

    if (localThumbBytes != null && localThumbBytes.isNotEmpty) {
      if (finalThumbnailUrl.isNotEmpty) {
        AppImage.cacheThumbnail(finalThumbnailUrl, localThumbBytes);
      }
      if (finalVideoUrl.isNotEmpty) {
        AppImage.cacheThumbnail(finalVideoUrl, localThumbBytes);
      }
      AppImage.cacheThumbnail(videoPathOrUrl, localThumbBytes);
    }

    // 4. Call Create Video API (POST /app/videos) with ready videoUrl & thumbnailUrl
    final effectiveToken = (sessionToken != null && sessionToken.trim().isNotEmpty)
        ? sessionToken.trim()
        : await _storageService.getSessionToken();
    final effectiveRefresh = (refreshToken != null && refreshToken.trim().isNotEmpty)
        ? refreshToken.trim()
        : await _storageService.getRefreshToken();

    final headers = ApiAuthHeaders.authenticated(
      sessionToken: effectiveToken,
      refreshToken: effectiveRefresh,
    );

    final realCategoryId = Validators.isRealDatabaseId(categoryId) ? categoryId!.trim() : null;
    final realChallengeId = Validators.isRealDatabaseId(challengeId) ? challengeId!.trim() : null;

    final hashtagsList = _parseHashtagsList(hashtags);

    final clipsDescription = ReelHelpers.embedClipsInDescription(
      description,
      finalMergedClipUrls,
    );
    final resolvedMusicName = (musicName != null && musicName.trim().isNotEmpty)
        ? musicName.trim()
        : null;
    final resolvedMusicUrl = (musicUrl != null && musicUrl.trim().isNotEmpty)
        ? musicUrl.trim()
        : null;
    final withMusic = ReelHelpers.embedMusicInDescription(
      clipsDescription,
      resolvedMusicUrl != null
          ? ReelMusicMeta(
              url: resolvedMusicUrl,
              name: resolvedMusicName ?? '',
              startSeconds: musicStartSeconds ?? 0,
              durationSeconds: musicCropDuration ?? 0,
            )
          : null,
    );
    final effectiveDescription = ReelHelpers.embedFilterInDescription(
      withMusic,
      filterId: filterId,
      beautyOn: beautyOn ?? false,
      beautyIntensity: beautyIntensity ?? 0,
    );

    final body = <String, dynamic>{
      'title': title,
      'videoUrl': finalVideoUrl,
      'thumbnailUrl': finalThumbnailUrl,
      if (finalMergedClipUrls.isNotEmpty)
        'mergedClipPaths': finalMergedClipUrls,
      if (effectiveDescription.isNotEmpty)
        'description': effectiveDescription,
      if (resolvedMusicName != null)
        'musicName': resolvedMusicName,
      if (resolvedMusicUrl != null)
        'musicUrl': resolvedMusicUrl,
      if (musicStartSeconds != null)
        'musicStartSeconds': musicStartSeconds,
      if (musicCropDuration != null)
        'musicCropDuration': musicCropDuration,
      if (filterId != null && filterId.trim().isNotEmpty && filterId.trim() != 'natural')
        'filterId': filterId.trim(),
      if (beautyOn == true) 'beautyOn': true,
      if (beautyIntensity != null && beautyIntensity > 0)
        'beautyIntensity': beautyIntensity,
      if (realCategoryId != null)
        'categoryId': realCategoryId,
      if (realChallengeId != null)
        'challengeId': realChallengeId,
      if (hashtagsList.isNotEmpty)
        'hashtags': hashtagsList,
      if (videoTrimStartSeconds != null)
        'videoTrimStartSeconds': videoTrimStartSeconds,
      if (videoTrimEndSeconds != null)
        'videoTrimEndSeconds': videoTrimEndSeconds,
    };

    debugPrint('=== CREATE VIDEO === Create Video videoUrl: $finalVideoUrl');
    debugPrint('=== CREATE VIDEO === Create Video API request payload: $body');

    final response = await _apiClient.post(
      '/app/videos',
      body: body,
      headers: headers.isNotEmpty ? headers : null,
    );

    final isSuccess = response['success'] == true || response['status'] == 200 || response['status'] == 201;
    final createdData = response['data'] is Map ? Map<String, dynamic>.from(response['data'] as Map) : null;
    final createdId = createdData?['id']?.toString() ?? 'N/A';

    final profileDetails = await _storageService.getProfileDetails();
    final storedDisplayName = await _storageService.getUserDisplayName();
    final storedUserId = await _storageService.getUserId();

    final userObj = createdData?['user'] is Map
        ? Map<String, dynamic>.from(createdData!['user'] as Map)
        : null;

    final resolvedUserId = userId?.trim().isNotEmpty == true
        ? userId!.trim()
        : (createdData?['userId']?.toString().trim().isNotEmpty == true
            ? createdData!['userId'].toString().trim()
            : (userObj?['id']?.toString().trim().isNotEmpty == true
                ? userObj!['id'].toString().trim()
                : (storedUserId ?? '')));

    final resolvedUsername = (username?.trim().isNotEmpty == true
            ? username!.trim()
            : null) ??
        (createdData?['username']?.toString().trim().isNotEmpty == true
            ? createdData!['username'].toString().trim()
            : null) ??
        (userObj?['username']?.toString().trim().isNotEmpty == true
            ? userObj!['username'].toString().trim()
            : null) ??
        (profileDetails?.username?.trim().isNotEmpty == true
            ? profileDetails!.username!.trim()
            : null) ??
        '';

    final resolvedCreator = (creator != null && creator.trim().isNotEmpty && creator.trim().toLowerCase() != 'you'
            ? creator.trim()
            : null) ??
        (createdData?['creator']?.toString().trim().isNotEmpty == true &&
                createdData!['creator'].toString().trim().toLowerCase() != 'you'
            ? createdData['creator'].toString().trim()
            : null) ??
        ((userObj?['fullName'] ?? userObj?['name'] ?? userObj?['displayName'])?.toString().trim().isNotEmpty == true
            ? (userObj?['fullName'] ?? userObj?['name'] ?? userObj?['displayName']).toString().trim()
            : null) ??
        (profileDetails != null && profileDetails.fullName.isNotEmpty
            ? profileDetails.fullName
            : (storedDisplayName?.isNotEmpty == true
                ? storedDisplayName
                : (resolvedUsername.isNotEmpty ? resolvedUsername : 'You')));

    final resolvedHandle = (handle != null && handle.trim().isNotEmpty && handle.trim() != '@user'
            ? (handle.startsWith('@') ? handle : '@$handle')
            : null) ??
        (resolvedUsername.isNotEmpty
            ? (resolvedUsername.startsWith('@') ? resolvedUsername : '@$resolvedUsername')
            : (createdData?['handle']?.toString().trim().isNotEmpty == true && createdData!['handle'] != '@user'
                ? createdData['handle'].toString().trim()
                : (resolvedCreator != null && resolvedCreator != 'You'
                    ? '@${resolvedCreator.toLowerCase().replaceAll(' ', '_')}'
                    : '@user')));

    final resolvedAvatar = (avatarUrl != null && avatarUrl.trim().isNotEmpty && !avatarUrl.contains('pravatar.cc')
            ? avatarUrl.trim()
            : null) ??
        ((createdData?['avatarUrl'] ?? createdData?['avatar'] ?? userObj?['avatarUrl'] ?? userObj?['avatar'] ?? userObj?['profilePhotoUrl'])?.toString().trim().isNotEmpty == true
            ? (createdData?['avatarUrl'] ?? createdData?['avatar'] ?? userObj?['avatarUrl'] ?? userObj?['avatar'] ?? userObj?['profilePhotoUrl']).toString().trim()
            : '');

    final newReelItem = <String, dynamic>{
      'id': createdId != 'N/A' && createdId.isNotEmpty
          ? createdId
          : 'r_${DateTime.now().millisecondsSinceEpoch}',
      'title': title,
      'creator': resolvedCreator ?? 'User',
      'handle': resolvedHandle,
      'username': resolvedUsername,
      'userId': resolvedUserId,
      'user_id': resolvedUserId,
      'isMyVideo': true,
      'user': {
        'id': resolvedUserId,
        'username': resolvedUsername,
        'handle': resolvedHandle,
        'name': resolvedCreator,
        'fullName': resolvedCreator,
        'avatar': resolvedAvatar,
        'profilePhotoUrl': resolvedAvatar,
      },
      'category': 'Dance',
      'verified': true,
      'imageUrl': finalThumbnailUrl,
      'thumbnailUrl': finalThumbnailUrl,
      'videoUrl': finalVideoUrl,
      if (finalMergedClipUrls.isNotEmpty)
        'mergedClipPaths': finalMergedClipUrls,
      'avatarUrl': resolvedAvatar,
      'views': '1',
      'challengeId': challengeId ?? 'c1',
      'musicName': resolvedMusicName ?? 'Original Sound',
      if (resolvedMusicUrl != null) 'musicUrl': resolvedMusicUrl,
      if (musicStartSeconds != null) 'musicStartSeconds': musicStartSeconds,
      if (musicCropDuration != null) 'musicCropDuration': musicCropDuration,
      'caption': title,
      'description': effectiveDescription,
      if (filterId != null && filterId.trim().isNotEmpty) 'filterId': filterId.trim(),
      'beautyOn': beautyOn == true,
      'beautyIntensity': beautyIntensity ?? 0,
      'likes': '0',
      'comments': '0',
      'shares': '0',
      'status': 'APPROVED',
      'statusLabel': 'LIVE',
      'isLive': true,
      'is_live': true,
      'canContinueDraft': false,
      'isDraft': false,
      'canView': true,
      'canShare': true,
      if (videoTrimStartSeconds != null)
        'videoTrimStartSeconds': videoTrimStartSeconds,
      if (videoTrimEndSeconds != null)
        'videoTrimEndSeconds': videoTrimEndSeconds,
    };
    if (finalMergedClipUrls.isNotEmpty) {
      if (createdId != 'N/A' && createdId.isNotEmpty) {
        ReelHelpers.cacheMergedClips(createdId, finalMergedClipUrls);
      }
      newReelItem['mergedClipPaths'] = finalMergedClipUrls;
    }
    if (resolvedMusicUrl != null && resolvedMusicUrl.isNotEmpty) {
      final musicMeta = ReelMusicMeta(
        url: resolvedMusicUrl,
        name: resolvedMusicName ?? '',
        startSeconds: musicStartSeconds ?? 0,
        durationSeconds: musicCropDuration ?? 0,
      );
      if (createdId != 'N/A' && createdId.isNotEmpty) {
        ReelHelpers.cacheMusic(createdId, musicMeta);
      }
    }
    final uploadedFilter = ReelHelpers.resolveFilter(
      filterId: filterId,
      beautyOn: beautyOn ?? false,
      beautyIntensity: beautyIntensity ?? 0,
      description: effectiveDescription,
      videoId: createdId != 'N/A' && createdId.isNotEmpty ? createdId : null,
      videoUrl: finalVideoUrl,
    );
    if (uploadedFilter != null) {
      newReelItem['filterId'] = uploadedFilter.filterId;
      newReelItem['beautyOn'] = uploadedFilter.beautyOn;
      newReelItem['beautyIntensity'] = uploadedFilter.beautyIntensity;
    }
    if (localPrimaryPath != null && finalVideoUrl.startsWith('http')) {
      await VideoCacheManager.associateLocalFile(localPrimaryPath, finalVideoUrl);
    }

    debugPrint('=== CREATE VIDEO === Create Video API status: ${response['status'] ?? 200}');
    debugPrint('=== CREATE VIDEO === Create Video success: $isSuccess');
    debugPrint('=== CREATE VIDEO === Created video ID: $createdId');

    final out = Map<String, dynamic>.from(response);
    out['localReel'] = newReelItem;
    return out;
  }

  List<String> _parseHashtagsList(dynamic input) {
    if (input == null) return const [];
    if (input is List) {
      return input
          .map((e) => e.toString().trim().replaceAll(RegExp(r'^#+'), ''))
          .where((e) => e.isNotEmpty)
          .map((e) => '#$e')
          .toList();
    }
    if (input is String) {
      if (input.trim().isEmpty) return const [];
      final items = input
          .split(RegExp(r'[\s,\n]+'))
          .map((e) => e.trim().replaceAll(RegExp(r'^#+'), ''))
          .where((e) => e.isNotEmpty)
          .map((e) => '#$e')
          .toList();
      return items;
    }
    return const [];
  }

  /// POST `/app/videos/:id/like` with `{ "isLiked": true|false }`.
  Future<Map<String, dynamic>> likeVideo({
    required String videoId,
    required bool isLiked,
    String? sessionToken,
    String? refreshToken,
  }) async {
    final cleanId = videoId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'videoId is required'};
    }

    var sToken = sessionToken;
    var rToken = refreshToken;
    if (sToken == null || sToken.isEmpty || sToken == 'design_preview') {
      sToken = await _storageService.getSessionToken();
    }
    if (rToken == null || rToken.isEmpty || rToken == 'design_preview') {
      rToken = await _storageService.getRefreshToken();
    }
    final headers = (sToken != null && sToken.isNotEmpty)
        ? ApiAuthHeaders.authenticated(
            sessionToken: sToken,
            refreshToken: (rToken != null && rToken.isNotEmpty) ? rToken : null,
          )
        : <String, String>{};

    final body = <String, dynamic>{'isLiked': isLiked};
    debugPrint(
      '=== VIDEO LIKE REQUEST === POST /app/videos/$cleanId/like body=$body',
    );
    final res = await _apiClient.post(
      '/app/videos/$cleanId/like',
      body: body,
      headers: headers.isNotEmpty ? headers : null,
    );
    debugPrint('=== VIDEO LIKE RESPONSE === $res');
    return res;
  }

  Future<Map<String, dynamic>> shareVideo({
    required String videoId,
    String? sessionToken,
    String? refreshToken,
  }) async {
    final cleanId = videoId.trim();
    if (cleanId.isEmpty) return {'success': false, 'message': 'Invalid video ID'};

    final effectiveToken = (sessionToken != null && sessionToken.trim().isNotEmpty)
        ? sessionToken.trim()
        : await _storageService.getSessionToken();
    final effectiveRefresh = (refreshToken != null && refreshToken.trim().isNotEmpty)
        ? refreshToken.trim()
        : await _storageService.getRefreshToken();

    final headers = (effectiveToken != null &&
            effectiveToken.isNotEmpty &&
            effectiveRefresh != null &&
            effectiveRefresh.isNotEmpty)
        ? ApiAuthHeaders.authenticated(
            sessionToken: effectiveToken,
            refreshToken: effectiveRefresh,
          )
        : <String, String>{};

    debugPrint('=== VIDEO SHARE API REQUEST: POST /app/videos/$cleanId/share ===');
    final res = await _apiClient.post(
      '/app/videos/$cleanId/share',
      headers: headers.isNotEmpty ? headers : null,
    );
    debugPrint('=== VIDEO SHARE API RESPONSE (/app/videos/$cleanId/share): $res ===');
    return res;
  }

  /// POST `/app/videos/:id/view` — record a watch / impression.
  /// Backend should increment `viewsCount` (once per user/session preferred).
  Future<Map<String, dynamic>> viewVideo({
    required String videoId,
    String? sessionToken,
    String? refreshToken,
  }) async {
    final cleanId = videoId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'Invalid video ID'};
    }

    final effectiveToken = (sessionToken != null && sessionToken.trim().isNotEmpty)
        ? sessionToken.trim()
        : await _storageService.getSessionToken();
    final effectiveRefresh = (refreshToken != null && refreshToken.trim().isNotEmpty)
        ? refreshToken.trim()
        : await _storageService.getRefreshToken();

    final headers = (effectiveToken != null &&
            effectiveToken.isNotEmpty &&
            effectiveToken != 'design_preview')
        ? ApiAuthHeaders.authenticated(
            sessionToken: effectiveToken,
            refreshToken: (effectiveRefresh != null &&
                    effectiveRefresh.isNotEmpty &&
                    effectiveRefresh != 'design_preview')
                ? effectiveRefresh
                : null,
          )
        : <String, String>{};

    debugPrint('=== VIDEO VIEW REQUEST === POST /app/videos/$cleanId/view');
    final res = await _apiClient.post(
      '/app/videos/$cleanId/view',
      headers: headers.isNotEmpty ? headers : null,
    );
    debugPrint('=== VIDEO VIEW RESPONSE === $res');
    return res;
  }

  Future<Map<String, dynamic>> saveVideo({
    required String videoId,
    String? sessionToken,
    String? refreshToken,
  }) async {
    final cleanId = videoId.trim();
    final headers = (sessionToken != null &&
            sessionToken.isNotEmpty &&
            refreshToken != null &&
            refreshToken.isNotEmpty)
        ? ApiAuthHeaders.authenticated(
            sessionToken: sessionToken,
            refreshToken: refreshToken,
          )
        : <String, String>{};

    debugPrint('=== VIDEO SAVE API REQUEST: POST /app/videos/$cleanId/save ===');
    final res = await _apiClient.post(
      '/app/videos/$cleanId/save',
      headers: headers.isNotEmpty ? headers : null,
    );
    debugPrint('=== VIDEO SAVE API RESPONSE (/app/videos/$cleanId/save): $res ===');
    return res;
  }

  Future<Map<String, dynamic>> rateVideo({
    required String videoId,
    required double score,
    String? sessionToken,
    String? refreshToken,
  }) async {
    final cleanId = videoId.trim();
    final headers = (sessionToken != null &&
            sessionToken.isNotEmpty &&
            refreshToken != null &&
            refreshToken.isNotEmpty)
        ? ApiAuthHeaders.authenticated(
            sessionToken: sessionToken,
            refreshToken: refreshToken,
          )
        : <String, String>{};

    final formattedScore = score.toStringAsFixed(1);

    return _apiClient.post(
      '/app/videos/$cleanId/rate',
      body: {
        'score': formattedScore,
      },
      headers: headers.isNotEmpty ? headers : null,
    );
  }

  /// POST `/app/comments`
  /// Body: `{ videoId, text, parentCommentId? }` — reply when [parentCommentId] set.
  Future<Map<String, dynamic>> createComment({
    required String videoId,
    required String text,
    String? parentCommentId,
    String? sessionToken,
    String? refreshToken,
  }) async {
    final cleanVideoId = videoId.trim();
    final cleanText = text.trim();
    if (cleanVideoId.isEmpty) {
      return {'success': false, 'message': 'videoId is required'};
    }
    if (cleanText.isEmpty) {
      return {'success': false, 'message': 'text is required'};
    }

    var sToken = sessionToken;
    var rToken = refreshToken;
    if (sToken == null || sToken.isEmpty || sToken == 'design_preview') {
      sToken = await _storageService.getSessionToken();
    }
    if (rToken == null || rToken.isEmpty || rToken == 'design_preview') {
      rToken = await _storageService.getRefreshToken();
    }
    // Session alone is enough — Refresh-Token is optional.
    final headers = (sToken != null && sToken.isNotEmpty)
        ? ApiAuthHeaders.authenticated(
            sessionToken: sToken,
            refreshToken: (rToken != null && rToken.isNotEmpty) ? rToken : null,
          )
        : <String, String>{};

    final parentId = parentCommentId?.trim() ?? '';
    final body = <String, dynamic>{
      'videoId': cleanVideoId,
      'text': cleanText,
      if (parentId.isNotEmpty) 'parentCommentId': parentId,
    };
    debugPrint('=== CREATE COMMENT REQUEST === POST /app/comments');
    debugPrint('body=$body');
    final res = await _apiClient.post(
      '/app/comments',
      body: body,
      headers: headers.isNotEmpty ? headers : null,
    );
    debugPrint('=== CREATE COMMENT RESPONSE === $res');
    return res;
  }

  /// POST `/app/comments/:id/like` with `{ "isLiked": true|false }`.
  /// Response `data` includes `isLiked` and `likeCount`.
  Future<Map<String, dynamic>> likeComment({
    required String commentId,
    required bool isLiked,
    String? sessionToken,
    String? refreshToken,
  }) async {
    final cleanId = commentId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'commentId is required'};
    }

    var sToken = sessionToken;
    var rToken = refreshToken;
    if (sToken == null || sToken.isEmpty || sToken == 'design_preview') {
      sToken = await _storageService.getSessionToken();
    }
    if (rToken == null || rToken.isEmpty || rToken == 'design_preview') {
      rToken = await _storageService.getRefreshToken();
    }
    final headers = (sToken != null && sToken.isNotEmpty)
        ? ApiAuthHeaders.authenticated(
            sessionToken: sToken,
            refreshToken: (rToken != null && rToken.isNotEmpty) ? rToken : null,
          )
        : <String, String>{};

    final body = <String, dynamic>{'isLiked': isLiked};
    debugPrint(
      '=== COMMENT LIKE REQUEST === POST /app/comments/$cleanId/like body=$body',
    );
    final res = await _apiClient.post(
      '/app/comments/$cleanId/like',
      body: body,
      headers: headers.isNotEmpty ? headers : null,
    );
    debugPrint('=== COMMENT LIKE RESPONSE === $res');
    return res;
  }

  Future<Map<String, dynamic>> reportVideo({
    required String videoId,
    required String reason,
    String? details,
    String? sessionToken,
    String? refreshToken,
  }) async {
    final cleanId = videoId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'videoId is required'};
    }

    var sToken = sessionToken;
    var rToken = refreshToken;
    if (sToken == null || sToken.isEmpty || sToken == 'design_preview') {
      sToken = await _storageService.getSessionToken();
    }
    if (rToken == null || rToken.isEmpty || rToken == 'design_preview') {
      rToken = await _storageService.getRefreshToken();
    }
    final headers = (sToken != null && sToken.isNotEmpty)
        ? ApiAuthHeaders.authenticated(
            sessionToken: sToken,
            refreshToken: (rToken != null && rToken.isNotEmpty) ? rToken : null,
          )
        : <String, String>{};

    final body = <String, dynamic>{
      'reason': reason.trim(),
      if (details != null && details.trim().isNotEmpty)
        'details': details.trim(),
    };

    return _apiClient.post(
      '/app/videos/$cleanId/report',
      body: body,
      headers: headers.isNotEmpty ? headers : null,
    );
  }

  /// GET `/app/comments?videoId=&page=&limit=`
  /// Pass [parentCommentId] to load replies for that comment.
  Future<Map<String, dynamic>> getComments({
    required String videoId,
    String? parentCommentId,
    int page = 1,
    int limit = 20,
    String? sessionToken,
    String? refreshToken,
  }) async {
    final cleanVideoId = videoId.trim();
    if (cleanVideoId.isEmpty) {
      return {'success': false, 'message': 'videoId is required'};
    }

    final queryParams = <String, String>{
      'videoId': cleanVideoId,
      'page': page.toString(),
      'limit': limit.toString(),
    };
    final parentId = parentCommentId?.trim() ?? '';
    if (parentId.isNotEmpty) {
      queryParams['parentCommentId'] = parentId;
    }

    final queryString = Uri(queryParameters: queryParams).query;
    final path = '/app/comments?$queryString';

    var sToken = sessionToken;
    var rToken = refreshToken;
    if (sToken == null || sToken.isEmpty || sToken == 'design_preview') {
      sToken = await _storageService.getSessionToken();
    }
    if (rToken == null || rToken.isEmpty || rToken == 'design_preview') {
      rToken = await _storageService.getRefreshToken();
    }
    final headers = (sToken != null && sToken.isNotEmpty)
        ? ApiAuthHeaders.authenticated(
            sessionToken: sToken,
            refreshToken: (rToken != null && rToken.isNotEmpty) ? rToken : null,
          )
        : <String, String>{};

    debugPrint('=== GET COMMENTS === $path');
    final res = await _apiClient.get(
      path,
      headers: headers.isNotEmpty ? headers : null,
    );
    debugPrint('=== GET COMMENTS RESPONSE === $res');
    return res;
  }

  Future<Map<String, dynamic>> deleteComment({
    required String commentId,
    String? sessionToken,
    String? refreshToken,
  }) async {
    final cleanId = commentId.trim();
    if (cleanId.isEmpty) {
      return {'success': false, 'message': 'commentId is required'};
    }

    var sToken = sessionToken;
    var rToken = refreshToken;
    if (sToken == null || sToken.isEmpty || sToken == 'design_preview') {
      sToken = await _storageService.getSessionToken();
    }
    if (rToken == null || rToken.isEmpty || rToken == 'design_preview') {
      rToken = await _storageService.getRefreshToken();
    }
    final headers = (sToken != null && sToken.isNotEmpty)
        ? ApiAuthHeaders.authenticated(
            sessionToken: sToken,
            refreshToken: (rToken != null && rToken.isNotEmpty) ? rToken : null,
          )
        : <String, String>{};

    return _apiClient.delete(
      '/app/comments/$cleanId',
      headers: headers.isNotEmpty ? headers : null,
    );
  }

  Future<String> _uploadFile(
    String filePath, {
    required bool isVideo,
    String? sessionToken,
    String? refreshToken,
    void Function(int sent, int total)? onProgress,
  }) async {
    var clean = filePath.trim();
    if (clean.startsWith('file://')) {
      clean = clean.replaceFirst('file://', '');
    }

    final file = File(clean);
    if (!await file.exists()) {
      throw Exception('Local file does not exist at $clean');
    }

    final fileSize = await file.length();
    if (fileSize <= 0) {
      throw Exception('Recorded file size is 0 bytes');
    }

    final rawName = file.path.split(Platform.pathSeparator).last;
    final fileName = rawName.isNotEmpty
        ? rawName
        : (isVideo
            ? 'video_${DateTime.now().millisecondsSinceEpoch}.mp4'
            : 'thumb_${DateTime.now().millisecondsSinceEpoch}.jpg');
    final fileType = isVideo ? 'video/mp4' : 'image/jpeg';
    final folder = isVideo ? 'videos' : 'thumbnails';

    final effectiveToken = (sessionToken != null && sessionToken.trim().isNotEmpty)
        ? sessionToken.trim()
        : await _storageService.getSessionToken();
    final effectiveRefresh = (refreshToken != null && refreshToken.trim().isNotEmpty)
        ? refreshToken.trim()
        : await _storageService.getRefreshToken();

    final headers = ApiAuthHeaders.authenticated(
      sessionToken: effectiveToken,
      refreshToken: effectiveRefresh,
    );

    debugPrint('=== PRESIGNED URL === Presigned URL API called');
    debugPrint(
        '=== PRESIGNED URL === fileName: $fileName, fileType: $fileType, folder: $folder');

    final presignedRes = await _apiClient.getPresignedUrl(
      fileName: fileName,
      fileType: fileType,
      folder: folder,
      headers: headers.isNotEmpty ? headers : null,
    );

    if (presignedRes['success'] != true || presignedRes['data'] is! Map) {
      final msg = presignedRes['message']?.toString() ??
          'Failed to get presigned upload URL';
      debugPrint('=== PRESIGNED URL ERROR === $msg');
      throw Exception(msg);
    }

    final data = Map<String, dynamic>.from(presignedRes['data'] as Map);
    final uploadUrl = data['uploadUrl']?.toString();
    final fileUrl = data['fileUrl']?.toString();
    final key = data['key']?.toString();
    final contentType = data['contentType']?.toString() ?? fileType;

    if (uploadUrl == null || uploadUrl.isEmpty) {
      throw Exception('Presigned URL response missing uploadUrl');
    }
    if (fileUrl == null || fileUrl.isEmpty) {
      throw Exception('Presigned URL response missing fileUrl');
    }

    final uploadUri = Uri.tryParse(uploadUrl);
    final sanitizedUploadUrl = uploadUri != null
        ? '${uploadUri.scheme}://${uploadUri.host}${uploadUri.path}'
        : '***uploadUrl***';

    debugPrint(
        '=== PRESIGNED URL === uploadUrl received: $sanitizedUploadUrl');
    debugPrint('=== PRESIGNED URL === fileUrl received: $fileUrl');
    debugPrint('=== PRESIGNED URL === contentType: $contentType');
    debugPrint('=== PRESIGNED URL === key: $key');

    debugPrint(
        '=== STORAGE UPLOAD === Video PUT upload started for $fileSize bytes');

    final uploadSuccess = await _apiClient.uploadStreamToPresignedUrl(
      uploadUrl: uploadUrl,
      byteStream: file.openRead(),
      contentLength: fileSize,
      contentType: contentType,
      onProgress: onProgress,
    );

    if (!uploadSuccess) {
      debugPrint('=== STORAGE UPLOAD === Storage PUT upload failed');
      throw Exception('Storage PUT upload failed for $fileName');
    }

    debugPrint(
        '=== STORAGE UPLOAD === Video PUT upload completed successfully');
    return fileUrl;
  }
}
