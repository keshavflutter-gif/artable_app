import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'package:artable_app/app/theme/app_colors.dart';
import 'package:artable_app/core/widgets/app_back_header.dart';
import 'package:artable_app/core/widgets/app_image.dart';
import 'package:artable_app/core/widgets/app_scaffold.dart';
import 'package:artable_app/core/widgets/filter_pills.dart';
import 'package:artable_app/features/auth/presentation/bloc/auth_cubit.dart';
import 'package:artable_app/features/trending/data/repositories/search_repository.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  SearchRepository? _repo;

  bool _isLoading = false;
  int _requestSeq = 0;
  List<Map<String, dynamic>> _creators = const [];
  List<Map<String, dynamic>> _videos = const [];
  List<Map<String, dynamic>> _challenges = const [];

  SearchRepository _repository() {
    if (_repo != null) return _repo!;
    try {
      final auth = context.read<AuthCubit>();
      return _repo = SearchRepository(
        onTokensRefreshed: auth.applyRefreshedTokens,
        onSessionRefreshFailed: auth.handleSessionRefreshFailed,
      );
    } catch (_) {
      return _repo = SearchRepository();
    }
  }

  void _onSubmitted([String? q]) {
    FocusScope.of(context).unfocus();
    _debounce?.cancel();
    final query = (q ?? _controller.text).trim();
    if (query.isEmpty) return;
    setState(() => _isLoading = true);
    unawaited(_fetchSuggestions(query));
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    if (query.isEmpty) {
      _requestSeq++;
      setState(() {
        _isLoading = false;
        _creators = const [];
        _videos = const [];
        _challenges = const [];
      });
      return;
    }

    setState(() => _isLoading = true);
    _debounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_fetchSuggestions(query));
    });
  }

  Future<void> _fetchSuggestions(String query) async {
    final seq = ++_requestSeq;
    try {
      String? sessionToken;
      String? refreshToken;
      try {
        final auth = context.read<AuthCubit>();
        sessionToken = auth.sessionToken;
        refreshToken = auth.refreshToken;
      } catch (_) {}

      final res = await _repository().search(
        query: query,
        limit: 10,
        sessionToken: sessionToken,
        refreshToken: refreshToken,
      );
      if (!mounted || seq != _requestSeq) return;

      final creators = (res['creators'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final videos = (res['videos'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final challenges = (res['challenges'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      setState(() {
        _creators = creators;
        _videos = videos;
        _challenges = challenges;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted || seq != _requestSeq) return;
      setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _controller.text.trim();
    final hasAnySuggestion =
        _creators.isNotEmpty || _challenges.isNotEmpty || _videos.isNotEmpty;

    return AppScreen(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppBackHeader(title: 'Search'),
          AppSearchBar(
            controller: _controller,
            autofocus: true,
            onChanged: _onQueryChanged,
            onSubmitted: _onSubmitted,
          ),
          Expanded(
            child: query.isEmpty
                ? const SingleChildScrollView(
                    child: AppContent(
                      noBottomPad: true,
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 48),
                        child: EmptyNote(
                          message:
                              'Search creators, videos, and challenges using the bar above.',
                        ),
                      ),
                    ),
                  )
                : (_isLoading && !hasAnySuggestion)
                    ? const Center(
                        child: CircularProgressIndicator(
                          color: AppColors.purple,
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                        children: [
                          _SuggestionTile(
                            leading: const CircleAvatar(
                              radius: 18,
                              backgroundColor: Color(0xFFF3EBFF),
                              child: Icon(
                                Icons.search_rounded,
                                size: 18,
                                color: AppColors.purple,
                              ),
                            ),
                            title: 'Search for "$query"',
                            subtitle: 'See all matching results',
                            onTap: () => context.push(
                              '/search-results?q=${Uri.encodeComponent(query)}',
                            ),
                          ),
                          if (_creators.isNotEmpty) ...[
                            const _SuggestionHeader('Creators'),
                            ..._creators.take(5).map((c) {
                              final id = c['id']?.toString() ?? '';
                              final name = (c['fullName'] ??
                                      c['name'] ??
                                      c['username'] ??
                                      'Creator')
                                  .toString();
                              final handle = c['username']?.toString() ?? '';
                              final avatar = (c['profilePhotoUrl'] ??
                                      c['avatarUrl'] ??
                                      c['profileImage'] ??
                                      '')
                                  .toString();
                              return _SuggestionTile(
                                leading: ClipOval(
                                  child: SizedBox(
                                    width: 36,
                                    height: 36,
                                    child: AppImage(
                                      url: avatar,
                                      width: 36,
                                      height: 36,
                                      placeholderIcon: Icons.person_rounded,
                                    ),
                                  ),
                                ),
                                title: name,
                                subtitle: handle.isNotEmpty ? '@$handle' : null,
                                onTap: () {
                                  if (id.isEmpty) {
                                    context.push(
                                      '/search-results?q=${Uri.encodeComponent(name)}',
                                    );
                                  } else {
                                    context.push('/public-profile?id=$id');
                                  }
                                },
                              );
                            }),
                          ],
                          if (_challenges.isNotEmpty) ...[
                            const _SuggestionHeader('Challenges'),
                            ..._challenges.take(5).map((c) {
                              final id = c['id']?.toString() ?? '';
                              final title =
                                  (c['title'] ?? c['name'] ?? 'Challenge')
                                      .toString();
                              final cat =
                                  (c['categoryName'] ?? c['category'] ?? '')
                                      .toString();
                              return _SuggestionTile(
                                leading: const CircleAvatar(
                                  radius: 18,
                                  backgroundColor: Color(0xFFFFF1F6),
                                  child: Icon(
                                    Icons.emoji_events_outlined,
                                    size: 18,
                                    color: AppColors.pink,
                                  ),
                                ),
                                title: title,
                                subtitle: cat.isNotEmpty ? cat : null,
                                onTap: () {
                                  if (id.isEmpty) {
                                    context.push(
                                      '/search-results?q=${Uri.encodeComponent(title)}',
                                    );
                                  } else {
                                    context.push('/challenge-detail?id=$id');
                                  }
                                },
                              );
                            }),
                          ],
                          if (_videos.isNotEmpty) ...[
                            const _SuggestionHeader('Videos'),
                            ..._videos.take(5).map((v) {
                              final id = v['id']?.toString() ?? '';
                              final title = (v['title'] ??
                                      v['caption'] ??
                                      v['description'] ??
                                      'Video')
                                  .toString();
                              return _SuggestionTile(
                                leading: const CircleAvatar(
                                  radius: 18,
                                  backgroundColor: Color(0xFFF3EBFF),
                                  child: Icon(
                                    Icons.play_circle_outline_rounded,
                                    size: 18,
                                    color: AppColors.purple,
                                  ),
                                ),
                                title: title,
                                onTap: () {
                                  if (id.isEmpty) {
                                    context.push(
                                      '/search-results?q=${Uri.encodeComponent(title)}',
                                    );
                                  } else {
                                    context.push('/reels-feed?id=$id');
                                  }
                                },
                              );
                            }),
                          ],
                          if (!_isLoading && !hasAnySuggestion)
                            Padding(
                              padding: const EdgeInsets.only(top: 24),
                              child: Center(
                                child: Text(
                                  'No suggestions found for "$query".',
                                  style: const TextStyle(
                                    fontFamily: 'Inter',
                                    fontSize: 13,
                                    color: AppColors.textSoft,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }
}

class _SuggestionHeader extends StatelessWidget {
  const _SuggestionHeader(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
      child: Text(
        label,
        style: const TextStyle(
          fontFamily: 'Poppins',
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: AppColors.textSoft,
        ),
      ),
    );
  }
}

class _SuggestionTile extends StatelessWidget {
  const _SuggestionTile({
    required this.leading,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  final Widget leading;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      leading: leading,
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontFamily: 'Poppins',
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          color: AppColors.text,
        ),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: 'Inter',
                fontSize: 11.5,
                color: AppColors.textSoft,
              ),
            )
          : null,
      trailing: const Icon(
        Icons.north_west_rounded,
        size: 16,
        color: AppColors.textSoft,
      ),
      onTap: onTap,
    );
  }
}
