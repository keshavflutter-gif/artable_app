import 'package:artable_app/core/utils/media_url_utils.dart';
import 'package:artable_app/core/utils/reel_helpers.dart';
import 'package:artable_app/features/trending/data/models/trending_videos_response.dart';

class MyVideosResponse {
  const MyVideosResponse({
    required this.success,
    this.message,
    required this.data,
    required this.tabs,
    this.activeTab = 'ALL',
    this.emptyState,
    this.pagination,
  });

  final bool success;
  final String? message;
  final List<MyVideoItem> data;
  final List<MyVideoTabItem> tabs;
  final String activeTab;
  final MyVideoEmptyState? emptyState;
  final MyVideoPagination? pagination;

  factory MyVideosResponse.fromJson(Map<String, dynamic> json) {
    final nested = json['data'] is Map
        ? Map<String, dynamic>.from(json['data'] as Map)
        : null;
    final userRaw = json['user'] is Map
        ? Map<String, dynamic>.from(json['user'] as Map)
        : (nested?['user'] is Map
            ? Map<String, dynamic>.from(nested!['user'] as Map)
            : null);

    final dataList = <MyVideoItem>[];
    for (final item in _extractVideoList(json)) {
      if (item is Map<String, dynamic>) {
        dataList.add(MyVideoItem.fromJson(item, fallbackUser: userRaw));
      } else if (item is Map) {
        dataList.add(MyVideoItem.fromJson(Map<String, dynamic>.from(item), fallbackUser: userRaw));
      }
    }

    final tabsRaw = json['tabs'] ?? nested?['tabs'];
    final tabsList = <MyVideoTabItem>[];
    if (tabsRaw is List) {
      for (final item in tabsRaw) {
        if (item is Map<String, dynamic>) {
          tabsList.add(MyVideoTabItem.fromJson(item));
        } else if (item is Map) {
          tabsList.add(MyVideoTabItem.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }

    final emptyRaw = json['emptyState'] ?? nested?['emptyState'];
    final paginationRaw = json['pagination'] ?? nested?['pagination'];

    return MyVideosResponse(
      success: json['success'] == true,
      message: json['message']?.toString(),
      data: dataList,
      tabs: tabsList,
      activeTab: json['activeTab']?.toString() ??
          nested?['activeTab']?.toString() ??
          'ALL',
      emptyState: emptyRaw is Map
          ? MyVideoEmptyState.fromJson(Map<String, dynamic>.from(emptyRaw))
          : null,
      pagination: paginationRaw is Map
          ? MyVideoPagination.fromJson(Map<String, dynamic>.from(paginationRaw))
          : null,
    );
  }

  static List<dynamic> _extractVideoList(Map<String, dynamic> json) {
    dynamic listRaw = json['data'];
    if (listRaw is Map) {
      final nested = Map<String, dynamic>.from(listRaw);
      listRaw = nested['videos'] ??
          nested['items'] ??
          nested['results'] ??
          nested['list'] ??
          nested['data'] ??
          nested['recentVideos'] ??
          nested['approvedVideos'];
    }
    if (listRaw is! List) {
      listRaw = json['videos'] ??
          json['items'] ??
          json['results'] ??
          json['recentVideos'] ??
          json['approvedVideos'];
    }
    return listRaw is List ? listRaw : const [];
  }

  MyVideosResponse copyWith({
    bool? success,
    String? message,
    List<MyVideoItem>? data,
    List<MyVideoTabItem>? tabs,
    String? activeTab,
    MyVideoEmptyState? emptyState,
    MyVideoPagination? pagination,
  }) {
    return MyVideosResponse(
      success: success ?? this.success,
      message: message ?? this.message,
      data: data ?? this.data,
      tabs: tabs ?? this.tabs,
      activeTab: activeTab ?? this.activeTab,
      emptyState: emptyState ?? this.emptyState,
      pagination: pagination ?? this.pagination,
    );
  }
}

class MyVideoItem {
  const MyVideoItem({
    required this.id,
    required this.title,
    this.description,
    required this.thumbnailUrl,
    this.videoUrl,
    required this.status,
    this.statusBadge,
    this.statusLabel,
    this.rejectionReason,
    this.durationSeconds,
    this.viewsLabel = '0',
    this.likesLabel = '0',
    this.commentsLabel = '0',
    this.talentScoreLabel = '0.0',
    this.dateLabel = '',
    this.isLive = false,
    this.canView = true,
    this.canShare = false,
    this.canContinueDraft = false,
    this.actions = const [],
    this.challenge,
    this.category,
    this.mergedClipPaths,
    this.musicUrl,
    this.musicName,
    this.musicStartSeconds,
    this.musicCropDuration,
    this.userId,
    this.username,
    this.handle,
    this.creator,
    this.avatarUrl,
    this.user,
    this.filterId,
    this.beautyOn = false,
    this.beautyIntensity = 0,
  });

  final String id;
  final String title;
  final String? description;
  final String thumbnailUrl;
  final String? videoUrl;
  final String status;
  final MyVideoStatusBadge? statusBadge;
  final String? statusLabel;
  final String? rejectionReason;
  final num? durationSeconds;
  final String viewsLabel;
  final String likesLabel;
  final String commentsLabel;
  final String talentScoreLabel;
  final String dateLabel;
  final bool isLive;
  final bool canView;
  final bool canShare;
  final bool canContinueDraft;
  final List<MyVideoAction> actions;
  final Map<String, dynamic>? challenge;
  final Map<String, dynamic>? category;
  final List<String>? mergedClipPaths;
  final String? musicUrl;
  final String? musicName;
  final double? musicStartSeconds;
  final double? musicCropDuration;
  final String? userId;
  final String? username;
  final String? handle;
  final String? creator;
  final String? avatarUrl;
  final Map<String, dynamic>? user;
  final String? filterId;
  final bool beautyOn;
  final double beautyIntensity;

  /// Prefer a string *Label, otherwise format from count / nested stats fields.
  static String _engagementLabel(
    Map<String, dynamic> json, {
    required List<String> labelKeys,
    required List<String> countKeys,
  }) {
    for (final key in labelKeys) {
      final raw = json[key];
      if (raw is String) {
        final cleaned = TrendingVideoItem.cleanLabel(raw);
        if (cleaned != null) return cleaned;
      }
    }

    int best = 0;
    void consider(dynamic raw) {
      if (raw == null) return;
      if (raw is List) {
        if (raw.length > best) best = raw.length;
        return;
      }
      if (raw is Map) {
        final map = Map<String, dynamic>.from(raw);
        consider(
          map['count'] ??
              map['total'] ??
              map['value'] ??
              map['likes'] ??
              map['comments'] ??
              map['views'],
        );
        return;
      }
      final n = TrendingVideoItem.parseCount(raw);
      if (n > best) best = n;
    }

    for (final key in countKeys) {
      consider(json[key]);
    }
    for (final nestKey in const ['_count', 'count', 'stats', 'engagement', 'metrics']) {
      final nested = json[nestKey];
      if (nested is Map) {
        final map = Map<String, dynamic>.from(nested);
        for (final key in countKeys) {
          consider(map[key]);
        }
      }
    }
    return TrendingVideoItem.formatCount(best);
  }

  factory MyVideoItem.fromJson(Map<String, dynamic> json, {Map<String, dynamic>? fallbackUser}) {
    final actionsRaw = json['actions'];
    final actionsList = <MyVideoAction>[];
    if (actionsRaw is List) {
      for (final item in actionsRaw) {
        if (item is Map<String, dynamic>) {
          actionsList.add(MyVideoAction.fromJson(item));
        } else if (item is Map) {
          actionsList.add(MyVideoAction.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }

    final userRaw = json['user'] ?? json['creator'] ?? fallbackUser;
    final userObj = userRaw is Map ? Map<String, dynamic>.from(userRaw) : null;
    final userIdStr = json['userId']?.toString() ??
        json['user_id']?.toString() ??
        json['creatorId']?.toString() ??
        userObj?['id']?.toString() ??
        userObj?['_id']?.toString();
    final usernameStr = (json['username']?.toString() ??
        json['handle']?.toString() ??
        json['user_name']?.toString() ??
        userObj?['username']?.toString() ??
        userObj?['handle']?.toString() ??
        userObj?['user_name']?.toString() ??
        '').trim();
    final creatorStr = (json['creator'] is String && json['creator'] != 'You' ? json['creator'].toString() : null) ??
        json['fullName']?.toString() ??
        json['name']?.toString() ??
        userObj?['fullName']?.toString() ??
        userObj?['name']?.toString() ??
        usernameStr;
    final avatarStr = (json['avatarUrl']?.toString() ??
        json['profilePhotoUrl']?.toString() ??
        json['profile_photo_url']?.toString() ??
        userObj?['profilePhotoUrl']?.toString() ??
        userObj?['avatarUrl']?.toString() ??
        '').trim();

    Map<String, dynamic>? challengeObj;
    if (json['challenge'] is Map) {
      challengeObj = Map<String, dynamic>.from(json['challenge'] as Map);
    } else {
      final flatId = json['challengeId'] ??
          json['challenge_id'] ??
          (json['challenge'] != null &&
                  json['challenge'].toString().trim().isNotEmpty
              ? json['challenge']
              : null);
      final flatTitle = json['challengeTitle'] ??
          json['challenge_title'] ??
          json['challengeName'] ??
          json['challenge_name'];
      if (flatId != null || flatTitle != null) {
        challengeObj = <String, dynamic>{
          if (flatId != null) 'id': flatId.toString(),
          if (flatTitle != null) 'title': flatTitle.toString(),
        };
      }
    }

    final categoryObj = json['category'] is Map
        ? Map<String, dynamic>.from(json['category'] as Map)
        : null;

    final challengeTitle = (challengeObj?['title']?.toString() ?? '').trim();
    final titleStr = (json['title']?.toString() ?? '').trim().isNotEmpty
        ? json['title'].toString().trim()
        : challengeTitle.isNotEmpty
            ? challengeTitle
            : 'Draft Video';

    final videoUrlStr = MediaUrlUtils.extractVideoUrl(json) ??
        json['videoUrl']?.toString() ??
        json['video_url']?.toString();

    // Determine effective video URL (checking direct fields and clips)
    String? resolvedVideoUrl;
    if (videoUrlStr != null && videoUrlStr.trim().isNotEmpty && videoUrlStr != 'null') {
      resolvedVideoUrl = MediaUrlUtils.resolve(videoUrlStr);
    }

    // 1. Extract genuine video thumbnail
    String thumb = MediaUrlUtils.extractThumbnail(json) ?? '';

    // 2. If no image thumbnail or if thumb is a dummy placeholder, check raw thumbnail fields
    if (thumb.isEmpty || MediaUrlUtils.isDummyThumbnail(thumb)) {
      final rawThumb = json['thumbnailUrl']?.toString() ??
          json['thumbnail_url']?.toString() ??
          json['videoThumbnail']?.toString() ??
          json['thumbnail']?.toString();
      if (rawThumb != null && rawThumb.trim().isNotEmpty && rawThumb != 'null') {
        final resThumb = MediaUrlUtils.resolve(rawThumb);
        if (!MediaUrlUtils.isDummyThumbnail(resThumb)) {
          thumb = resThumb;
        }
      }
    }

    // 3. If thumbnail is missing or a dummy image, take directly from the video
    if ((thumb.isEmpty || MediaUrlUtils.isDummyThumbnail(thumb)) &&
        resolvedVideoUrl != null &&
        resolvedVideoUrl.trim().isNotEmpty) {
      thumb = resolvedVideoUrl;
    }

    // 4. Fallback to genuine challenge banner/image if video thumbnail is unavailable
    if (thumb.isEmpty || MediaUrlUtils.isDummyThumbnail(thumb)) {
      final chBanner = challengeObj?['bannerUrl']?.toString() ??
          challengeObj?['imageUrl']?.toString() ??
          challengeObj?['coverUrl']?.toString();
      if (chBanner != null && chBanner.trim().isNotEmpty && !MediaUrlUtils.isDummyThumbnail(chBanner)) {
        thumb = MediaUrlUtils.resolve(chBanner);
      }
    }

    String dateStr = json['dateLabel']?.toString() ?? json['date']?.toString() ?? '';
    if (dateStr.isEmpty) {
      final rawCreated = json['createdAt']?.toString() ?? json['updatedAt']?.toString() ?? '';
      if (rawCreated.isNotEmpty) {
        final d = DateTime.tryParse(rawCreated);
        if (d != null) {
          const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
          dateStr = '${months[d.month - 1]} ${d.day}, ${d.year}';
        } else {
          dateStr = rawCreated;
        }
      }
    }

    final statusStr = json['status']?.toString() ?? 'APPROVED';
    final isDraftStatus = statusStr.toLowerCase().contains('draft');

    final rawDesc = json['description']?.toString();
    final parsedClipsDesc = ReelHelpers.parseDescriptionClips(rawDesc);
    final effectiveDesc = (rawDesc != null && rawDesc.trim().isNotEmpty)
        ? rawDesc
        : parsedClipsDesc.cleanDescription;

    final idStr = json['id']?.toString() ?? json['_id']?.toString() ?? '';

    List<String>? effectiveMergedClips = json['mergedClipPaths'] is List
        ? List<String>.from((json['mergedClipPaths'] as List).map((e) => e.toString()))
        : (json['merged_clip_paths'] is List
            ? List<String>.from((json['merged_clip_paths'] as List).map((e) => e.toString()))
            : parsedClipsDesc.clips);

    if ((effectiveMergedClips == null || effectiveMergedClips.isEmpty) &&
        idStr.isNotEmpty) {
      effectiveMergedClips = ReelHelpers.getCachedMergedClips(idStr);
    }

    if (effectiveMergedClips != null &&
        effectiveMergedClips.length > 1 &&
        idStr.isNotEmpty) {
      ReelHelpers.cacheMergedClips(idStr, effectiveMergedClips);
    }

    var finalVideoUrl = (resolvedVideoUrl != null && resolvedVideoUrl.isNotEmpty)
        ? resolvedVideoUrl
        : (effectiveMergedClips != null && effectiveMergedClips.isNotEmpty
            ? MediaUrlUtils.resolve(effectiveMergedClips.first)
            : videoUrlStr);

    if ((thumb.isEmpty || MediaUrlUtils.isDummyThumbnail(thumb)) &&
        finalVideoUrl != null &&
        finalVideoUrl.trim().isNotEmpty) {
      thumb = finalVideoUrl;
    }

    final isDraftVal = isDraftStatus ||
        json['canContinueDraft'] == true ||
        json['isDraft'] == true ||
        json['draft'] == true ||
        (json['statusLabel']?.toString().toLowerCase().contains('draft') ?? false);

    final isLiveVal = !isDraftVal && (
        json['isLive'] == true ||
        json['is_live'] == true ||
        statusStr.toUpperCase() == 'APPROVED' ||
        statusStr.toUpperCase() == 'LIVE' ||
        statusStr.toUpperCase() == 'PUBLISHED' ||
        statusStr.toUpperCase() == 'ACTIVE');

    final filterMeta = ReelHelpers.resolveFilter(
      filterId: json['filterId']?.toString() ?? json['filter_id']?.toString(),
      beautyOn: json['beautyOn'] == true || json['beauty_on'] == true,
      beautyIntensity: (json['beautyIntensity'] as num?)?.toDouble() ??
          (json['beauty_intensity'] as num?)?.toDouble(),
      description: rawDesc,
      videoId: idStr,
      videoUrl: finalVideoUrl,
    );

    final musicMeta = ReelHelpers.resolveMusic(
      description: rawDesc,
      musicUrl: json['musicUrl']?.toString() ??
          json['music_url']?.toString() ??
          json['audioUrl']?.toString(),
      musicName: json['musicName']?.toString() ?? json['music']?.toString(),
      startSeconds: (json['musicStartSeconds'] as num?)?.toDouble(),
      durationSeconds: (json['musicCropDuration'] as num?)?.toDouble(),
      videoId: idStr,
      videoUrl: finalVideoUrl,
    );

    return MyVideoItem(
      id: idStr,
      title: titleStr,
      description: effectiveDesc,
      thumbnailUrl: thumb,
      videoUrl: finalVideoUrl,
      status: statusStr,
      statusBadge: json['statusBadge'] is Map
          ? MyVideoStatusBadge.fromJson(Map<String, dynamic>.from(json['statusBadge'] as Map))
          : null,
      statusLabel: json['statusLabel']?.toString(),
      rejectionReason: json['rejectionReason']?.toString(),
      durationSeconds: json['durationSeconds'] as num?,
      viewsLabel: _engagementLabel(
        json,
        labelKeys: const ['viewsLabel'],
        countKeys: const [
          'viewsCount',
          'views_count',
          'viewCount',
          'view_count',
          'totalViews',
          'total_views',
          'views',
        ],
      ),
      likesLabel: _engagementLabel(
        json,
        labelKeys: const ['likesLabel'],
        countKeys: const [
          'likesCount',
          'likes_count',
          'likeCount',
          'like_count',
          'totalLikes',
          'total_likes',
          'likes',
        ],
      ),
      commentsLabel: _engagementLabel(
        json,
        labelKeys: const ['commentsLabel'],
        countKeys: const [
          'commentsCount',
          'comments_count',
          'commentCount',
          'comment_count',
          'totalComments',
          'total_comments',
          'comments',
        ],
      ),
      talentScoreLabel: json['talentScoreLabel']?.toString() ?? json['talentScore']?.toString() ?? '0.0',
      dateLabel: dateStr,
      isLive: isLiveVal,
      canView: json['canView'] != false,
      canShare: json['canShare'] == true,
      canContinueDraft: isDraftVal,
      actions: actionsList,
      challenge: challengeObj,
      category: categoryObj,
      mergedClipPaths: effectiveMergedClips,
      musicUrl: musicMeta?.url,
      musicName: (musicMeta?.name != null && musicMeta!.name.isNotEmpty)
          ? musicMeta.name
          : json['musicName']?.toString(),
      musicStartSeconds: musicMeta?.startSeconds,
      musicCropDuration: musicMeta?.durationSeconds,
      userId: userIdStr,
      username: usernameStr.isNotEmpty ? usernameStr : null,
      handle: usernameStr.isNotEmpty ? (usernameStr.startsWith('@') ? usernameStr : '@$usernameStr') : null,
      creator: creatorStr.isNotEmpty ? creatorStr : null,
      avatarUrl: avatarStr.isNotEmpty ? avatarStr : null,
      user: userObj,
      filterId: filterMeta?.filterId,
      beautyOn: filterMeta?.beautyOn ?? false,
      beautyIntensity: filterMeta?.beautyIntensity ?? 0,
    );
  }

  bool get isUnderReview {
    final s = status.toLowerCase().trim();
    final sl = statusLabel?.toLowerCase().trim() ?? '';
    final sb = statusBadge?.label.toLowerCase().trim() ?? '';
    bool matches(String v) =>
        v == 'under_review' ||
        v == 'pending_review' ||
        v == 'pending' ||
        v.contains('under review') ||
        v.contains('pending review');
    return matches(s) || matches(sl) || matches(sb);
  }

  bool get isDraft {
    if (canContinueDraft) return true;
    final s = status.toLowerCase().trim();
    if (s == 'draft' || s.contains('draft')) return true;
    final sl = statusLabel?.toLowerCase().trim();
    if (sl != null && (sl == 'draft' || sl.contains('draft'))) return true;
    final sb = statusBadge?.label.toLowerCase().trim();
    if (sb != null && (sb == 'draft' || sb.contains('draft'))) return true;
    return false;
  }

  bool get isVideoLive {
    if (isDraft) return false;
    final s = status.toLowerCase().trim();
    if (s == 'rejected' ||
        s == 'deleted' ||
        s == 'inactive' ||
        s == 'under_review' ||
        s == 'pending_review' ||
        s == 'pending' ||
        s == 'draft') {
      return false;
    }
    if (isLive ||
        s == 'live' ||
        s == 'approved' ||
        s == 'published' ||
        s == 'active' ||
        s.isEmpty) {
      return true;
    }
    // Unknown API statuses with a playable URL still count as live for UI lists.
    final url = (videoUrl ?? '').trim();
    return url.isNotEmpty &&
        (url.startsWith('http://') ||
            url.startsWith('https://') ||
            url.startsWith('/') ||
            url.contains('uploads/'));
  }

  /// Profile "Recent Videos" — any non-draft upload (incl. under review).
  bool get isRecentEligible {
    if (isDraft) return false;
    final s = status.toLowerCase().trim();
    if (s == 'rejected' || s == 'deleted' || s == 'inactive') return false;
    return true;
  }

  Map<String, dynamic> toUiMap() {
    final challengeObj = challenge;
    final challengeId = challengeObj?['id']?.toString() ?? '';
    final challengeTitle = challengeObj?['title']?.toString() ?? title;

    final resolvedClips = (mergedClipPaths != null && mergedClipPaths!.isNotEmpty)
        ? mergedClipPaths
        : ReelHelpers.getCachedMergedClips(id);

    final resolvedFilter = ReelHelpers.resolveFilter(
      filterId: filterId,
      beautyOn: beautyOn,
      beautyIntensity: beautyIntensity,
      description: description,
      videoId: id,
      videoUrl: videoUrl,
    );
    final cleanCaption = ReelHelpers.cleanDescription(description);
    return {
      'id': id,
      'title': title,
      'description': description ?? '',
      'caption': cleanCaption.isNotEmpty ? cleanCaption : title,
      'challengeId': challengeId,
      'challengeTitle': challengeTitle,
      'imageUrl': thumbnailUrl,
      'thumbnailUrl': thumbnailUrl,
      'videoUrl': videoUrl ?? '',
      if (resolvedClips != null && resolvedClips.isNotEmpty)
        'mergedClipPaths': resolvedClips,
      if (musicUrl != null && musicUrl!.trim().isNotEmpty) 'musicUrl': musicUrl,
      if (musicName != null && musicName!.trim().isNotEmpty) 'musicName': musicName,
      if (musicStartSeconds != null) 'musicStartSeconds': musicStartSeconds,
      if (musicCropDuration != null) 'musicCropDuration': musicCropDuration,
      'status': status.toLowerCase(),
      'statusLabel': statusLabel ?? statusBadge?.label ?? status,
      'statusTone': statusBadge?.tone ?? 'success',
      'rejectionReason': rejectionReason ?? '',
      'views': viewsLabel,
      'viewsLabel': viewsLabel,
      'viewsCount': TrendingVideoItem.parseCount(viewsLabel),
      'likes': likesLabel,
      'likesLabel': likesLabel,
      'likesCount': TrendingVideoItem.parseCount(likesLabel),
      'comments': commentsLabel,
      'commentsLabel': commentsLabel,
      'commentsCount': TrendingVideoItem.parseCount(commentsLabel),
      'score': talentScoreLabel,
      'talentScoreLabel': talentScoreLabel,
      'date': dateLabel,
      'dateLabel': dateLabel,
      'isLive': isVideoLive,
      'is_live': isVideoLive,
      'canView': canView,
      'canShare': canShare,
      'canContinueDraft': isDraft,
      'isDraft': isDraft,
      'draft': isDraft,
      'actions': actions.map((a) => {'key': a.key, 'label': a.label}).toList(),
      if (userId != null && userId!.isNotEmpty) 'userId': userId,
      if (userId != null && userId!.isNotEmpty) 'user_id': userId,
      if (userId != null && userId!.isNotEmpty) 'creatorId': userId,
      if (username != null && username!.isNotEmpty) 'username': username,
      if (handle != null && handle!.isNotEmpty) 'handle': handle,
      if (creator != null && creator!.isNotEmpty) 'creator': creator,
      if (avatarUrl != null && avatarUrl!.isNotEmpty) 'avatarUrl': avatarUrl,
      if (user != null) 'user': user,
      'filterId': resolvedFilter?.filterId,
      'beautyOn': resolvedFilter?.beautyOn ?? false,
      'beautyIntensity': resolvedFilter?.beautyIntensity ?? 0,
    };
  }
}

class MyVideoStatusBadge {
  const MyVideoStatusBadge({
    required this.label,
    required this.tone,
  });

  final String label;
  final String tone;

  factory MyVideoStatusBadge.fromJson(Map<String, dynamic> json) {
    return MyVideoStatusBadge(
      label: json['label']?.toString() ?? 'Live',
      tone: json['tone']?.toString() ?? 'success',
    );
  }
}

class MyVideoAction {
  const MyVideoAction({
    required this.key,
    required this.label,
  });

  final String key;
  final String label;

  factory MyVideoAction.fromJson(Map<String, dynamic> json) {
    return MyVideoAction(
      key: json['key']?.toString() ?? '',
      label: json['label']?.toString() ?? '',
    );
  }
}

class MyVideoTabItem {
  const MyVideoTabItem({
    required this.key,
    required this.label,
    this.status,
    this.count = 0,
  });

  final String key;
  final String label;
  final String? status;
  final int count;

  factory MyVideoTabItem.fromJson(Map<String, dynamic> json) {
    return MyVideoTabItem(
      key: json['key']?.toString() ?? 'ALL',
      label: json['label']?.toString() ?? 'All',
      status: json['status']?.toString(),
      count: json['count'] is num ? (json['count'] as num).toInt() : 0,
    );
  }
}

class MyVideoEmptyState {
  const MyVideoEmptyState({
    required this.title,
    required this.message,
  });

  final String title;
  final String message;

  factory MyVideoEmptyState.fromJson(Map<String, dynamic> json) {
    return MyVideoEmptyState(
      title: json['title']?.toString() ?? 'No videos found',
      message: json['message']?.toString() ?? 'Upload or save a draft to see videos here.',
    );
  }
}

class MyVideoPagination {
  const MyVideoPagination({
    this.page = 1,
    this.limit = 20,
    this.total = 0,
  });

  final int page;
  final int limit;
  final int total;

  factory MyVideoPagination.fromJson(Map<String, dynamic> json) {
    return MyVideoPagination(
      page: json['page'] is num ? (json['page'] as num).toInt() : 1,
      limit: json['limit'] is num ? (json['limit'] as num).toInt() : 20,
      total: json['total'] is num ? (json['total'] as num).toInt() : 0,
    );
  }
}
