import 'package:artable_app/core/utils/reel_helpers.dart';
import 'package:artable_app/core/utils/media_url_utils.dart';

class TrendingVideosResponse {
  const TrendingVideosResponse({
    required this.success,
    this.message,
    this.data,
    this.pagination,
  });

  final bool success;
  final String? message;
  final TrendingVideosData? data;
  final TrendingPagination? pagination;

  factory TrendingVideosResponse.fromJson(Map<String, dynamic> json) {
    TrendingVideosData? data;
    if (json['data'] is Map) {
      data = TrendingVideosData.fromJson(
          Map<String, dynamic>.from(json['data'] as Map));
    } else if (json['data'] is List) {
      data = TrendingVideosData(
          videos: TrendingVideosData._parseVideoList(json['data']));
    } else {
      data = TrendingVideosData.fromJson(json);
    }

    return TrendingVideosResponse(
      success: json['success'] == true || json['status'] == 200 || (data.hero != null || data.gridVideos.isNotEmpty),
      message: json['message']?.toString(),
      data: data,
      pagination: json['pagination'] is Map<String, dynamic>
          ? TrendingPagination.fromJson(
              json['pagination'] as Map<String, dynamic>)
          : (json['pagination'] is Map
              ? TrendingPagination.fromJson(
                  Map<String, dynamic>.from(json['pagination'] as Map))
              : null),
    );
  }

  Map<String, dynamic> toJson() => {
        'success': success,
        'message': message,
        'data': data?.toJson(),
        'pagination': pagination?.toJson(),
      };
}

class TrendingVideosData {
  const TrendingVideosData({
    this.hero,
    this.videos = const [],
    this.moreTrendingTalent = const [],
    this.tabs = const [],
    this.categories = const [],
    this.filters,
  });

  final TrendingVideoItem? hero;
  final List<TrendingVideoItem> videos;
  final List<TrendingVideoItem> moreTrendingTalent;
  final List<String> tabs;
  final List<TrendingCategoryItem> categories;
  final TrendingFilters? filters;

  List<TrendingVideoItem> get gridVideos {
    final list = <TrendingVideoItem>[];
    if (hero != null && hero!.isVideoLive && !hero!.isDraft) {
      list.add(hero!);
    }
    for (final v in videos) {
      if (v.isVideoLive && !v.isDraft && !list.any((item) => item.id == v.id)) {
        list.add(v);
      }
    }
    for (final v in moreTrendingTalent) {
      if (v.isVideoLive && !v.isDraft && !list.any((item) => item.id == v.id)) {
        list.add(v);
      }
    }
    return list;
  }

  factory TrendingVideosData.fromJson(Map<String, dynamic> json) {
    dynamic rawVideos = json['videos'] ??
        json['trendingVideos'] ??
        json['trending_videos'] ??
        json['trending'] ??
        json['items'] ??
        json['data'] ??
        json['result'] ??
        json['results'] ??
        json['rows'] ??
        json['list'] ??
        json['payload'] ??
        json['records'] ??
        json['content'];

    if (rawVideos == null) {
      for (final entry in json.entries) {
        if (entry.value is List && (entry.value as List).isNotEmpty) {
          final first = (entry.value as List).first;
          if (first is Map &&
              (first.containsKey('id') ||
                  first.containsKey('_id') ||
                  first.containsKey('videoUrl') ||
                  first.containsKey('title'))) {
            rawVideos = entry.value;
            break;
          }
        }
      }
    }

    final parsedVideos = _parseVideoList(rawVideos)
        .where((v) => v.isVideoLive && !v.isDraft)
        .toList();

    final rawMore = json['moreTrendingTalent'] ??
        json['moreVideos'] ??
        json['more'];
    final parsedMore = _parseVideoList(rawMore)
        .where((v) => v.isVideoLive && !v.isDraft)
        .toList();

    TrendingVideoItem? heroItem;
    if (json['hero'] is Map) {
      heroItem = TrendingVideoItem.fromJson(
          Map<String, dynamic>.from(json['hero'] as Map));
    } else if (json['topVideo'] is Map) {
      heroItem = TrendingVideoItem.fromJson(
          Map<String, dynamic>.from(json['topVideo'] as Map));
    } else if (json['top_video'] is Map) {
      heroItem = TrendingVideoItem.fromJson(
          Map<String, dynamic>.from(json['top_video'] as Map));
    }

    if (heroItem != null && (!heroItem.isVideoLive || heroItem.isDraft)) {
      heroItem = parsedVideos.isNotEmpty ? parsedVideos.first : null;
    }

    return TrendingVideosData(
      hero: heroItem,
      videos: parsedVideos,
      moreTrendingTalent: parsedMore,
      tabs: json['tabs'] is List
          ? (json['tabs'] as List)
              .map((e) => e?.toString() ?? '')
              .where((e) => e.isNotEmpty)
              .toList()
          : const [],
      categories: json['categories'] is List
          ? (json['categories'] as List)
              .whereType<Map>()
              .map((c) => TrendingCategoryItem.fromJson(
                  Map<String, dynamic>.from(c)))
              .toList()
          : const [],
      filters: json['filters'] is Map
          ? TrendingFilters.fromJson(
              Map<String, dynamic>.from(json['filters'] as Map))
          : null,
    );
  }

  static List<TrendingVideoItem> _parseVideoList(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((v) =>
            TrendingVideoItem.fromJson(Map<String, dynamic>.from(v)))
        .toList();
  }

  Map<String, dynamic> toJson() => {
        'hero': hero?.toJson(),
        'videos': videos.map((v) => v.toJson()).toList(),
        'moreTrendingTalent':
            moreTrendingTalent.map((v) => v.toJson()).toList(),
        'tabs': tabs,
        'categories': categories.map((c) => c.toJson()).toList(),
        'filters': filters?.toJson(),
      };
}

class TrendingVideoItem {
  const TrendingVideoItem({
    required this.id,
    required this.title,
    this.description,
    this.videoUrl,
    this.thumbnailUrl,
    this.status,
    this.statusMeta,
    this.statusBadge,
    this.durationSeconds,
    this.views = 0,
    this.viewCount = 0,
    this.viewsLabel,
    this.likes = 0,
    this.likeCount = 0,
    this.likesLabel,
    this.comments = 0,
    this.commentCount = 0,
    this.commentsLabel,
    this.shares = 0,
    this.shareCount = 0,
    this.sharesLabel,
    this.saves = 0,
    this.saveCount = 0,
    this.savesLabel,
    this.musicName,
    this.musicUrl,
    this.musicStartSeconds,
    this.musicCropDuration,
    this.averageRating,
    this.talentScore,
    this.talentScoreLabel,
    this.ratingCount = 0,
    this.createdAt,
    this.dateLabel,
    this.statusLabel,
    this.isLive = false,
    this.canView = false,
    this.canShare = false,
    this.canContinueDraft = false,
    this.canViewFeedback = false,
    this.primaryAction,
    this.actions = const [],
    this.challenge,
    this.category,
    this.user,
    this.rank,
    this.trendingScore,
    this.badgeLabel,
    this.categoryBadge,
    this.ratingLabel,
    this.isTrending = false,
    this.isLiked = false,
    this.isSaved = false,
    this.myRating,
    this.isRated = false,
    this.allowRating = true,
    this.allowComments = true,
    this.allowShares = true,
    this.hashtags = const [],
    this.mergedClipPaths,
    this.filterId,
    this.beautyOn = false,
    this.beautyIntensity = 0,
  });

  final String id;
  final String title;
  final String? description;
  final String? videoUrl;
  final String? thumbnailUrl;
  final List<String>? mergedClipPaths;
  final String? status;
  final Map<String, dynamic>? statusMeta;
  final Map<String, dynamic>? statusBadge;
  final int? durationSeconds;
  final int views;
  final int viewCount;
  final String? viewsLabel;
  final int likes;
  final int likeCount;
  final String? likesLabel;
  final int comments;
  final int commentCount;
  final String? commentsLabel;
  final int shares;
  final int shareCount;
  final String? sharesLabel;
  final int saves;
  final int saveCount;
  final String? savesLabel;
  final String? musicName;
  final String? musicUrl;
  final double? musicStartSeconds;
  final double? musicCropDuration;
  final String? averageRating;
  final double? talentScore;
  final String? talentScoreLabel;
  final int ratingCount;
  final String? createdAt;
  final String? dateLabel;
  final String? statusLabel;
  final bool isLive;
  final bool canView;
  final bool canShare;
  final bool canContinueDraft;
  final bool canViewFeedback;
  final String? primaryAction;
  final List<Map<String, dynamic>> actions;
  final TrendingVideoChallenge? challenge;
  final TrendingVideoCategory? category;
  final TrendingVideoUser? user;
  final int? rank;
  final double? trendingScore;
  final String? badgeLabel;
  final String? categoryBadge;
  final String? ratingLabel;
  final bool isTrending;
  final bool isLiked;
  final bool isSaved;
  final double? myRating;
  final bool isRated;
  final bool allowRating;
  final bool allowComments;
  final bool allowShares;
  final List<String> hashtags;
  final String? filterId;
  final bool beautyOn;
  final double beautyIntensity;

  static String formatCount(int count) {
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

  bool get isDraft {
    if (canContinueDraft) return true;
    final s = status?.trim().toLowerCase();
    if (s != null && (s == 'draft' || s.contains('draft'))) return true;
    final sl = statusLabel?.trim().toLowerCase();
    if (sl != null && (sl == 'draft' || sl.contains('draft'))) return true;
    final sb = statusBadge?['label']?.toString().trim().toLowerCase();
    if (sb != null && (sb == 'draft' || sb.contains('draft'))) return true;
    return false;
  }

  bool get isVideoLive {
    if (isDraft) return false;
    final s = status?.trim().toLowerCase();
    if (s == 'rejected' ||
        s == 'deleted' ||
        s == 'inactive' ||
        s == 'under_review' ||
        s == 'pending_review' ||
        s == 'archived') {
      return false;
    }
    if (isLive) return true;
    if (s == 'live' || s == 'approved' || s == 'published' || s == 'active') {
      return true;
    }
    final hasMedia = playableVideoUrl.isNotEmpty ||
        (mergedClipPaths != null && mergedClipPaths!.isNotEmpty);
    return hasMedia && !isDraft;
  }

  String get playableVideoUrl {
    if (videoUrl != null && videoUrl!.trim().isNotEmpty && videoUrl!.trim() != 'null') {
      final direct = videoUrl!.trim();
      if (!MediaUrlUtils.looksLikeImageUrl(direct)) return direct;
    }
    // Multi-clip uploads often only persist clip paths — use the first clip.
    if (mergedClipPaths != null && mergedClipPaths!.isNotEmpty) {
      for (final raw in mergedClipPaths!) {
        final first = raw.trim();
        if (first.isEmpty || first == 'null') continue;
        if (MediaUrlUtils.looksLikeImageUrl(first)) continue;
        return first;
      }
    }
    return '';
  }

  String get displayThumbnail {
    if (thumbnailUrl != null &&
        thumbnailUrl!.trim().isNotEmpty &&
        thumbnailUrl!.trim() != 'null' &&
        !thumbnailUrl!.contains('storage.example') &&
        !MediaUrlUtils.isDummyThumbnail(thumbnailUrl)) {
      return thumbnailUrl!.trim();
    }
    if (videoUrl != null &&
        videoUrl!.trim().isNotEmpty &&
        videoUrl!.trim() != 'null' &&
        !videoUrl!.contains('storage.example')) {
      return videoUrl!.trim();
    }
    return '';
  }

  String get displayCategoryName {
    if (categoryBadge != null && categoryBadge!.trim().isNotEmpty) {
      return categoryBadge!.trim();
    }
    if (badgeLabel != null && badgeLabel!.trim().isNotEmpty) {
      return badgeLabel!.trim();
    }
    if (category?.name != null && category!.name.trim().isNotEmpty) {
      return category!.name.trim();
    }
    if (statusBadge != null &&
        statusBadge!['label'] != null &&
        statusBadge!['label'].toString().trim().isNotEmpty) {
      return statusBadge!['label'].toString().trim();
    }
    if (statusLabel != null && statusLabel!.trim().isNotEmpty) {
      return statusLabel!.trim();
    }
    return 'TALENT';
  }

  String get displayRating {
    if (ratingLabel != null &&
        ratingLabel!.trim().isNotEmpty &&
        ratingLabel!.trim() != '0.0' &&
        ratingLabel!.trim() != '0') {
      final p = double.tryParse(ratingLabel!.trim());
      if (p != null && p > 0) return p.toStringAsFixed(1);
      return ratingLabel!.trim();
    }
    if (talentScoreLabel != null &&
        talentScoreLabel!.trim().isNotEmpty &&
        talentScoreLabel!.trim() != '0.0' &&
        talentScoreLabel!.trim() != '0') {
      final p = double.tryParse(talentScoreLabel!.trim());
      if (p != null && p > 0) return p.toStringAsFixed(1);
      return talentScoreLabel!.trim();
    }
    if (talentScore != null && talentScore! > 0) {
      return talentScore!.toStringAsFixed(1);
    }
    if (averageRating != null && averageRating!.trim().isNotEmpty) {
      final p = double.tryParse(averageRating!.trim());
      if (p != null && p > 0) return p.toStringAsFixed(1);
      if (averageRating!.trim() != '0.0' && averageRating!.trim() != '0') {
        return averageRating!.trim();
      }
    }
    // Empty → UI hides the star pill (was showing misleading "0.0").
    return '';
  }

  String get displayViews {
    final label = cleanLabel(viewsLabel);
    if (label != null && parseCount(label) > 0) {
      return label;
    }
    final count = views > 0
        ? views
        : (viewCount > 0 ? viewCount : parseCount(viewsLabel));
    return formatCount(count);
  }

  /// Best numeric engagement value from a raw API / UI map.
  static int extractCountFromMap(
    Map<String, dynamic> json, {
    required List<String> countKeys,
    List<String> labelKeys = const [],
  }) {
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
              map['views'] ??
              map['shares'] ??
              map['saves'],
        );
        return;
      }
      final n = parseCount(raw);
      if (n > best) best = n;
    }

    for (final key in countKeys) {
      consider(json[key]);
    }
    for (final key in labelKeys) {
      consider(json[key]);
    }
    for (final nestKey in const [
      '_count',
      'count',
      'stats',
      'engagement',
      'metrics',
      'analytics',
    ]) {
      final nested = json[nestKey];
      if (nested is Map) {
        final map = Map<String, dynamic>.from(nested);
        for (final key in countKeys) {
          consider(map[key]);
        }
      }
    }
    return best;
  }

  String get displayHandle {
    final uname = user?.username?.trim();
    if (uname != null && uname.isNotEmpty) {
      return uname.startsWith('@') ? uname : '@$uname';
    }
    return '';
  }

  String get displayCreatorName {
    if (user?.fullName != null && user!.fullName!.trim().isNotEmpty) {
      return user!.fullName!.trim();
    }
    if (user?.username != null && user!.username!.trim().isNotEmpty) {
      return user!.username!.trim();
    }
    return '';
  }

  String get displayAvatar {
    if (user?.profilePhotoUrl != null && user!.profilePhotoUrl!.trim().isNotEmpty) {
      return user!.profilePhotoUrl!.trim();
    }
    return '';
  }

  bool get isVerifiedUser =>
      user?.isBlueTick == true || user?.isVerified == true;

  static bool isUsableLabel(String? value) {
    if (value == null) return false;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    return lower != 'null' && lower != 'undefined' && lower != 'nan';
  }

  static String? cleanLabel(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString().trim();
    return isUsableLabel(str) ? str : null;
  }

  /// Keep compact labels like "1.2K"; drop "0" / "0.0" and normalize plain numbers.
  static String? normalizedCountLabel(dynamic raw, {int fallbackCount = 0}) {
    final cleaned = cleanLabel(raw);
    if (cleaned != null) {
      final parsed = parseCount(cleaned);
      final hasSuffix = RegExp(r'[A-Za-z]').hasMatch(cleaned);
      if (parsed > 0) {
        // "12.0" → "12"; keep "1.2K" as-is.
        if (!hasSuffix && RegExp(r'^\d+(\.\d+)?$').hasMatch(cleaned)) {
          return formatCount(parsed);
        }
        return cleaned;
      }
      if (hasSuffix) return cleaned;
    }
    if (fallbackCount > 0) return formatCount(fallbackCount);
    return null;
  }

  static int parseCount(dynamic raw) {
    if (raw == null) return 0;
    if (raw is num) return raw.toInt();
    final str = raw.toString().trim().toUpperCase();
    if (str.isEmpty || str == 'NULL' || str == 'UNDEFINED' || str == 'NAN') {
      return 0;
    }

    final parsed = int.tryParse(str);
    if (parsed != null) return parsed;

    final doubleParsed = double.tryParse(str);
    if (doubleParsed != null) return doubleParsed.toInt();

    if (str.endsWith('K')) {
      final numPart = double.tryParse(str.replaceAll('K', '').trim());
      if (numPart != null) return (numPart * 1000).round();
    }
    if (str.endsWith('M')) {
      final numPart = double.tryParse(str.replaceAll('M', '').trim());
      if (numPart != null) return (numPart * 1000000).round();
    }
    if (str.endsWith('B')) {
      final numPart = double.tryParse(str.replaceAll('B', '').trim());
      if (numPart != null) return (numPart * 1000000000).round();
    }
    return 0;
  }

  String get displayLikes {
    final label = cleanLabel(likesLabel);
    if (label != null && parseCount(label) > 0) return label;
    final count =
        likes > 0 ? likes : (likeCount > 0 ? likeCount : parseCount(likesLabel));
    return formatCount(count);
  }

  String get displayComments {
    final label = cleanLabel(commentsLabel);
    if (label != null && parseCount(label) > 0) return label;
    final count = comments > 0
        ? comments
        : (commentCount > 0 ? commentCount : parseCount(commentsLabel));
    return formatCount(count);
  }

  String get displayShares {
    final label = cleanLabel(sharesLabel);
    if (label != null && parseCount(label) > 0) return label;
    final count =
        shares > 0 ? shares : (shareCount > 0 ? shareCount : parseCount(sharesLabel));
    return formatCount(count);
  }

  String get displaySaves {
    final label = cleanLabel(savesLabel);
    if (label != null && parseCount(label) > 0) return label;
    final count =
        saves > 0 ? saves : (saveCount > 0 ? saveCount : parseCount(savesLabel));
    return formatCount(count);
  }

  String get displayMusicName {
    if (musicName != null && musicName!.trim().isNotEmpty) {
      return musicName!.trim();
    }
    final creatorName = displayCreatorName;
    if (creatorName.isNotEmpty) {
      return 'Original Sound — $creatorName';
    }
    final handle = displayHandle;
    if (handle.isNotEmpty) {
      return 'Original Sound — $handle';
    }
    return 'Original Sound';
  }

  String get displayCaption {
    final rawDesc = (description != null && description!.trim().isNotEmpty)
        ? description!.trim()
        : title.trim();
    final desc = ReelHelpers.cleanDescription(rawDesc).isNotEmpty
        ? ReelHelpers.cleanDescription(rawDesc)
        : title.trim();

    final cleanDesc = desc.replaceAll(RegExp(r'#+'), '#');

    final cleanTags = hashtags
        .map((e) => e.trim().replaceAll(RegExp(r'^#+'), ''))
        .where((e) => e.isNotEmpty)
        .map((e) => '#$e')
        .toList();

    final tagsStr = cleanTags.isNotEmpty ? cleanTags.join(' ') : '';

    if (cleanDesc.isNotEmpty && tagsStr.isNotEmpty) {
      if (cleanDesc.contains('#')) return cleanDesc;
      return '$cleanDesc $tagsStr';
    }
    if (cleanDesc.isNotEmpty) return cleanDesc;
    if (tagsStr.isNotEmpty) return tagsStr;
    return '';
  }

  Map<String, dynamic> toUiMap() {
    final resolvedHandle = displayHandle;
    final resolvedCreator = displayCreatorName.isNotEmpty
        ? displayCreatorName
        : (resolvedHandle.isNotEmpty ? resolvedHandle : '');

    final resolvedViewsCount = views > 0
        ? views
        : (viewCount > 0 ? viewCount : parseCount(viewsLabel));
    final resolvedLikesCount = likes > 0
        ? likes
        : (likeCount > 0 ? likeCount : parseCount(likesLabel));
    final resolvedCommentsCount = comments > 0
        ? comments
        : (commentCount > 0 ? commentCount : parseCount(commentsLabel));
    final resolvedSharesCount = shares > 0
        ? shares
        : (shareCount > 0 ? shareCount : parseCount(sharesLabel));
    final resolvedSavesCount = saves > 0
        ? saves
        : (saveCount > 0 ? saveCount : parseCount(savesLabel));
    final resolvedFilter = ReelHelpers.resolveFilter(
      filterId: filterId,
      beautyOn: beautyOn,
      beautyIntensity: beautyIntensity,
      description: description,
      videoId: id,
      videoUrl: playableVideoUrl,
    );

    return {
      'id': id,
      'userId': user?.id ?? '',
      'user_id': user?.id ?? '',
      'creatorId': user?.id ?? '',
      'user': user != null
          ? {
              'id': user!.id,
              'fullName': user!.fullName,
              'username': user!.username,
              'profilePhotoUrl': user!.profilePhotoUrl,
            }
          : null,
      'title': title,
      'description': description ?? '',
      'caption': displayCaption,
      'hashtags': hashtags,
      'category': displayCategoryName,
      'imageUrl': displayThumbnail,
      'thumbnailUrl': displayThumbnail,
      'videoUrl': playableVideoUrl,
      if (mergedClipPaths != null && mergedClipPaths!.isNotEmpty)
        'mergedClipPaths': mergedClipPaths
      else if (ReelHelpers.getCachedMergedClips(id) != null)
        'mergedClipPaths': ReelHelpers.getCachedMergedClips(id)
      else if (ReelHelpers.getCachedMergedClips(playableVideoUrl) != null)
        'mergedClipPaths': ReelHelpers.getCachedMergedClips(playableVideoUrl),
      'views': displayViews,
      'viewsCount': resolvedViewsCount,
      'likes': displayLikes,
      'likesCount': resolvedLikesCount,
      'isLiked': isLiked,
      'liked': isLiked,
      'comments': displayComments,
      'commentsCount': resolvedCommentsCount,
      'shares': displayShares,
      'sharesCount': resolvedSharesCount,
      'saves': displaySaves,
      'savesCount': resolvedSavesCount,
      'saveCount': resolvedSavesCount,
      'isSaved': isSaved,
      'saved': isSaved,
      'isBookmarked': isSaved,
      'musicName': displayMusicName,
      'musicUrl': musicUrl,
      'musicStartSeconds': musicStartSeconds,
      'musicCropDuration': musicCropDuration,
      'filterId': resolvedFilter?.filterId,
      'beautyOn': resolvedFilter?.beautyOn ?? false,
      'beautyIntensity': resolvedFilter?.beautyIntensity ?? 0,
      'avatarUrl': displayAvatar,
      'handle': resolvedHandle,
      'username': user?.username ?? resolvedHandle.replaceAll('@', ''),
      'creator': resolvedCreator,
      'talentScore': talentScore ?? 0.0,
      'userRating': myRating ?? 0.0,
      'isRated': isRated,
      'score': talentScore != null ? talentScore!.toStringAsFixed(1) : displayRating,
      'rating': displayRating,
      'isBlueTick': isVerifiedUser,
      'verified': isVerifiedUser,
      'isTrending': isTrending,
      'challengeId': challenge?.id ?? '',
      'challengeTitle': challenge?.title ?? '',
      'status': status ?? (isVideoLive ? 'approved' : 'draft'),
      'statusLabel': statusLabel ?? (isVideoLive ? 'LIVE' : 'DRAFT'),
      'isLive': isVideoLive,
      'is_live': isVideoLive,
      'canContinueDraft': isDraft,
      'isDraft': isDraft,
      'draft': isDraft,
      'canView': canView || isVideoLive,
      'canShare': canShare,
      'allowRating': allowRating,
      'allowComments': allowComments,
      'allowShares': allowShares,
    };
  }

  /// Parses privacy allow flags (`allowRating`, `allowComments`, `allowShares`).
  /// Defaults to `true` when omitted or null.
  static bool parseAllowFlag(dynamic raw) {
    if (raw == null) return true;
    if (raw is bool) return raw;
    if (raw is num) return raw != 0;
    final str = raw.toString().trim().toLowerCase();
    if (str == 'false' || str == '0' || str == 'no') return false;
    return true;
  }

  static bool _extractIsLiked(Map<String, dynamic> json) {
    final keys = [
      'isLiked',
      'is_liked',
      'liked',
      'hasLiked',
      'has_liked',
      'userLiked',
      'user_liked',
      'isUserLiked',
      'is_user_liked',
    ];
    for (final k in keys) {
      final val = json[k];
      if (val == true || val == 1 || val?.toString().toLowerCase() == 'true' || val?.toString() == '1') {
        return true;
      }
    }
    if (json['hero'] is Map) {
      final hero = Map<String, dynamic>.from(json['hero'] as Map);
      if (_extractIsLiked(hero)) return true;
    }
    if (json['userReaction']?.toString().toLowerCase() == 'like' ||
        json['user_reaction']?.toString().toLowerCase() == 'like') {
      return true;
    }
    return false;
  }

  static bool _extractIsSaved(Map<String, dynamic> json) {
    final keys = [
      'isSave',
      'is_save',
      'isSaved',
      'is_saved',
      'saved',
      'hasSaved',
      'has_saved',
      'userSaved',
      'user_saved',
      'isUserSaved',
      'is_user_saved',
      'isBookmarked',
      'is_bookmarked',
      'bookmarked',
    ];
    for (final k in keys) {
      final val = json[k];
      if (val == true || val == 1 || val?.toString().toLowerCase() == 'true' || val?.toString() == '1') {
        return true;
      }
    }
    if (json['hero'] is Map) {
      final hero = Map<String, dynamic>.from(json['hero'] as Map);
      if (_extractIsSaved(hero)) return true;
    }
    return false;
  }

  static String? _extractVideoUrl(Map<String, dynamic> json) {
    final keys = [
      'videoUrl',
      'video_url',
      'mediaUrl',
      'media_url',
      'videoPath',
      'video_path',
      'fileUrl',
      'file_url',
      'url',
      'video',
      'streamUrl',
      'stream_url',
    ];
    for (final k in keys) {
      final v = json[k];
      if (v != null && v is String) {
        final s = v.trim();
        if (s.isNotEmpty && s != 'null') return s;
      }
    }
    if (json['video'] is Map) {
      final vMap = Map<String, dynamic>.from(json['video'] as Map);
      return _extractVideoUrl(vMap);
    }
    if (json['media'] is Map) {
      final mMap = Map<String, dynamic>.from(json['media'] as Map);
      return _extractVideoUrl(mMap);
    }
    return null;
  }

  static String? _extractThumbnailUrl(Map<String, dynamic> json) {
    final keys = [
      'thumbnailUrl',
      'thumbnail_url',
      'thumbnail',
      'videoThumbnail',
      'video_thumbnail',
      'imageUrl',
      'image_url',
      'coverUrl',
      'cover_url',
      'posterUrl',
      'poster_url',
    ];
    for (final k in keys) {
      final v = json[k];
      if (v != null && v is String) {
        final s = v.trim();
        if (s.isNotEmpty && s != 'null') return s;
      }
    }
    if (json['thumbnail'] is Map) {
      final tMap = Map<String, dynamic>.from(json['thumbnail'] as Map);
      return _extractThumbnailUrl(tMap);
    }
    return null;
  }

  static List<String> _extractHashtags(Map<String, dynamic> json) {
    final raw = json['hashtags'] ?? json['tags'] ?? json['hashTags'];
    if (raw == null) return const [];
    if (raw is List) {
      return raw
          .map((e) => e.toString().trim().replaceAll(RegExp(r'^#+'), ''))
          .where((e) => e.isNotEmpty)
          .map((e) => '#$e')
          .toList();
    }
    if (raw is String && raw.trim().isNotEmpty) {
      return raw
          .split(RegExp(r'[\s,\n]+'))
          .map((e) => e.trim().replaceAll(RegExp(r'^#+'), ''))
          .where((e) => e.isNotEmpty)
          .map((e) => '#$e')
          .toList();
    }
    return const [];
  }

  static double? _extractTalentScore(Map<String, dynamic> json) {
    final keys = [
      'talentScore',
      'talent_score',
      'userRating',
      'user_rating',
      'averageRating',
      'average_rating',
      'avgRating',
      'avg_rating',
      'talentRating',
      'talent_rating',
      'rating',
      'score',
    ];
    for (final k in keys) {
      final v = json[k];
      if (v != null) {
        final parsed = _parseDouble(v);
        if (parsed != null && parsed > 0) return parsed;
      }
    }

    if (json['ratings'] is List && (json['ratings'] as List).isNotEmpty) {
      final list = json['ratings'] as List;
      for (final item in list) {
        if (item is Map) {
          final score = item['score'] ?? item['rating'] ?? item['userRating'] ?? item['averageRating'];
          if (score != null) {
            final parsed = _parseDouble(score);
            if (parsed != null && parsed > 0) return parsed;
          }
        }
      }
    }
    return null;
  }

  static TrendingVideoUser? _parseUser(Map<String, dynamic> json) {
    Map<String, dynamic>? userMap;
    if (json['user'] is Map) {
      userMap = Map<String, dynamic>.from(json['user'] as Map);
    }

    final id = userMap?['id']?.toString() ??
        json['userId']?.toString() ??
        json['user_id']?.toString() ??
        '';

    final fullName = _firstNonEmptyStr([
      userMap?['fullName'],
      userMap?['name'],
      userMap?['creator'],
      json['fullName'],
      json['creator'],
      json['authorName'],
      json['name'],
    ]);

    final username = _firstNonEmptyStr([
      userMap?['username'],
      userMap?['handle'],
      userMap?['name'],
      json['username'],
      json['handle'],
      json['creator'],
      json['authorName'],
      json['name'],
      json['user_name'],
      json['userHandle'],
    ]);

    final avatar = _firstNonEmptyStr([
      userMap?['profilePhotoUrl'],
      userMap?['avatarUrl'],
      userMap?['avatar'],
      userMap?['imageUrl'],
      json['profilePhotoUrl'],
      json['avatarUrl'],
      json['avatar'],
      json['userAvatar'],
      json['imageUrl'],
    ]);

    final isBlueTick = userMap?['isBlueTick'] == true ||
        userMap?['isVerified'] == true ||
        json['isBlueTick'] == true ||
        json['isVerified'] == true ||
        json['verified'] == true;

    if (id.isNotEmpty || (username != null && username.isNotEmpty) || (fullName != null && fullName.isNotEmpty)) {
      return TrendingVideoUser(
        id: id,
        username: username ?? fullName ?? '',
        fullName: fullName ?? username ?? '',
        profilePhotoUrl: avatar,
        isBlueTick: isBlueTick,
        isVerified: isBlueTick,
      );
    }
    return null;
  }

  static String? _firstNonEmptyStr(List<dynamic> candidates) {
    for (final c in candidates) {
      if (c != null) {
        final str = c.toString().trim();
        final lower = str.toLowerCase();
        if (str.isNotEmpty && str != 'null' && lower != 'you' && lower != '@user' && lower != 'user') {
          return str;
        }
      }
    }
    return null;
  }

  factory TrendingVideoItem.fromJson(Map<String, dynamic> json) {
    final parsedLikes = _extractLikes(json);
    final parsedComments = _extractComments(json);
    final parsedShares = _extractShares(json);
    final parsedViews = _extractViews(json);
    final parsedSaves = _extractSaves(json);
    final parsedIsSaved = _extractIsSaved(json);

    final rawDesc = json['description']?.toString();
    final parsedClipsDesc = ReelHelpers.parseDescriptionClips(rawDesc);
    final effectiveDesc = (rawDesc != null && rawDesc.trim().isNotEmpty) ? rawDesc : parsedClipsDesc.cleanDescription;

    final idStr = json['id']?.toString() ?? json['_id']?.toString() ?? '';
    final videoUrlStr = _extractVideoUrl(json);
    final extractedMusic = ReelHelpers.parseDescriptionMusic(rawDesc) ?? _extractMusicMetaFromJson(json);
    final musicMeta = extractedMusic ??
        ReelHelpers.getCachedMusic(idStr) ??
        ReelHelpers.getCachedMusic(videoUrlStr);
    if (musicMeta != null && musicMeta.url.isNotEmpty && idStr.isNotEmpty) {
      ReelHelpers.cacheMusic(idStr, musicMeta);
    }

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

    final filterMeta = ReelHelpers.resolveFilter(
      filterId: json['filterId']?.toString() ?? json['filter_id']?.toString(),
      beautyOn: json['beautyOn'] == true || json['beauty_on'] == true,
      beautyIntensity: _parseDouble(json['beautyIntensity'] ?? json['beauty_intensity']),
      description: rawDesc,
      videoId: idStr,
      videoUrl: videoUrlStr,
    );

    final rawStatus = json['status']?.toString();
    final rawStatusLabel = json['statusLabel']?.toString();
    final isDraftVal = json['canContinueDraft'] == true ||
        json['isDraft'] == true ||
        json['draft'] == true ||
        json['type']?.toString().toLowerCase() == 'draft' ||
        (rawStatus != null && rawStatus.toLowerCase().contains('draft')) ||
        (rawStatusLabel != null && rawStatusLabel.toLowerCase().contains('draft'));

    final isLiveVal = !isDraftVal && (
        json['isLive'] == true ||
        json['is_live'] == true ||
        (rawStatus != null && (
            rawStatus.toUpperCase() == 'APPROVED' ||
            rawStatus.toUpperCase() == 'LIVE' ||
            rawStatus.toUpperCase() == 'PUBLISHED' ||
            rawStatus.toUpperCase() == 'ACTIVE')));

    return TrendingVideoItem(
      id: idStr,
      title: json['title']?.toString() ?? '',
      description: effectiveDesc,
      videoUrl: videoUrlStr,
      thumbnailUrl: _extractThumbnailUrl(json),
      hashtags: _extractHashtags(json),
      status: rawStatus,
      statusMeta: json['statusMeta'] is Map
          ? Map<String, dynamic>.from(json['statusMeta'] as Map)
          : null,
      statusBadge: json['statusBadge'] is Map
          ? Map<String, dynamic>.from(json['statusBadge'] as Map)
          : null,
      durationSeconds: _parseInt(json['durationSeconds']),
      views: parsedViews,
      viewCount: parsedViews,
      viewsLabel: normalizedCountLabel(json['viewsLabel'], fallbackCount: parsedViews),
      likes: parsedLikes,
      likeCount: parsedLikes,
      likesLabel: normalizedCountLabel(
        json['likesLabel'] ??
            (json['likesCount'] is String ? json['likesCount'] : null),
        fallbackCount: parsedLikes,
      ),
      comments: parsedComments,
      commentCount: parsedComments,
      commentsLabel: normalizedCountLabel(
        json['commentsLabel'] ??
            (json['commentsCount'] is String ? json['commentsCount'] : null),
        fallbackCount: parsedComments,
      ),
      shares: parsedShares,
      shareCount: parsedShares,
      sharesLabel: normalizedCountLabel(
        json['sharesLabel'] ??
            (json['sharesCount'] is String ? json['sharesCount'] : null),
        fallbackCount: parsedShares,
      ),
      saves: parsedSaves,
      saveCount: parsedSaves,
      savesLabel: normalizedCountLabel(
        json['savesLabel'] ??
            (json['savesCount'] is String ? json['savesCount'] : null),
        fallbackCount: parsedSaves,
      ),
      musicName: (musicMeta?.name != null && musicMeta!.name.isNotEmpty)
          ? musicMeta.name
          : _extractMusicName(json),
      musicUrl: (musicMeta?.url != null && musicMeta!.url.isNotEmpty)
          ? musicMeta.url
          : null,
      musicStartSeconds: musicMeta?.startSeconds,
      musicCropDuration: musicMeta?.durationSeconds,
      averageRating: json['averageRating']?.toString() ?? json['rating']?.toString(),
      talentScore: _extractTalentScore(json),
      talentScoreLabel: json['talentScoreLabel']?.toString(),
      ratingCount: _parseInt(json['ratingCount']) ?? 0,
      createdAt: json['createdAt']?.toString(),
      dateLabel: json['dateLabel']?.toString(),
      statusLabel: rawStatusLabel,
      isLive: isLiveVal,
      canView: json['canView'] == true || isLiveVal,
      canShare: json['canShare'] == true,
      canContinueDraft: isDraftVal,
      canViewFeedback: json['canViewFeedback'] == true,
      primaryAction: json['primaryAction']?.toString(),
      actions: json['actions'] is List
          ? (json['actions'] as List)
              .whereType<Map>()
              .map((a) => Map<String, dynamic>.from(a))
              .toList()
          : const [],
      challenge: json['challenge'] is Map
          ? TrendingVideoChallenge.fromJson(
              Map<String, dynamic>.from(json['challenge'] as Map))
          : null,
      category: _parseCategory(json),
      user: _parseUser(json),
      rank: _parseInt(json['rank']),
      trendingScore: _parseDouble(json['trendingScore']),
      badgeLabel: json['badgeLabel']?.toString(),
      categoryBadge: json['categoryBadge']?.toString() ?? json['category_badge']?.toString(),
      ratingLabel: json['ratingLabel']?.toString(),
      isTrending: json['isTrending'] == true,
      isLiked: _extractIsLiked(json),
      isSaved: parsedIsSaved,
      myRating: _parseDouble(
        json['userRating'] ??
            json['user_rating'] ??
            json['myRating'] ??
            json['my_rating'],
      ),
      isRated: json['isRated'] == true ||
          json['hasRated'] == true ||
          ((_parseDouble(
                    json['userRating'] ??
                        json['user_rating'] ??
                        json['myRating'] ??
                        json['my_rating'],
                  ) ??
                  0.0) >
              0),
      allowRating: parseAllowFlag(json['allowRating'] ?? json['allow_rating']),
      allowComments: parseAllowFlag(json['allowComments'] ?? json['allow_comments']),
      allowShares: parseAllowFlag(json['allowShares'] ?? json['allow_shares']),
      mergedClipPaths: effectiveMergedClips,
      filterId: filterMeta?.filterId,
      beautyOn: filterMeta?.beautyOn ?? false,
      beautyIntensity: filterMeta?.beautyIntensity ?? 0,
    );
  }

  static int _extractLikes(Map<String, dynamic> json) {
    var best = extractCountFromMap(
      json,
      countKeys: const [
        'likesCount',
        'likes_count',
        'likeCount',
        'like_count',
        'totalLikes',
        'total_likes',
        'likes',
      ],
      labelKeys: const ['likesLabel'],
    );
    if (json['hero'] is Map) {
      final hero = _extractLikes(Map<String, dynamic>.from(json['hero'] as Map));
      if (hero > best) best = hero;
    }
    return best;
  }

  static int _extractComments(Map<String, dynamic> json) {
    var best = extractCountFromMap(
      json,
      countKeys: const [
        'commentsCount',
        'comments_count',
        'commentCount',
        'comment_count',
        'totalComments',
        'total_comments',
        'comments',
      ],
      labelKeys: const ['commentsLabel'],
    );
    if (json['hero'] is Map) {
      final hero =
          _extractComments(Map<String, dynamic>.from(json['hero'] as Map));
      if (hero > best) best = hero;
    }
    return best;
  }

  static int _extractShares(Map<String, dynamic> json) {
    return extractCountFromMap(
      json,
      countKeys: const [
        'sharesCount',
        'shares_count',
        'shareCount',
        'share_count',
        'totalShares',
        'total_shares',
        'shares',
      ],
      labelKeys: const ['sharesLabel'],
    );
  }

  static int _extractSaves(Map<String, dynamic> json) {
    var best = extractCountFromMap(
      json,
      countKeys: const [
        'savesCount',
        'saves_count',
        'saveCount',
        'save_count',
        'totalSaves',
        'total_saves',
        'saves',
      ],
      labelKeys: const ['savesLabel'],
    );
    if (json['hero'] is Map) {
      final hero = _extractSaves(Map<String, dynamic>.from(json['hero'] as Map));
      if (hero > best) best = hero;
    }
    return best;
  }

  static TrendingVideoCategory? _parseCategory(Map<String, dynamic> json) {
    if (json['category'] is Map) {
      return TrendingVideoCategory.fromJson(
          Map<String, dynamic>.from(json['category'] as Map));
    }
    if (json['category'] is String &&
        (json['category'] as String).trim().isNotEmpty) {
      final str = (json['category'] as String).trim();
      return TrendingVideoCategory(id: str, name: str);
    }
    if (json['categoryName'] != null &&
        json['categoryName'].toString().trim().isNotEmpty) {
      final str = json['categoryName'].toString().trim();
      return TrendingVideoCategory(id: str, name: str);
    }
    if (json['categoryId'] is String &&
        (json['categoryId'] as String).trim().isNotEmpty) {
      final str = (json['categoryId'] as String).trim();
      return TrendingVideoCategory(id: str, name: str);
    }
    return null;
  }

  static int _extractViews(Map<String, dynamic> json) {
    var best = extractCountFromMap(
      json,
      countKeys: const [
        'viewsCount',
        'views_count',
        'viewCount',
        'view_count',
        'totalViews',
        'total_views',
        'views',
      ],
      labelKeys: const ['viewsLabel'],
    );
    if (json['hero'] is Map) {
      final hero = _extractViews(Map<String, dynamic>.from(json['hero'] as Map));
      if (hero > best) best = hero;
    }
    return best;
  }

  static String? _extractMusicName(Map<String, dynamic> json) {
    final directKeys = ['musicName', 'music_name', 'music', 'soundName', 'sound_name', 'audioTitle'];
    for (final key in directKeys) {
      final val = json[key]?.toString().trim();
      if (val != null && val.isNotEmpty && val != 'null' && !val.startsWith('Original Sound')) return val;
    }
    if (json['audio'] is Map) {
      final name = json['audio']['title']?.toString().trim() ?? json['audio']['name']?.toString().trim();
      if (name != null && name.isNotEmpty && name != 'null') return name;
    }
    return ReelHelpers.parseDescriptionMusic(json['description']?.toString())?.name;
  }

  static ReelMusicMeta? _extractMusicMetaFromJson(Map<String, dynamic> json) {
    final url = json['musicUrl']?.toString().trim() ??
        json['music_url']?.toString().trim() ??
        json['audioUrl']?.toString().trim() ??
        json['audio_url']?.toString().trim();
    if (url == null || url.isEmpty || url == 'null') {
      if (json['audio'] is Map) {
        final audioUrl = (json['audio'] as Map)['url']?.toString().trim() ??
            (json['audio'] as Map)['audioUrl']?.toString().trim();
        if (audioUrl != null && audioUrl.isNotEmpty && audioUrl != 'null') {
          return ReelMusicMeta(
            url: audioUrl,
            name: _extractMusicName(json) ?? '',
            startSeconds: _parseDouble(json['musicStartSeconds'] ?? json['music_start_seconds']) ?? 0,
            durationSeconds: _parseDouble(json['musicCropDuration'] ?? json['music_crop_duration']) ?? 0,
          );
        }
      }
      return null;
    }
    return ReelMusicMeta(
      url: url,
      name: _extractMusicName(json) ?? '',
      startSeconds: _parseDouble(json['musicStartSeconds'] ?? json['music_start_seconds']) ?? 0,
      durationSeconds: _parseDouble(json['musicCropDuration'] ?? json['music_crop_duration']) ?? 0,
    );
  }

  static int? _parseInt(dynamic value) {
    if (value == null) return null;
    if (value is List || value is Map) return null;
    // Prefer parseCount so "1.2K" / doubles are not dropped as null.
    final n = parseCount(value);
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty ||
          trimmed.toLowerCase() == 'null' ||
          trimmed.toLowerCase() == 'undefined') {
        return null;
      }
      return n;
    }
    if (value is num) return value.toInt();
    return n;
  }

  static double? _parseDouble(dynamic value) {
    if (value == null) return null;
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'description': description,
        'videoUrl': videoUrl,
        'thumbnailUrl': thumbnailUrl,
        'status': status,
        'statusMeta': statusMeta,
        'statusBadge': statusBadge,
        'durationSeconds': durationSeconds,
        'views': views,
        'viewCount': viewCount,
        'viewsCount': viewCount,
        'viewsLabel': viewsLabel,
        'likes': likes,
        'likeCount': likeCount,
        'likesCount': likeCount,
        'likesLabel': likesLabel,
        'comments': comments,
        'commentCount': commentCount,
        'commentsCount': commentCount,
        'commentsLabel': commentsLabel,
        'shares': shares,
        'shareCount': shareCount,
        'sharesCount': shareCount,
        'sharesLabel': sharesLabel,
        'saves': saves,
        'saveCount': saveCount,
        'savesCount': saveCount,
        'savesLabel': savesLabel,
        'averageRating': averageRating,
        'talentScore': talentScore,
        'talentScoreLabel': talentScoreLabel,
        'ratingCount': ratingCount,
        'createdAt': createdAt,
        'dateLabel': dateLabel,
        'statusLabel': statusLabel,
        'isLive': isLive,
        'canView': canView,
        'canShare': canShare,
        'canContinueDraft': canContinueDraft,
        'canViewFeedback': canViewFeedback,
        'primaryAction': primaryAction,
        'actions': actions,
        'challenge': challenge?.toJson(),
        'category': category?.toJson(),
        'user': user?.toJson(),
        'rank': rank,
        'trendingScore': trendingScore,
        'badgeLabel': badgeLabel,
        'ratingLabel': ratingLabel,
        'isTrending': isTrending,
        if (filterId != null && filterId!.isNotEmpty) 'filterId': filterId,
        'beautyOn': beautyOn,
        'beautyIntensity': beautyIntensity,
      };
}

class TrendingVideoChallenge {
  const TrendingVideoChallenge({
    required this.id,
    required this.title,
    this.description,
    this.bannerUrl,
    this.status,
    this.isFeatured = false,
    this.startDate,
    this.endDate,
    this.rewardPool,
    this.participationFee,
    this.categoryId,
  });

  final String id;
  final String title;
  final String? description;
  final String? bannerUrl;
  final String? status;
  final bool isFeatured;
  final String? startDate;
  final String? endDate;
  final String? rewardPool;
  final String? participationFee;
  final String? categoryId;

  factory TrendingVideoChallenge.fromJson(Map<String, dynamic> json) {
    return TrendingVideoChallenge(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString(),
      bannerUrl: json['bannerUrl']?.toString(),
      status: json['status']?.toString(),
      isFeatured: json['isFeatured'] == true,
      startDate: json['startDate']?.toString(),
      endDate: json['endDate']?.toString(),
      rewardPool: json['rewardPool']?.toString(),
      participationFee: json['participationFee']?.toString(),
      categoryId: json['categoryId']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'description': description,
        'bannerUrl': bannerUrl,
        'status': status,
        'isFeatured': isFeatured,
        'startDate': startDate,
        'endDate': endDate,
        'rewardPool': rewardPool,
        'participationFee': participationFee,
        'categoryId': categoryId,
      };
}

class TrendingVideoCategory {
  const TrendingVideoCategory({
    required this.id,
    required this.name,
    this.description,
    this.imageUrl,
    this.isActive = true,
  });

  final String id;
  final String name;
  final String? description;
  final String? imageUrl;
  final bool isActive;

  factory TrendingVideoCategory.fromJson(Map<String, dynamic> json) {
    return TrendingVideoCategory(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      description: json['description']?.toString(),
      imageUrl: json['imageUrl']?.toString(),
      isActive: json['isActive'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'imageUrl': imageUrl,
        'isActive': isActive,
      };
}

class TrendingVideoUser {
  const TrendingVideoUser({
    required this.id,
    this.fullName,
    this.username,
    this.profilePhotoUrl,
    this.socialLinks = const {},
    this.talentCategory,
    this.isBlueTick = false,
    this.isVerified = false,
  });

  final String id;
  final String? fullName;
  final String? username;
  final String? profilePhotoUrl;
  final Map<String, dynamic> socialLinks;
  final String? talentCategory;
  final bool isBlueTick;
  final bool isVerified;

  factory TrendingVideoUser.fromJson(Map<String, dynamic> json) {
    final fullName = json['fullName']?.toString() ?? json['name']?.toString() ?? json['creator']?.toString();
    final username = json['username']?.toString() ?? json['handle']?.toString() ?? json['name']?.toString() ?? json['creator']?.toString() ?? json['authorName']?.toString();
    final avatar = json['profilePhotoUrl']?.toString() ?? json['avatarUrl']?.toString() ?? json['avatar']?.toString() ?? json['imageUrl']?.toString();

    return TrendingVideoUser(
      id: json['id']?.toString() ?? '',
      fullName: fullName ?? username,
      username: username ?? fullName,
      profilePhotoUrl: avatar,
      socialLinks: json['socialLinks'] is Map
          ? Map<String, dynamic>.from(json['socialLinks'] as Map)
          : const {},
      talentCategory: json['talentCategory']?.toString(),
      isBlueTick: json['isBlueTick'] == true || json['isVerified'] == true || json['verified'] == true,
      isVerified: json['isVerified'] == true || json['isBlueTick'] == true || json['verified'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'fullName': fullName,
        'username': username,
        'profilePhotoUrl': profilePhotoUrl,
        'socialLinks': socialLinks,
        'talentCategory': talentCategory,
        'isBlueTick': isBlueTick,
        'isVerified': isVerified,
      };
}

class TrendingCategoryItem {
  const TrendingCategoryItem({
    required this.id,
    required this.name,
  });

  final String id;
  final String name;

  factory TrendingCategoryItem.fromJson(Map<String, dynamic> json) {
    return TrendingCategoryItem(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
      };
}

class TrendingFilters {
  const TrendingFilters({
    this.tab,
    this.category,
    this.categoryId,
  });

  final String? tab;
  final String? category;
  final String? categoryId;

  factory TrendingFilters.fromJson(Map<String, dynamic> json) {
    return TrendingFilters(
      tab: json['tab']?.toString(),
      category: json['category']?.toString(),
      categoryId: json['categoryId']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'tab': tab,
        'category': category,
        'categoryId': categoryId,
      };
}

class TrendingPagination {
  const TrendingPagination({
    this.page = 1,
    this.limit = 20,
    this.total = 0,
  });

  final int page;
  final int limit;
  final int total;

  factory TrendingPagination.fromJson(Map<String, dynamic> json) {
    return TrendingPagination(
      page: json['page'] is num
          ? (json['page'] as num).toInt()
          : (int.tryParse(json['page']?.toString() ?? '') ?? 1),
      limit: json['limit'] is num
          ? (json['limit'] as num).toInt()
          : (int.tryParse(json['limit']?.toString() ?? '') ?? 20),
      total: json['total'] is num
          ? (json['total'] as num).toInt()
          : (int.tryParse(json['total']?.toString() ?? '') ?? 0),
    );
  }

  Map<String, dynamic> toJson() => {
        'page': page,
        'limit': limit,
        'total': total,
      };
}
