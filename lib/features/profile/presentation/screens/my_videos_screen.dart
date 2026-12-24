import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:artable_app/app/routes/app_routes.dart';
import 'package:artable_app/app/theme/app_colors.dart';
import 'package:artable_app/core/utils/media_url_utils.dart';
import 'package:artable_app/core/utils/video_share_helper.dart';
import 'package:artable_app/core/widgets/app_back_header.dart';
import 'package:artable_app/core/widgets/app_image.dart';
import 'package:artable_app/core/widgets/app_scaffold.dart';
import 'package:artable_app/core/widgets/filter_pills.dart';
import 'package:artable_app/features/profile/data/models/my_videos_response.dart';
import 'package:artable_app/features/reels/presentation/bloc/reels_cubit.dart';
import 'package:artable_app/features/profile/presentation/bloc/my_videos_cubit.dart';
import 'package:artable_app/features/profile/presentation/bloc/my_videos_state.dart';
import 'package:artable_app/features/auth/presentation/bloc/auth_cubit.dart';
import 'package:artable_app/features/profile/presentation/bloc/profile_cubit.dart';

class MyVideosScreen extends StatefulWidget {
  const MyVideosScreen({
    super.key,
    this.initialTab = 'ALL',
  });

  final String initialTab;

  @override
  State<MyVideosScreen> createState() => _MyVideosScreenState();
}

class _MyVideosScreenState extends State<MyVideosScreen> {
  static const _defaultFilterTabs = [
    ('ALL', 'All'),
    ('LIVE', 'Live'),
    ('UNDER_REVIEW', 'Under Review'),
    ('DRAFTS', 'Drafts'),
    ('REJECTED', 'Rejected'),
    ('SAVED', 'Saved Videos'),
  ];

  @override
  void initState() {
    super.initState();
    context.read<MyVideosCubit>().loadMyVideos(
          tab: widget.initialTab,
          forceRefresh: true,
        );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MyVideosCubit, MyVideosState>(
      builder: (context, state) {
        final cubit = context.read<MyVideosCubit>();

        // Extract tab pills dynamically from API tabs if available, else fallback
        final dynamicTabs = state.tabs.isNotEmpty
            ? state.tabs.map((t) => (t.key, t.label)).toList()
            : List<(String, String)>.from(_defaultFilterTabs);

        if (!dynamicTabs.any((t) => t.$1.toUpperCase() == 'SAVED' || t.$1.toUpperCase() == 'SAVED_VIDEOS')) {
          dynamicTabs.add(('SAVED', 'Saved Videos'));
        }

        final activeTabKey = state.activeTab;
        final selectedTabLabel = dynamicTabs
            .firstWhere(
              (t) => t.$1 == activeTabKey,
              orElse: () => dynamicTabs.first,
            )
            .$2;

        final list = state.videos;
        final emptyState = state.emptyState;
        final isSavedTab = activeTabKey.toUpperCase() == 'SAVED' || activeTabKey.toUpperCase() == 'SAVED_VIDEOS';
        final emptyTitle = emptyState?.title.isNotEmpty == true
            ? emptyState!.title
            : isSavedTab
                ? 'No Saved Videos'
                : 'No Videos Available';
        final emptyMsg = emptyState?.message.isNotEmpty == true
            ? emptyState!.message
            : isSavedTab
                ? 'You have not saved any videos yet. Tap the save icon on any video to bookmark it here.'
                : 'No videos found in this section.';
        final emptyIcon = isSavedTab
            ? Icons.bookmark_border_rounded
            : Icons.video_library_outlined;

        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            _onBack();
          },
          child: AppScreen(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppBackHeader(title: 'My Videos', onBack: _onBack),
              const SizedBox(height: 6),
              FilterPills(
                items: dynamicTabs.map((f) => f.$2).toList(),
                selected: selectedTabLabel,
                onSelected: (label) {
                  final target = dynamicTabs.firstWhere((f) => f.$2 == label);
                  cubit.selectTab(target.$1);
                },
              ),
              const SizedBox(height: 14),
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RefreshIndicator(
                      color: AppColors.purple,
                      onRefresh: () => cubit.loadMyVideos(forceRefresh: true),
                      child: list.isEmpty
                          ? ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
                              children: [
                                if (!state.isLoading)
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 20),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF9F8FC),
                                      borderRadius: BorderRadius.circular(18),
                                      border: Border.all(color: const Color(0xFFECE8F5), width: 1.2),
                                    ),
                                    child: Column(
                                      children: [
                                        Icon(emptyIcon, size: 44, color: AppColors.purple),
                                        const SizedBox(height: 10),
                                        Text(
                                          emptyTitle,
                                          style: const TextStyle(
                                            fontFamily: 'Poppins',
                                            fontSize: 15,
                                            fontWeight: FontWeight.w800,
                                            color: AppColors.text,
                                          ),
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          emptyMsg,
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(
                                            fontFamily: 'Inter',
                                            fontSize: 12.5,
                                            color: AppColors.textSoft,
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                else
                                  const SizedBox(height: 240),
                              ],
                            )
                          : GridView.builder(
                              padding: const EdgeInsets.fromLTRB(20, 0, 20, 30),
                              physics: const AlwaysScrollableScrollPhysics(),
                              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                                childAspectRatio: 0.64,
                              ),
                              itemCount: list.length,
                              itemBuilder: (context, i) => _FigmaMyVideoCard(item: list[i]),
                            ),
                    ),
                    if (state.isLoading)
                      const ColoredBox(
                        color: Color(0xF2FFFFFF),
                        child: Center(
                          child: CircularProgressIndicator(
                            color: AppColors.purple,
                            strokeWidth: 3,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        );
      },
    );
  }

  void _onBack() {
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
      return;
    }
    context.go(AppRoutes.home);
  }
}

class _FigmaMyVideoCard extends StatelessWidget {
  const _FigmaMyVideoCard({required this.item});

  final MyVideoItem item;

  Map<String, dynamic> _enrichUiMap(BuildContext context, MyVideoItem item) {
    final uiMap = item.toUiMap();
    final profileUser = context.read<ProfileCubit>().user;
    final authCubit = context.read<AuthCubit>();
    final realUsername = (profileUser?.username?.trim().isNotEmpty == true
            ? profileUser!.username!.trim()
            : authCubit.username.trim())
        .replaceAll('@', '');
    final realFullName = (profileUser?.fullName?.trim().isNotEmpty == true
            ? profileUser!.fullName!.trim()
            : authCubit.fullName.trim());
    final realAvatar = (profileUser?.profilePhotoUrl?.trim().isNotEmpty == true
            ? profileUser!.profilePhotoUrl!.trim()
            : authCubit.avatarUrl.trim());
    final realUserId = profileUser?.id ?? authCubit.userId;

    if (uiMap['username'] == null || (uiMap['username'] as String).isEmpty) {
      uiMap['username'] = realUsername;
    }
    if (uiMap['handle'] == null || uiMap['handle'] == '@user' || (uiMap['handle'] as String).isEmpty) {
      uiMap['handle'] = realUsername.isNotEmpty ? '@$realUsername' : '@user';
    }
    if (uiMap['creator'] == null || uiMap['creator'] == 'You' || (uiMap['creator'] as String).isEmpty) {
      uiMap['creator'] = realFullName.isNotEmpty ? realFullName : realUsername;
    }
    if (uiMap['avatarUrl'] == null || (uiMap['avatarUrl'] as String).isEmpty || (uiMap['avatarUrl'] as String).contains('pravatar.cc')) {
      if (realAvatar.isNotEmpty && !realAvatar.contains('pravatar.cc')) {
        uiMap['avatarUrl'] = realAvatar;
      }
    }
    if (uiMap['userId'] == null || (uiMap['userId'] as String).isEmpty) {
      uiMap['userId'] = realUserId ?? '';
      uiMap['user_id'] = realUserId ?? '';
    }
    final rawVideo = uiMap['videoUrl']?.toString().trim() ?? '';
    final needsVideo = rawVideo.isEmpty ||
        rawVideo == 'null' ||
        MediaUrlUtils.looksLikeImageUrl(rawVideo);
    if (needsVideo) {
      final clips = uiMap['mergedClipPaths'];
      if (clips is List) {
        for (final c in clips) {
          final resolved = MediaUrlUtils.resolve(c.toString()).trim();
          if (resolved.isNotEmpty && !MediaUrlUtils.looksLikeImageUrl(resolved)) {
            uiMap['videoUrl'] = resolved;
            break;
          }
        }
      }
    }
    uiMap['isMyVideo'] = true;
    return uiMap;
  }

  @override
  Widget build(BuildContext context) {
    final statusRaw = item.status.toLowerCase();
    final title = item.title.isNotEmpty ? item.title : 'Challenge Video';
    final challengeObj = item.challenge;
    final challengeId = challengeObj?['id']?.toString() ?? '';
    final challengeBanner = (challengeObj?['bannerUrl']?.toString() ??
            challengeObj?['imageUrl']?.toString() ??
            challengeObj?['coverUrl']?.toString() ??
            '')
        .trim();

    final rawThumb = item.thumbnailUrl.trim();
    final rawVideo = (item.videoUrl ?? '').trim();
    final isThumbValid = rawThumb.isNotEmpty && !MediaUrlUtils.isDummyThumbnail(rawThumb);
    final effectiveThumb = isThumbValid
        ? rawThumb
        : (rawVideo.isNotEmpty
            ? rawVideo
            : (challengeBanner.isNotEmpty && !MediaUrlUtils.isDummyThumbnail(challengeBanner)
                ? challengeBanner
                : ''));
    final effectiveVideo = rawVideo.isNotEmpty
        ? rawVideo
        : (MediaUrlUtils.looksLikeVideoUrl(effectiveThumb) ? effectiveThumb : null);
    final fallbackImg = (challengeBanner.isNotEmpty && !MediaUrlUtils.isDummyThumbnail(challengeBanner))
        ? challengeBanner
        : null;

    final views = item.viewsLabel;
    final likes = item.likesLabel;
    final comments = item.commentsLabel;
    final date = item.dateLabel;
    final rejectionReason = item.rejectionReason;
    final talentScore = item.talentScoreLabel;

    Color badgeColor;
    String badgeLabel;

    if (statusRaw == 'approved' || statusRaw == 'live' || item.isLive) {
      badgeColor = const Color(0xFF00C853);
      badgeLabel = 'LIVE';
    } else if (statusRaw == 'pending_review' || statusRaw == 'under_review') {
      badgeColor = const Color(0xFFFF9800);
      badgeLabel = 'UNDER REVIEW';
    } else if (statusRaw == 'draft') {
      badgeColor = const Color(0xFF5E2EAA);
      badgeLabel = 'DRAFT';
    } else if (statusRaw == 'saved') {
      badgeColor = const Color(0xFF00B0FF);
      badgeLabel = 'SAVED';
    } else {
      badgeColor = const Color(0xFFFF3B30);
      badgeLabel = 'REJECTED';
    }

    if (item.statusBadge?.label.isNotEmpty == true) {
      badgeLabel = item.statusBadge!.label.toUpperCase();
    } else if (item.statusLabel?.isNotEmpty == true) {
      badgeLabel = item.statusLabel!.toUpperCase();
    }

    final hasScore = talentScore.isNotEmpty && talentScore != '0' && talentScore != '0.0';

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFECE8F5), width: 1.2),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D15083C),
            blurRadius: 14,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Thumbnail with top rounded corners and Status Badge / Rating Pill
          Expanded(
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(14.8)),
              child: SizedBox(
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                children: [
                  GestureDetector(
                    onTap: () {
                      final isDraft = item.canContinueDraft || statusRaw == 'draft';
                      if (isDraft) {
                        final challengeObj = item.challenge;
                        final challengeId = challengeObj?['id']?.toString() ?? '';
                        if (challengeId.isNotEmpty) {
                          context.push('/studio-drafts?id=$challengeId');
                        } else {
                          context.push('/studio-drafts');
                        }
                        return;
                      }
                      final routeId = item.id.isNotEmpty ? item.id : challengeId;
                      final uiMap = _enrichUiMap(context, item);
                      context.read<ReelsCubit>().syncVideos([uiMap]);
                      context.push('/video-detail?id=$routeId', extra: uiMap);
                    },
                    child: AppImage(
                      url: effectiveThumb,
                      videoUrl: effectiveVideo,
                      fallbackUrl: fallbackImg,
                      fit: BoxFit.cover,
                      isVideo: true,
                    ),
                  ),
                  // Status Badge (Top-Left)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: badgeColor,
                        borderRadius: BorderRadius.circular(5),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x33000000),
                            blurRadius: 4,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                      child: Text(
                        badgeLabel,
                        style: const TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                  ),
                  // Score Pill (Top-Right)
                  if (hasScore)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xCC000000),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.star, size: 9.5, color: Color(0xFFFFC107)),
                            const SizedBox(width: 2.5),
                            Text(
                              talentScore,
                              style: const TextStyle(
                                fontFamily: 'Poppins',
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  // Delete Overlay Button (Top-Right)
                  Positioned(
                    top: 8,
                    right: hasScore ? 38 : 8,
                    child: GestureDetector(
                      onTap: () => _confirmAndDeleteVideo(context, item.id, title),
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.92),
                          shape: BoxShape.circle,
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x33000000),
                              blurRadius: 4,
                              offset: Offset(0, 1),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.delete_outline_rounded,
                          size: 15,
                          color: Color(0xFFFF3B30),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppColors.text,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 5),

                Row(
                  children: [
                    const Icon(Icons.remove_red_eye_outlined, size: 10.5, color: AppColors.textSoft),
                    const SizedBox(width: 2),
                    Flexible(
                      child: Text(
                        views,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSoft,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    const Icon(Icons.favorite_border_rounded, size: 10.5, color: AppColors.textSoft),
                    const SizedBox(width: 2),
                    Flexible(
                      child: Text(
                        likes,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSoft,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    const Icon(Icons.chat_bubble_outline_rounded, size: 10, color: AppColors.textSoft),
                    const SizedBox(width: 2),
                    Flexible(
                      child: Text(
                        comments,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSoft,
                        ),
                      ),
                    ),
                  ],
                ),
                if (date.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    date,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 8.5,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textFaint,
                    ),
                  ),
                ],

                if (statusRaw == 'rejected' && rejectionReason != null && rejectionReason.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    rejectionReason,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 8.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFFF3B30),
                      height: 1.15,
                    ),
                  ),
                ],

                const SizedBox(height: 8),

                if (statusRaw == 'draft' || item.canContinueDraft)
                  Row(
                    children: [
                      Expanded(
                        child: _buildSmallActionButton(
                          icon: Icons.edit_outlined,
                          label: 'Continue',
                          onTap: () {
                            final challengeObj = item.challenge;
                            final challengeId = challengeObj?['id']?.toString() ?? '';
                            if (challengeId.isNotEmpty) {
                              context.push('/studio-drafts?id=$challengeId');
                            } else {
                              context.push('/studio-drafts');
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: _buildSmallActionButton(
                          icon: Icons.share_outlined,
                          label: 'Share',
                          onTap: () {
                            unawaited(VideoShareHelper.precacheVideo(item.videoUrl, videoId: item.id));
                            context.push(
                              '${AppRoutes.shareReport}?id=${item.id}',
                              extra: {
                                'reelId': item.id,
                                'videoUrl': item.videoUrl,
                                'title': item.title,
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  )
                else
                  Row(
                    children: [
                      Expanded(
                        child: _buildSmallActionButton(
                          icon: Icons.remove_red_eye_outlined,
                          label: 'View',
                          onTap: () {
                            final challengeObj = item.challenge;
                            final challengeId = challengeObj?['id']?.toString() ?? '';
                            final routeId = item.id.isNotEmpty ? item.id : challengeId;
                            final uiMap = _enrichUiMap(context, item);
                            context.read<ReelsCubit>().syncVideos([uiMap]);
                            context.push('/video-detail?id=$routeId', extra: uiMap);
                          },
                        ),
                      ),
                      if (!item.isUnderReview) ...[
                        const SizedBox(width: 5),
                        Expanded(
                          child: _buildSmallActionButton(
                            icon: Icons.share_outlined,
                            label: 'Share',
                            onTap: () {
                              unawaited(VideoShareHelper.precacheVideo(item.videoUrl, videoId: item.id));
                              context.push(
                                '${AppRoutes.shareReport}?id=${item.id}',
                                extra: {
                                  'reelId': item.id,
                                  'videoUrl': item.videoUrl,
                                  'title': item.title,
                                },
                              );
                            },
                          ),
                        ),
                      ],
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmAndDeleteVideo(
    BuildContext context,
    String videoId,
    String videoTitle,
  ) async {
    bool isDeleting = false;

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => PopScope(
          canPop: !isDeleting,
          child: Dialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            backgroundColor: Colors.white,
            insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            child: Padding(
              padding: const EdgeInsets.all(22.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    decoration: const BoxDecoration(
                      color: Color(0xFFFFF2F2),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.delete_outline_rounded,
                      color: Color(0xFFFF3B30),
                      size: 32,
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Delete Video?',
                    style: TextStyle(
                      fontFamily: 'Poppins',
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF241E38),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Are you sure you want to delete "$videoTitle"? This action cannot be undone.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 12.5,
                      color: Color(0xFF7A7090),
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 22),
                  if (isDeleting)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 30,
                            height: 30,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.8,
                              color: Color(0xFFFF3B30),
                            ),
                          ),
                          SizedBox(height: 12),
                          Text(
                            'Deleting video...',
                            style: TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF7A7090),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.of(ctx).pop(false),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Color(0xFFECE8F5), width: 1.5),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            child: const Text(
                              'Cancel',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF7A7090),
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () async {
                              setDialogState(() {
                                isDeleting = true;
                              });

                              final myVideosCubit = context.read<MyVideosCubit>();
                              final profileCubit = context.read<ProfileCubit>();

                              final success = await myVideosCubit.deleteVideo(videoId);
                              profileCubit.removeVideoOptimistically(videoId);
                              profileCubit.loadProfile(forceRefresh: true);

                              if (ctx.mounted) {
                                Navigator.of(ctx).pop(success);
                              }
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFFF3B30),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            child: const Text(
                              'Delete',
                              style: TextStyle(
                                fontFamily: 'Poppins',
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    if (result != null && context.mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result ? 'Video deleted successfully' : 'Failed to delete video',
            style: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          duration: const Duration(milliseconds: 1500),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          backgroundColor: result ? const Color(0xFF8B3DFF) : Colors.red,
        ),
      );
    }
  }


  Widget _buildSmallActionButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: const Color(0xFFF7F5FC),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: const Color(0xFFECE8F5), width: 1),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 10.5, color: AppColors.text),
            const SizedBox(width: 2.5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 9.0,
                  fontWeight: FontWeight.w700,
                  color: AppColors.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
