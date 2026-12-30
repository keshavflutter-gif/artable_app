import 'package:artable_app/core/utils/media_url_utils.dart';

import 'categories_response.dart';

class ChallengesListResponse {
  const ChallengesListResponse({
    required this.success,
    this.message,
    required this.data,
    this.ads = const [],
    this.pagination,
  });

  final bool success;
  final String? message;
  final List<ChallengeDetailData> data;
  final List<dynamic> ads;
  final Map<String, dynamic>? pagination;

  factory ChallengesListResponse.fromJson(Map<String, dynamic> json) {
    return ChallengesListResponse(
      success: json['success'] == true,
      message: json['message']?.toString(),
      data: _parseChallenges(json['data']),
      ads: json['ads'] is List ? (json['ads'] as List) : const [],
      pagination: json['pagination'] is Map
          ? Map<String, dynamic>.from(json['pagination'] as Map)
          : null,
    );
  }

  static List<ChallengeDetailData> _parseChallenges(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) =>
            ChallengeDetailData.fromJson(Map<String, dynamic>.from(item)))
        .where((challenge) => challenge.id.isNotEmpty && challenge.title.isNotEmpty)
        .toList();
  }
}

class ChallengeDetailResponse {
  const ChallengeDetailResponse({
    required this.success,
    this.message,
    this.data,
    this.ads = const [],
    this.pagination,
  });

  final bool success;
  final String? message;
  final ChallengeDetailData? data;
  final List<dynamic> ads;
  final Map<String, dynamic>? pagination;

  factory ChallengeDetailResponse.fromJson(Map<String, dynamic> json) {
    return ChallengeDetailResponse(
      success: json['success'] == true,
      message: json['message']?.toString(),
      data: _parseChallengeData(json['data']),
      ads: json['ads'] is List ? (json['ads'] as List) : const [],
      pagination: json['pagination'] is Map
          ? Map<String, dynamic>.from(json['pagination'] as Map)
          : null,
    );
  }

  static ChallengeDetailData? _parseChallengeData(dynamic raw) {
    if (raw == null) return null;
    if (raw is List && raw.isNotEmpty) {
      final first = raw.first;
      if (first is Map) {
        return ChallengeDetailData.fromJson(Map<String, dynamic>.from(first));
      }
    }
    if (raw is Map) {
      return ChallengeDetailData.fromJson(Map<String, dynamic>.from(raw));
    }
    return null;
  }
}

class ChallengeDetailData {
  const ChallengeDetailData({
    required this.id,
    required this.title,
    this.description = '',
    this.rules = const [],
    this.prizeBreakdown = const [],
    this.rewardPool = '',
    this.prizePoolLabel = '',
    this.participationFee = '0',
    this.bannerUrl = '',
    this.category,
    this.categoryName = '',
    this.status = 'ACTIVE',
    this.isFeatured = false,
    this.maxVideoDuration = 60,
    this.startDate = '',
    this.endDate = '',
    this.endDateLabel = '',
    this.daysLeft = 0,
    this.daysLeftLabel = '',
    this.joinedCount = 0,
    this.joinedLabel = '',
    this.joined = false,
    this.approvedVideosCount = 0,
    this.averageRating = 0,
    this.topParticipants = const [],
  });

  final String id;
  final String title;
  final String description;
  final List<String> rules;
  final List<PrizeBreakdownItem> prizeBreakdown;
  final List<ChallengeDetailParticipant> topParticipants;
  final String rewardPool;
  final String prizePoolLabel;
  final String participationFee;
  final String bannerUrl;
  final CategoryDetailItem? category;
  final String categoryName;
  final String status;
  final bool isFeatured;
  final int maxVideoDuration;
  final String startDate;
  final String endDate;
  final String endDateLabel;
  final int daysLeft;
  final String daysLeftLabel;
  final int joinedCount;
  final String joinedLabel;
  /// Whether the current user has already joined this challenge.
  final bool joined;
  final int approvedVideosCount;
  final num averageRating;

  factory ChallengeDetailData.fromJson(Map<String, dynamic> json) {
    return ChallengeDetailData(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      rules: _parseRules(json['rules']),
      prizeBreakdown: _parsePrizeBreakdown(json['prizeBreakdown']),
      topParticipants: _parseTopParticipants(json['topParticipants'] ?? json['top_participants'] ?? json['participants']),
      rewardPool: json['rewardPool']?.toString() ?? '',
      prizePoolLabel: json['prizePoolLabel']?.toString() ?? '',
      participationFee: json['participationFee']?.toString() ?? '0',
      bannerUrl: _extractBannerUrl(json),
      category: json['category'] is Map
          ? CategoryDetailItem.fromJson(
              Map<String, dynamic>.from(json['category'] as Map))
          : null,
      categoryName: json['categoryName']?.toString() ??
          (json['category'] is Map ? json['category']['name']?.toString() ?? '' : ''),
      status: json['status']?.toString() ?? 'ACTIVE',
      isFeatured: json['isFeatured'] == true,
      maxVideoDuration: _parseInt(json['maxVideoDuration'], 60),
      startDate: json['startDate']?.toString() ?? '',
      endDate: json['endDate']?.toString() ?? '',
      endDateLabel: json['endDateLabel']?.toString() ?? '',
      daysLeft: _parseInt(json['daysLeft'], 0),
      daysLeftLabel: json['daysLeftLabel']?.toString() ?? '',
      joinedCount: _parseInt(json['joinedCount'], 0),
      joinedLabel: json['joinedLabel']?.toString() ?? '',
      joined: json['joined'] == true ||
          json['hasJoined'] == true ||
          json['isJoined'] == true,
      approvedVideosCount: _parseInt(json['approvedVideosCount'], 0),
      averageRating: json['averageRating'] is num
          ? (json['averageRating'] as num)
          : (num.tryParse(json['averageRating']?.toString() ?? '0') ?? 0),
    );
  }

  ChallengeDetailData copyWith({
    String? id,
    String? title,
    String? description,
    List<String>? rules,
    List<PrizeBreakdownItem>? prizeBreakdown,
    List<ChallengeDetailParticipant>? topParticipants,
    String? rewardPool,
    String? prizePoolLabel,
    String? participationFee,
    String? bannerUrl,
    CategoryDetailItem? category,
    String? categoryName,
    String? status,
    bool? isFeatured,
    int? maxVideoDuration,
    String? startDate,
    String? endDate,
    String? endDateLabel,
    int? daysLeft,
    String? daysLeftLabel,
    int? joinedCount,
    String? joinedLabel,
    bool? joined,
    int? approvedVideosCount,
    num? averageRating,
  }) {
    return ChallengeDetailData(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      rules: rules ?? this.rules,
      prizeBreakdown: prizeBreakdown ?? this.prizeBreakdown,
      topParticipants: topParticipants ?? this.topParticipants,
      rewardPool: rewardPool ?? this.rewardPool,
      prizePoolLabel: prizePoolLabel ?? this.prizePoolLabel,
      participationFee: participationFee ?? this.participationFee,
      bannerUrl: bannerUrl ?? this.bannerUrl,
      category: category ?? this.category,
      categoryName: categoryName ?? this.categoryName,
      status: status ?? this.status,
      isFeatured: isFeatured ?? this.isFeatured,
      maxVideoDuration: maxVideoDuration ?? this.maxVideoDuration,
      startDate: startDate ?? this.startDate,
      endDate: endDate ?? this.endDate,
      endDateLabel: endDateLabel ?? this.endDateLabel,
      daysLeft: daysLeft ?? this.daysLeft,
      daysLeftLabel: daysLeftLabel ?? this.daysLeftLabel,
      joinedCount: joinedCount ?? this.joinedCount,
      joinedLabel: joinedLabel ?? this.joinedLabel,
      joined: joined ?? this.joined,
      approvedVideosCount: approvedVideosCount ?? this.approvedVideosCount,
      averageRating: averageRating ?? this.averageRating,
    );
  }

  static List<String> _parseRules(dynamic raw) {
    if (raw is! List) return const [];
    return raw.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
  }

  static List<PrizeBreakdownItem> _parsePrizeBreakdown(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => PrizeBreakdownItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  static List<ChallengeDetailParticipant> _parseTopParticipants(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => ChallengeDetailParticipant.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  static int _parseInt(dynamic value, int fallback) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? fallback;
    return fallback;
  }

  /// Picks the first usable challenge image from list/detail payloads.
  /// Empty `bannerUrl: ""` must not block `imageUrl` / `coverUrl` fallbacks.
  static String _extractBannerUrl(Map<String, dynamic> json) {
    String? fromValue(dynamic value) {
      if (value == null) return null;
      if (value is String) {
        final resolved = MediaUrlUtils.resolve(value);
        return resolved.isNotEmpty ? resolved : null;
      }
      if (value is Map) {
        final map = Map<String, dynamic>.from(value);
        for (final key in [
          'url',
          'src',
          'imageUrl',
          'bannerUrl',
          'path',
          'uri',
        ]) {
          final nested = fromValue(map[key]);
          if (nested != null) return nested;
        }
      }
      return null;
    }

    for (final key in [
      'bannerUrl',
      'imageUrl',
      'coverUrl',
      'cover_url',
      'banner',
      'image',
      'thumbnailUrl',
      'posterUrl',
    ]) {
      final picked = fromValue(json[key]);
      if (picked != null) return picked;
    }

    final category = json['category'];
    if (category is Map) {
      final cat = Map<String, dynamic>.from(category);
      for (final key in ['imageUrl', 'bannerUrl', 'coverUrl', 'image']) {
        final picked = fromValue(cat[key]);
        if (picked != null) return picked;
      }
    }

    return '';
  }

  String get formattedPrizePool {
    if (rewardPool.isNotEmpty) {
      final numVal = num.tryParse(rewardPool.replaceAll(RegExp(r'[^0-9.]'), ''));
      if (numVal != null) {
        return '₹${_formatCurrency(numVal.toInt())}';
      }
    }
    if (prizePoolLabel.isNotEmpty) {
      final cleaned = prizePoolLabel.replaceAll('\$', '₹');
      return cleaned;
    }
    return '₹5,000';
  }

  static String _formatCurrency(int amount) {
    final str = amount.toString();
    if (str.length <= 3) return str;
    final lastThree = str.substring(str.length - 3);
    final rest = str.substring(0, str.length - 3);
    final formattedRest = rest.replaceAllMapped(
      RegExp(r'(\d)(?=(\d{2})+(?!\d))'),
      (m) => '${m[1]},',
    );
    return '$formattedRest,$lastThree';
  }

  Map<String, dynamic> toUiMap() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'rules': rules,
      'prizeBreakdown': prizeBreakdown.map((p) => p.toUiMap()).toList(),
      'prize': formattedPrizePool,
      'participants': joinedCount,
      'joinedCount': joinedCount,
      'joinedLabel': joinedLabel.isNotEmpty ? joinedLabel : '$joinedCount joined',
      'joined': joined,
      'hasJoined': joined,
      'daysLeft': daysLeft,
      'daysLeftLabel': daysLeftLabel.isNotEmpty ? daysLeftLabel : '$daysLeft days left',
      'timeLeft': daysLeftLabel.isNotEmpty ? daysLeftLabel : '$daysLeft days left',
      'endDate': endDate,
      'endDateLabel': endDateLabel,
      'imageUrl': bannerUrl,
      'bannerUrl': bannerUrl,
      'category': categoryName.isNotEmpty ? categoryName : 'Dance',
      'categoryId': category?.id,
      'status': status.toLowerCase(),
      'isFeatured': isFeatured,
      'maxVideoDuration': maxVideoDuration,
      'topParticipants': topParticipants.map((p) => p.toUiMap()).toList(),
    };
  }
}

class ChallengeDetailParticipant {
  const ChallengeDetailParticipant({
    required this.name,
    this.avatarUrl = '',
    this.score = 0.0,
    this.userId,
    this.rank,
  });

  final String name;
  final String avatarUrl;
  final double score;
  final String? userId;
  final int? rank;

  factory ChallengeDetailParticipant.fromJson(Map<String, dynamic> json) {
    return ChallengeDetailParticipant(
      name: json['name']?.toString() ??
          json['username']?.toString() ??
          (json['user'] is Map
              ? json['user']['name']?.toString() ?? json['user']['username']?.toString() ?? 'User'
              : 'User'),
      avatarUrl: json['profilePhotoUrl']?.toString() ??
          json['avatarUrl']?.toString() ??
          json['avatar']?.toString() ??
          json['profilePicture']?.toString() ??
          (json['user'] is Map
              ? json['user']['profilePhotoUrl']?.toString() ??
                  json['user']['avatarUrl']?.toString() ??
                  json['user']['avatar']?.toString() ??
                  json['user']['profilePicture']?.toString() ??
                  ''
              : ''),
      score: (json['score'] is num)
          ? (json['score'] as num).toDouble()
          : (double.tryParse(json['score']?.toString() ?? '0') ?? 0.0),
      userId: json['userId']?.toString() ??
          (json['user'] is Map ? json['user']['id']?.toString() : null),
      rank: json['rank'] is int
          ? json['rank'] as int
          : int.tryParse(json['rank']?.toString() ?? ''),
    );
  }

  Map<String, dynamic> toUiMap() {
    return {
      'name': name,
      'avatarUrl': avatarUrl,
      'score': score,
      'userId': userId,
      'rank': rank,
    };
  }
}

class PrizeBreakdownItem {
  const PrizeBreakdownItem({
    required this.position,
    required this.title,
    required this.prize,
    this.badge,
  });

  final int position;
  final String title;
  final String prize;
  final String? badge;

  factory PrizeBreakdownItem.fromJson(Map<String, dynamic> json) {
    return PrizeBreakdownItem(
      position: _parseInt(json['position'], 1),
      title: json['title']?.toString() ?? '1st Place',
      prize: json['prize']?.toString() ?? '',
      badge: json['badge']?.toString(),
    );
  }

  static int _parseInt(dynamic value, int fallback) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? fallback;
    return fallback;
  }

  String get formattedPrize {
    final numVal = num.tryParse(prize.replaceAll(RegExp(r'[^0-9.]'), ''));
    if (numVal != null) {
      return '₹${_formatCurrency(numVal.toInt())}';
    }
    if (prize.isNotEmpty) {
      if (!prize.startsWith('₹') && !prize.startsWith('\$')) {
        return '₹$prize';
      }
      return prize.replaceAll('\$', '₹');
    }
    return '₹0';
  }

  static String _formatCurrency(int amount) {
    final str = amount.toString();
    if (str.length <= 3) return str;
    final lastThree = str.substring(str.length - 3);
    final rest = str.substring(0, str.length - 3);
    final formattedRest = rest.replaceAllMapped(
      RegExp(r'(\d)(?=(\d{2})+(?!\d))'),
      (m) => '${m[1]},',
    );
    return '$formattedRest,$lastThree';
  }

  Map<String, dynamic> toUiMap() {
    return {
      'place': title.isNotEmpty ? title : '${position}st Place',
      'reward': badge != null && badge!.isNotEmpty
          ? '$formattedPrize + $badge'
          : formattedPrize,
      'amount': formattedPrize,
      'badge': badge,
      'position': position,
    };
  }
}

class JoinChallengeResponse {
  const JoinChallengeResponse({
    required this.success,
    this.message,
    this.data,
  });

  final bool success;
  final String? message;
  final JoinChallengeData? data;

  factory JoinChallengeResponse.fromJson(Map<String, dynamic> json) {
    return JoinChallengeResponse(
      success: json['success'] == true,
      message: json['message']?.toString(),
      data: json['data'] is Map
          ? JoinChallengeData.fromJson(
              Map<String, dynamic>.from(json['data'] as Map))
          : null,
    );
  }
}

class JoinChallengeData {
  const JoinChallengeData({
    required this.id,
    required this.userId,
    required this.challengeId,
    this.videoId,
    this.status = 'DRAFT',
    this.submittedAt,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String userId;
  final String challengeId;
  final String? videoId;
  final String status;
  final String? submittedAt;
  final String? createdAt;
  final String? updatedAt;

  factory JoinChallengeData.fromJson(Map<String, dynamic> json) {
    return JoinChallengeData(
      id: json['id']?.toString() ?? '',
      userId: json['userId']?.toString() ?? '',
      challengeId: json['challengeId']?.toString() ?? '',
      videoId: json['videoId']?.toString(),
      status: json['status']?.toString() ?? 'DRAFT',
      submittedAt: json['submittedAt']?.toString(),
      createdAt: json['createdAt']?.toString(),
      updatedAt: json['updatedAt']?.toString(),
    );
  }
}

