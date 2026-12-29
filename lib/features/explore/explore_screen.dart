import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_pressable.dart';

enum _HotWindowTab {
  now('now', '今日热榜'),
  h24('24h', '24h 热议'),
  d7('7d', '7日精华');

  const _HotWindowTab(this.window, this.label);

  final String window;
  final String label;
}

/// X Explore & 37.9M-post Rust Tantivy Search screen:
/// - Instant [parseThreadJumpTarget] direct jump tile (`直达归档帖 #2513226 →`)
///   when pasting Hepan URLs, `/thread/xxx`, `tid=xxx`, or bare thread IDs
/// - Live `/api/search/suggest` autocomplete
/// - Filter pills (`全部 / 仅标题 / 仅正文 / 含图 / 最新 / 最热 / in:seen / in:bookmarks`)
/// - Empty-query 3-Tab Hotlist (`今日热榜 / 24h / 7日`)
class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key, this.initialQuery});

  final String? initialQuery;

  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _searchController;
  final FocusNode _searchFocusNode = FocusNode();
  late final TabController _hotTabController;

  Timer? _suggestDebounce;
  String _rawInput = '';
  String _submittedQuery = '';
  String _scope = 'all';
  String _sort = 'newest';
  bool _hasImages = false;
  bool _searching = false;
  String? _searchError;
  SearchResponse? _searchResult;
  List<SearchSuggestItem> _suggestions = const <SearchSuggestItem>[];

  @override
  void initState() {
    super.initState();
    _rawInput = (widget.initialQuery ?? '').trim();
    _searchController = TextEditingController(text: _rawInput);
    _hotTabController = TabController(
      length: _HotWindowTab.values.length,
      vsync: this,
    );
    if (_rawInput.isNotEmpty) {
      unawaited(_runSearch(_rawInput));
    }
  }

  @override
  void didUpdateWidget(covariant ExploreScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextQ = (widget.initialQuery ?? '').trim();
    if (nextQ.isNotEmpty && nextQ != (oldWidget.initialQuery ?? '').trim()) {
      _searchController.text = nextQ;
      _rawInput = nextQ;
      unawaited(_runSearch(nextQ));
    }
  }

  @override
  void dispose() {
    _suggestDebounce?.cancel();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _hotTabController.dispose();
    super.dispose();
  }

  void _onInputChanged(String value) {
    setState(() {
      _rawInput = value;
      if (value.trim().isEmpty) {
        _submittedQuery = '';
        _searchResult = null;
        _suggestions = const <SearchSuggestItem>[];
      }
    });
    _suggestDebounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.length < 2 || parseThreadJumpTarget(trimmed) != null) {
      setState(() => _suggestions = const <SearchSuggestItem>[]);
      return;
    }
    _suggestDebounce = Timer(const Duration(milliseconds: 220), () {
      unawaited(_fetchSuggestions(trimmed));
    });
  }

  Future<void> _fetchSuggestions(String query) async {
    final session = ref.read(authSessionProvider);
    if (!session.isAuthenticated) return;
    try {
      final list =
          await ref.read(fuckUestcClientProvider).searchSuggest(query);
      if (mounted && _rawInput.trim() == query) {
        setState(() => _suggestions = list.take(6).toList(growable: false));
      }
    } catch (_) {
      // Ignore transient autocomplete errors.
    }
  }

  void _onSubmitted(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    final jump = parseThreadJumpTarget(trimmed);
    if (jump != null) {
      context.push(jump.toAppRoute());
      return;
    }
    unawaited(_runSearch(trimmed));
  }

  Future<void> _runSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    setState(() {
      _submittedQuery = trimmed;
      _suggestions = const <SearchSuggestItem>[];
      _searching = true;
      _searchError = null;
    });

    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      final matched = DemoFixtures.feedCards
          .where(
            (c) =>
                c.subject.contains(trimmed) ||
                c.excerpt.contains(trimmed) ||
                c.author.contains(trimmed) ||
                c.forumName.contains(trimmed),
          )
          .map(
            (c) => SearchHit(
              threadId: c.threadId,
              forumId: c.forumId,
              forumName: c.forumName,
              subject: c.subject,
              snippet: c.excerpt,
              author: c.author,
              authorId: c.authorId,
              postedAt: c.latestPostAt,
              replyCount: c.replyCount,
            ),
          )
          .toList(growable: false);
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searchResult = SearchResponse(
          query: trimmed,
          scope: _scope,
          sort: _sort,
          totalEstimate: matched.length,
          totalIsExact: true,
          hits: matched,
        );
      });
      return;
    }

    if (!session.isAuthenticated) {
      setState(() {
        _searching = false;
        _searchError = '请先登录 FuckUESTC 账号以使用 3790 万帖全文检索。';
      });
      return;
    }

    try {
      final resp = await ref.read(fuckUestcClientProvider).search(
            query: trimmed,
            scope: _scope,
            sort: _sort,
            hasImages: _hasImages,
          );
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searchResult = resp;
        _searchError = null;
      });
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searchError = err.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searchError = '检索服务暂不可用，请稍后重试。';
      });
    }
  }

  void _appendOperator(String op) {
    final cur = _searchController.text.trim();
    if (cur.contains(op)) return;
    final next = cur.isEmpty ? '$op ' : '$cur $op';
    _searchController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _onInputChanged(next);
    if (cur.isNotEmpty) {
      unawaited(_runSearch(next));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final jumpTarget = parseThreadJumpTarget(_rawInput);

    ref.listen<int>(focusSearchSignalProvider, (_, __) {
      if (_searchFocusNode.canRequestFocus) {
        _searchFocusNode.requestFocus();
      }
    });

    return Column(
      children: <Widget>[
        // Sticky Search Header
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TextField(
                  key: const Key('x_explore_search_field'),
                  controller: _searchController,
                  focusNode: _searchFocusNode,
                  textInputAction: TextInputAction.search,
                  onChanged: _onInputChanged,
                  onSubmitted: _onSubmitted,
                  decoration: InputDecoration(
                    hintText: '搜索 3790 万帖或粘贴河畔链接 / tid…',
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 20,
                      color: palette.inkSecondary,
                    ),
                    suffixIcon: _rawInput.isNotEmpty
                        ? IconButton(
                            tooltip: '清空',
                            onPressed: () {
                              _searchController.clear();
                              _onInputChanged('');
                            },
                            icon: const Icon(Icons.close_rounded, size: 18),
                          )
                        : null,
                  ),
                ),

                // Instant Thread Jump Tile (直达归档帖 #2513226 →)
                if (jumpTarget != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Material(
                    key: const Key('x_explore_instant_jump_tile'),
                    color: palette.accentSoft,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => context.push(jumpTarget.toAppRoute()),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.bolt_rounded,
                              size: 20,
                              color: palette.accent,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    '直达归档帖 #${jumpTarget.threadId} →',
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                      color: palette.accent,
                                      fontFeatures: XTheme.tabularFigures,
                                    ),
                                  ),
                                  if (jumpTarget.floor != null ||
                                      jumpTarget.page != null ||
                                      jumpTarget.pid != null)
                                    Text(
                                      [
                                        if (jumpTarget.floor != null)
                                          '定位 #${jumpTarget.floor}楼',
                                        if (jumpTarget.page != null)
                                          '第 ${jumpTarget.page} 页',
                                        if (jumpTarget.pid != null)
                                          'PID ${jumpTarget.pid}',
                                      ].join(' · '),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: palette.inkSecondary,
                                        fontFeatures: XTheme.tabularFigures,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Icon(
                              Icons.arrow_forward_ios_rounded,
                              size: 14,
                              color: palette.accent,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],

                // Autocomplete Suggestions
                if (_suggestions.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      color: palette.surfaceElevated,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: palette.divider),
                    ),
                    child: Column(
                      children: <Widget>[
                        for (final sug in _suggestions)
                          ListTile(
                            dense: true,
                            leading: Icon(
                              sug.threadId != null
                                  ? Icons.article_outlined
                                  : Icons.search_rounded,
                              size: 18,
                              color: palette.inkSecondary,
                            ),
                            title: Text(
                              sug.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: sug.subtitle != null
                                ? Text(
                                    sug.subtitle!,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: palette.inkSecondary,
                                    ),
                                  )
                                : null,
                            onTap: () {
                              if (sug.threadId != null && sug.threadId! > 0) {
                                context.push('/thread/${sug.threadId}');
                              } else {
                                _searchController.text = sug.text;
                                _rawInput = sug.text;
                                unawaited(_runSearch(sug.text));
                              }
                            },
                          ),
                      ],
                    ),
                  ),
                ],

                // Filter Pills Row
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      _FilterPill(
                        label: '全部',
                        selected: _scope == 'all',
                        onTap: () {
                          setState(() => _scope = 'all');
                          if (_submittedQuery.isNotEmpty) {
                            unawaited(_runSearch(_submittedQuery));
                          }
                        },
                      ),
                      _FilterPill(
                        label: '仅标题',
                        selected: _scope == 'subject',
                        onTap: () {
                          setState(() => _scope = 'subject');
                          if (_submittedQuery.isNotEmpty) {
                            unawaited(_runSearch(_submittedQuery));
                          }
                        },
                      ),
                      _FilterPill(
                        label: '仅正文',
                        selected: _scope == 'content',
                        onTap: () {
                          setState(() => _scope = 'content');
                          if (_submittedQuery.isNotEmpty) {
                            unawaited(_runSearch(_submittedQuery));
                          }
                        },
                      ),
                      _FilterPill(
                        label: '含图',
                        selected: _hasImages,
                        onTap: () {
                          setState(() => _hasImages = !_hasImages);
                          if (_submittedQuery.isNotEmpty) {
                            unawaited(_runSearch(_submittedQuery));
                          }
                        },
                      ),
                      _FilterPill(
                        label: _sort == 'newest' ? '排序：最新' : '排序：相关度',
                        selected: _sort != 'newest',
                        onTap: () {
                          setState(
                            () => _sort =
                                _sort == 'newest' ? 'relevance' : 'newest',
                          );
                          if (_submittedQuery.isNotEmpty) {
                            unawaited(_runSearch(_submittedQuery));
                          }
                        },
                      ),
                      _FilterPill(
                        label: '我看过',
                        selected: _rawInput.contains('in:seen'),
                        onTap: () => _appendOperator('in:seen'),
                      ),
                      _FilterPill(
                        label: '我收藏',
                        selected: _rawInput.contains('in:bookmarks'),
                        onTap: () => _appendOperator('in:bookmarks'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        Divider(color: palette.divider, height: 1),

        // Body: Search Results OR Hotlist 3-Tab
        Expanded(
          child: _submittedQuery.isNotEmpty
              ? _buildSearchResults(context)
              : Column(
                  children: <Widget>[
                    TabBar(
                      controller: _hotTabController,
                      tabs: <Tab>[
                        for (final t in _HotWindowTab.values)
                          Tab(text: t.label),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        controller: _hotTabController,
                        children: <Widget>[
                          for (final t in _HotWindowTab.values)
                            _HotlistTabView(window: t.window),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildSearchResults(BuildContext context) {
    final palette = context.xPalette;
    if (_searching) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_searchError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(_searchError!, style: TextStyle(color: palette.inkSecondary)),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => _runSearch(_submittedQuery),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    final result = _searchResult;
    if (result == null || result.hits.isEmpty) {
      return Center(
        child: Text(
          '未找到与「$_submittedQuery」相关的归档帖',
          style: TextStyle(color: palette.inkSecondary),
        ),
      );
    }

    return ListView.builder(
      itemCount: result.hits.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Text(
              '约 ${result.totalEstimate ?? result.hits.length} 条命中 · Tantivy 全文引擎',
              style: TextStyle(
                fontSize: 12.5,
                color: palette.inkSecondary,
                fontFeatures: XTheme.tabularFigures,
              ),
            ),
          );
        }
        final hit = result.hits[index - 1];
        final timeStr = formatRelativeTime(hit.postedAt ?? hit.createdAt);
        return XHoverSurface(
          onTap: () {
            final q = hit.sourcePostId != null
                ? '?pid=${hit.sourcePostId}'
                : (hit.sequenceNo != null && hit.sequenceNo! > 1
                    ? '?floor=${hit.sequenceNo}'
                    : '');
            context.push('/thread/${hit.threadId}$q');
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      hit.author.isEmpty ? '匿名' : hit.author,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: palette.inkPrimary,
                      ),
                    ),
                    if (hit.forumName.isNotEmpty) ...<Widget>[
                      const SizedBox(width: 6),
                      Text(
                        hit.forumName,
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkSecondary,
                        ),
                      ),
                    ],
                    if (timeStr.isNotEmpty)
                      Text(
                        ' · $timeStr',
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkSecondary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                    const Spacer(),
                    if (hit.sequenceNo != null && hit.sequenceNo! > 1)
                      Text(
                        '#${hit.sequenceNo}楼',
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkTertiary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  hit.subject,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: palette.inkPrimary,
                    height: 1.35,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (hit.snippet.trim().isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    hit.snippet.trim(),
                    style: TextStyle(
                      fontSize: 13.5,
                      color: palette.inkSecondary,
                      height: 1.42,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
        selectedColor: palette.accentSoft,
        backgroundColor: palette.surfaceElevated,
        side: BorderSide(
          color: selected ? palette.accent : palette.divider,
        ),
        labelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: selected ? palette.accent : palette.inkSecondary,
        ),
        onSelected: (_) => onTap(),
      ),
    );
  }
}

class _HotlistTabView extends ConsumerWidget {
  const _HotlistTabView({required this.window});

  final String window;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final asyncHot = ref.watch(hotlistProvider(window));

    return asyncHot.when(
      data: (items) {
        if (items.isEmpty) {
          return Center(
            child: Text(
              '暂无热榜数据，请登录后刷新',
              style: TextStyle(color: palette.inkSecondary),
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(hotlistProvider(window)),
          child: ListView.builder(
            key: PageStorageKey<String>('explore_hot_$window'),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final rank = index + 1;
              return XHoverSurface(
                onTap: () => context.push('/thread/${item.threadId}'),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: palette.divider)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      SizedBox(
                        width: 28,
                        child: Text(
                          '$rank',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: rank <= 3
                                ? palette.accent
                                : palette.inkTertiary,
                            fontFeatures: XTheme.tabularFigures,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Text(
                                  item.forumName.isEmpty
                                      ? '清水河畔'
                                      : item.forumName,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.inkSecondary,
                                  ),
                                ),
                                if (item.author.isNotEmpty)
                                  Text(
                                    ' · ${item.author}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: palette.inkSecondary,
                                    ),
                                  ),
                                const Spacer(),
                                Text(
                                  '${item.replyCount} 回复',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.inkSecondary,
                                    fontFeatures: XTheme.tabularFigures,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              item.subject,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: palette.inkPrimary,
                                height: 1.35,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      error: (_, __) => Center(
        child: FilledButton(
          onPressed: () => ref.invalidate(hotlistProvider(window)),
          child: const Text('重新加载热榜'),
        ),
      ),
    );
  }
}
