import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';
import '../../shared/utils/time_format.dart';
import '../../shared/widgets/x_motion_widgets.dart';
import '../../shared/widgets/x_pressable.dart';
import '../../shared/widgets/x_toast.dart';

enum _HotWindowTab {
  now('now', '今日热榜'),
  h24('24h', '24h 热议'),
  d7('7d', '7日精华');

  const _HotWindowTab(this.window, this.label);

  final String window;
  final String label;
}

enum _TimeRangePreset {
  all('全部时间'),
  d7('近 7 天'),
  d30('近 30 天'),
  y1('近 1 年'),
  custom('自定义日期');

  const _TimeRangePreset(this.label);

  final String label;
}

const List<(String, String)> _kInlineSyntaxChips = <(String, String)>[
  ('@作者', '@'),
  ('OR', 'OR '),
  ('topic:', 'topic:'),
  ('in:title', 'in:title'),
  ('after:', 'after:'),
  ('with:images', 'with:images'),
  ('-排除词', '-'),
  ('in:seen', 'in:seen'),
  ('in:bookmarks', 'in:bookmarks'),
];

/// Local search history controller (persisted to app support dir outside tests).
final _localSearchHistoryProvider =
    StateNotifierProvider<_LocalSearchHistoryNotifier, List<String>>((ref) {
  return _LocalSearchHistoryNotifier();
});

class _LocalSearchHistoryNotifier extends StateNotifier<List<String>> {
  _LocalSearchHistoryNotifier() : super(const <String>[]) {
    unawaited(_hydrate());
  }

  static const int _maxEntries = 15;

  bool get _canPersist =>
      !kIsWeb && Platform.environment['FLUTTER_TEST'] != 'true';

  Future<File?> _historyFile() async {
    if (!_canPersist) return null;
    try {
      final dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
      return File(p.join(dir.path, 'search_history_v1.json'));
    } catch (_) {
      return null;
    }
  }

  Future<void> _hydrate() async {
    final file = await _historyFile();
    if (file == null || !await file.exists()) return;
    try {
      final raw = await file.readAsString();
      final list = jsonStringList(jsonDecode(raw));
      if (mounted && list.isNotEmpty) {
        state = list.take(_maxEntries).toList(growable: false);
      }
    } catch (_) {
      // Ignore corrupt local history file.
    }
  }

  Future<void> _persist(List<String> next) async {
    final file = await _historyFile();
    if (file == null) return;
    try {
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(next), flush: true);
      await tmp.rename(file.path);
    } catch (_) {
      // Best-effort persistence.
    }
  }

  void record(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final next = <String>[
      trimmed,
      ...state.where((q) => q != trimmed),
    ].take(_maxEntries).toList(growable: false);
    state = next;
    unawaited(_persist(next));
  }

  void remove(String query) {
    final next = state.where((q) => q != query).toList(growable: false);
    state = next;
    unawaited(_persist(next));
  }

  void clear() {
    state = const <String>[];
    unawaited(_persist(const <String>[]));
  }
}

/// X Explore & 37.9M-post Rust Tantivy Search screen:
/// - Legal backend `scope` (`all | title | body | author | forum`, BUG-3 fixed)
/// - Infinite scroll pagination (`offset` + `hasMore`)
/// - Inline syntax shortcut chips (`@作者`/`OR`/`topic:`/`in:title`/`after:`/`with:images`/`-排除词`/`in:seen`/`in:bookmarks`)
/// - Time range presets & custom start/end date pickers (`after` / `before`)
/// - Advanced filter sheet (forum / author / hasImages / hasAttachments / sort / groupBy)
/// - Saved searches CRUD (`/api/saved-searches/*`) + local search history + live autocomplete
/// - Instant Hepan URL / thread ID jump tile (`直达归档帖 #2513226 →`)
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
  final ScrollController _resultsScrollController = ScrollController();
  late final TabController _hotTabController;

  Timer? _suggestDebounce;
  String _rawInput = '';
  String _submittedQuery = '';
  bool _hasExecutedSearch = false;

  // Structured search filters (100% aligned with backend `search_pkg/executor.py`)
  String _scope = 'all'; // all | title | body | author | forum
  String _sort = 'newest'; // newest | relevance | hot | oldest
  String _groupBy = 'none'; // none | thread
  int? _forumId;
  String? _forumLabel;
  String _authorFilter = '';
  bool _hasImages = false;
  bool _hasAttachments = false;
  _TimeRangePreset _timePreset = _TimeRangePreset.all;
  String? _afterDate; // YYYY-MM-DD
  String? _beforeDate; // YYYY-MM-DD

  // Results & pagination state
  bool _searching = false;
  bool _loadingMore = false;
  String? _searchError;
  SearchResponse? _searchMeta;
  List<SearchHit> _hits = const <SearchHit>[];
  bool _hasMore = false;

  // Autocomplete & Saved Searches
  List<SearchSuggestItem> _suggestions = const <SearchSuggestItem>[];
  List<SavedSearchItem> _savedSearches = const <SavedSearchItem>[];
  bool _loadingSavedSearches = false;

  late final Map<int, bool Function()> _branchBackHandlers;
  late final bool Function() _branchBackHandler = _handleBranchBack;

  bool _handleBranchBack() {
    if (!_hasExecutedSearch &&
        !_searching &&
        _rawInput.trim().isEmpty &&
        !_hasStructuredFilters &&
        _authorIdFilter == null &&
        _threadIdFilter == null) {
      return false;
    }
    _resetAllSearch();
    return true;
  }

  @override
  void initState() {
    super.initState();
    _branchBackHandlers = ref.read(mobileBranchBackHandlersProvider);
    _branchBackHandlers[1] = _branchBackHandler;
    _rawInput = (widget.initialQuery ?? '').trim();
    _searchController = TextEditingController(text: _rawInput);
    _hotTabController = TabController(
      length: _HotWindowTab.values.length,
      vsync: this,
    );
    _resultsScrollController.addListener(_onResultsScroll);
    unawaited(_loadSavedSearches());
    if (_rawInput.isNotEmpty) {
      unawaited(_runSearch(_rawInput, reset: true));
    }
  }

  @override
  void didUpdateWidget(covariant ExploreScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextQ = (widget.initialQuery ?? '').trim();
    if (nextQ.isNotEmpty && nextQ != (oldWidget.initialQuery ?? '').trim()) {
      _searchController.text = nextQ;
      _rawInput = nextQ;
      unawaited(_runSearch(nextQ, reset: true));
    }
  }

  @override
  void dispose() {
    if (identical(_branchBackHandlers[1], _branchBackHandler)) {
      _branchBackHandlers.remove(1);
    }
    _suggestDebounce?.cancel();
    _resultsScrollController
      ..removeListener(_onResultsScroll)
      ..dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    _hotTabController.dispose();
    super.dispose();
  }

  bool get _hasStructuredFilters =>
      _forumId != null ||
      _authorFilter.trim().isNotEmpty ||
      _hasImages ||
      _hasAttachments ||
      _afterDate != null ||
      _beforeDate != null ||
      _scope != 'all' ||
      _sort != 'newest' ||
      _groupBy != 'none';

  int get _advancedFilterCount {
    var n = 0;
    if (_forumId != null) n++;
    if (_authorFilter.trim().isNotEmpty) n++;
    if (_hasImages) n++;
    if (_hasAttachments) n++;
    if (_afterDate != null || _beforeDate != null) n++;
    if (_sort != 'newest') n++;
    if (_groupBy != 'none') n++;
    if (_scope == 'author' || _scope == 'forum') n++;
    return n;
  }

  void _onResultsScroll() {
    if (_loadingMore || !_hasMore || _searching) return;
    if (!_resultsScrollController.hasClients) return;
    final pos = _resultsScrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 360) {
      unawaited(_runSearch(_submittedQuery, reset: false));
    }
  }

  Future<void> _loadSavedSearches() async {
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      if (mounted) {
        setState(() {
          _savedSearches = const <SavedSearchItem>[
            SavedSearchItem(
              id: 1,
              canonicalKey: 'demo_offer',
              name: '秋招薪资面经',
              query: '秋招 薪资',
              scope: 'title',
            ),
            SavedSearchItem(
              id: 2,
              canonicalKey: 'demo_food',
              name: '银桦美食附图',
              query: '银桦',
              hasImages: true,
            ),
          ];
        });
      }
      return;
    }
    if (!session.isAuthenticated) return;
    setState(() => _loadingSavedSearches = true);
    try {
      final list =
          await ref.read(fuckUestcClientProvider).fetchSavedSearches();
      if (mounted) {
        setState(() {
          _savedSearches = list;
          _loadingSavedSearches = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingSavedSearches = false);
    }
  }

  void _onInputChanged(String value) {
    setState(() {
      _rawInput = value;
      if (value.trim().isEmpty && !_hasStructuredFilters) {
        _submittedQuery = '';
        _hasExecutedSearch = false;
        _searchMeta = null;
        _hits = const <SearchHit>[];
        _hasMore = false;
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
          await ref.read(fuckUestcClientProvider).fetchSearchSuggest(query);
      if (mounted && _rawInput.trim() == query) {
        setState(() => _suggestions = list.take(6).toList(growable: false));
      }
    } catch (_) {
      // Ignore transient autocomplete errors.
    }
  }

  void _onSubmitted(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty && !_hasStructuredFilters) return;
    final jump = parseThreadJumpTarget(trimmed);
    if (jump != null) {
      context.push(jump.toAppRoute());
      return;
    }
    unawaited(_runSearch(trimmed, reset: true));
  }

  int _searchSeq = 0;
  int? _authorIdFilter;
  int? _threadIdFilter;

  Future<void> _runSearch(String query, {required bool reset}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty &&
        !_hasStructuredFilters &&
        _authorIdFilter == null &&
        _threadIdFilter == null) {
      return;
    }

    if (reset) {
      if (trimmed.isNotEmpty) {
        ref.read(_localSearchHistoryProvider.notifier).record(trimmed);
      }
      setState(() {
        _submittedQuery = trimmed;
        _hasExecutedSearch = true;
        _suggestions = const <SearchSuggestItem>[];
        _searching = true;
        _loadingMore = false;
        _searchError = null;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() => _loadingMore = true);
    }

    final reqSeq = ++_searchSeq;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      final matched = DemoFixtures.feedCards
          .where((c) {
            if (_forumId != null && c.forumId != _forumId) return false;
            if (_threadIdFilter != null && c.threadId != _threadIdFilter) {
              return false;
            }
            if (_authorIdFilter != null && c.authorId != _authorIdFilter) {
              return false;
            }
            if (_hasImages && c.images.isEmpty) return false;
            if (_authorFilter.trim().isNotEmpty &&
                !c.author.contains(_authorFilter.trim())) {
              return false;
            }
            if (trimmed.isEmpty) return true;
            return c.subject.contains(trimmed) ||
                c.excerpt.contains(trimmed) ||
                c.author.contains(trimmed) ||
                c.forumName.contains(trimmed);
          })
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
              hasImages: c.images.isNotEmpty,
            ),
          )
          .toList(growable: false);
      if (!mounted || _searchSeq != reqSeq) return;
      setState(() {
        _searching = false;
        _loadingMore = false;
        _hits = matched;
        _hasMore = false;
        _searchMeta = SearchResponse(
          query: trimmed,
          scope: _scope,
          sort: _sort,
          groupBy: _groupBy,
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
        _loadingMore = false;
        _searchError = '请先登录清水河畔账号以使用 3790 万帖全文检索。';
      });
      return;
    }

    try {
      final resp = await ref.read(fuckUestcClientProvider).search(
            query: trimmed,
            scope: _scope,
            author: _authorFilter.trim().isEmpty ? null : _authorFilter.trim(),
            authorId: _authorIdFilter,
            forumId: _forumId,
            threadId: _threadIdFilter,
            after: _afterDate,
            before: _beforeDate,
            hasImages: _hasImages,
            hasAttachments: _hasAttachments,
            sort: _sort,
            groupBy: _groupBy,
            offset: reset ? 0 : _hits.length,
          );
      if (!mounted || _searchSeq != reqSeq) return;
      setState(() {
        _searching = false;
        _loadingMore = false;
        _searchMeta = resp;
        _hits = reset ? resp.hits : <SearchHit>[..._hits, ...resp.hits];
        _hasMore = resp.hasMore && resp.hits.isNotEmpty;
        _searchError = null;
      });
    } on FuckUestcApiException catch (err) {
      if (!mounted || _searchSeq != reqSeq) return;
      setState(() {
        _searching = false;
        _loadingMore = false;
        if (reset) _searchError = err.message;
      });
    } catch (_) {
      if (!mounted || _searchSeq != reqSeq) return;
      setState(() {
        _searching = false;
        _loadingMore = false;
        if (reset) _searchError = '检索服务暂不可用，请稍后重试。';
      });
    }
  }

  void _insertSyntaxChip(String token) {
    final cur = _searchController.text;
    // Toggle standalone operators like in:seen / in:bookmarks / with:images / in:title
    final isToggleOp = token == 'in:seen' ||
        token == 'in:bookmarks' ||
        token == 'with:images' ||
        token == 'in:title';
    if (isToggleOp && cur.contains(token)) {
      final cleaned = cur.replaceAll(token, '').replaceAll(RegExp(r'\s+'), ' ').trim();
      _searchController.value = TextEditingValue(
        text: cleaned,
        selection: TextSelection.collapsed(offset: cleaned.length),
      );
      _onInputChanged(cleaned);
      if (_hasExecutedSearch) {
        unawaited(_runSearch(cleaned, reset: true));
      }
      return;
    }

    final needsSpace = cur.isNotEmpty && !cur.endsWith(' ');
    final next = '${needsSpace ? '$cur ' : cur}$token';
    _searchController.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _onInputChanged(next);
    _searchFocusNode.requestFocus();
    if (isToggleOp && cur.trim().isNotEmpty) {
      unawaited(_runSearch(next, reset: true));
    }
  }

  static String _formatYmd(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  void _applyTimePreset(_TimeRangePreset preset) {
    final now = DateTime.now();
    String? after;
    String? before;
    switch (preset) {
      case _TimeRangePreset.all:
        after = null;
        before = null;
      case _TimeRangePreset.d7:
        after = _formatYmd(now.subtract(const Duration(days: 7)));
      case _TimeRangePreset.d30:
        after = _formatYmd(now.subtract(const Duration(days: 30)));
      case _TimeRangePreset.y1:
        after = _formatYmd(now.subtract(const Duration(days: 365)));
      case _TimeRangePreset.custom:
        after = _afterDate;
        before = _beforeDate;
    }
    setState(() {
      _timePreset = preset;
      _afterDate = after;
      _beforeDate = before;
    });
    if (preset == _TimeRangePreset.custom) {
      unawaited(_openAdvancedFilterSheet());
      return;
    }
    if (_hasExecutedSearch || _rawInput.trim().isNotEmpty) {
      unawaited(_runSearch(_rawInput, reset: true));
    }
  }

  Future<void> _openAdvancedFilterSheet() async {
    final forums = ref.read(forumsDirectoryProvider).valueOrNull ??
        const <ForumItem>[];
    final authorCtrl = TextEditingController(text: _authorFilter);
    var draftScope = _scope;
    var draftSort = _sort;
    var draftGroupBy = _groupBy;
    var draftForumId = _forumId;
    var draftForumLabel = _forumLabel;
    var draftHasImages = _hasImages;
    var draftHasAttachments = _hasAttachments;
    var draftPreset = _timePreset;
    var draftAfter = _afterDate;
    var draftBefore = _beforeDate;

    final applied = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final palette = ctx.xPalette;

            Future<void> pickDate({required bool isAfter}) async {
              final now = DateTime.now();
              final initial = DateTime.tryParse(
                    (isAfter ? draftAfter : draftBefore) ?? '',
                  ) ??
                  now;
              final picked = await showDatePicker(
                context: ctx,
                initialDate: initial.isAfter(now) ? now : initial,
                firstDate: DateTime(2005),
                lastDate: now,
              );
              if (picked == null) return;
              setSheetState(() {
                draftPreset = _TimeRangePreset.custom;
                if (isAfter) {
                  draftAfter = _formatYmd(picked);
                } else {
                  draftBefore = _formatYmd(picked);
                }
              });
            }

            return Align(
              alignment: Alignment.bottomCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 640,
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.88,
                ),
                child: Material(
                  color: palette.surface,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(22)),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                        child: Row(
                          children: <Widget>[
                            Text(
                              '高级搜索筛选',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: palette.inkPrimary,
                              ),
                            ),
                            const Spacer(),
                            TextButton(
                              onPressed: () {
                                authorCtrl.clear();
                                setSheetState(() {
                                  draftScope = 'all';
                                  draftSort = 'newest';
                                  draftGroupBy = 'none';
                                  draftForumId = null;
                                  draftForumLabel = null;
                                  draftHasImages = false;
                                  draftHasAttachments = false;
                                  draftPreset = _TimeRangePreset.all;
                                  draftAfter = null;
                                  draftBefore = null;
                                });
                              },
                              child: const Text('重置'),
                            ),
                            IconButton(
                              onPressed: () => Navigator.of(ctx).pop(false),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ],
                        ),
                      ),
                      Divider(color: palette.divider, height: 1),
                      Flexible(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const _SheetLabel('匹配范围'),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: <Widget>[
                                  for (final item in const <(String, String)>[
                                    ('all', '全部'),
                                    ('title', '仅标题'),
                                    ('body', '仅正文'),
                                    ('author', '仅作者'),
                                    ('forum', '仅版面'),
                                  ])
                                    _FilterPill(
                                      label: item.$2,
                                      selected: draftScope == item.$1,
                                      onTap: () => setSheetState(
                                        () => draftScope = item.$1,
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 18),
                              const _SheetLabel('排序与聚合'),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: <Widget>[
                                  for (final item in const <(String, String)>[
                                    ('newest', '最新'),
                                    ('relevance', '相关度'),
                                    ('hot', '最热'),
                                    ('oldest', '最早'),
                                  ])
                                    _FilterPill(
                                      label: item.$2,
                                      selected: draftSort == item.$1,
                                      onTap: () => setSheetState(
                                        () => draftSort = item.$1,
                                      ),
                                    ),
                                  _FilterPill(
                                    label: '按主题聚合',
                                    selected: draftGroupBy == 'thread',
                                    onTap: () => setSheetState(
                                      () => draftGroupBy =
                                          draftGroupBy == 'thread'
                                              ? 'none'
                                              : 'thread',
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 18),
                              const _SheetLabel('媒体与附件'),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                children: <Widget>[
                                  _FilterPill(
                                    label: '仅含图片',
                                    selected: draftHasImages,
                                    onTap: () => setSheetState(
                                      () => draftHasImages = !draftHasImages,
                                    ),
                                  ),
                                  _FilterPill(
                                    label: '仅含附件',
                                    selected: draftHasAttachments,
                                    onTap: () => setSheetState(
                                      () => draftHasAttachments =
                                          !draftHasAttachments,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 18),
                              const _SheetLabel('按作者限定'),
                              const SizedBox(height: 8),
                              TextField(
                                controller: authorCtrl,
                                decoration: const InputDecoration(
                                  hintText: '输入河畔用户名（精确匹配）…',
                                  prefixIcon: Icon(
                                    Icons.person_outline_rounded,
                                    size: 18,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 18),
                              const _SheetLabel('限定版面'),
                              const SizedBox(height: 8),
                              DropdownButtonFormField<int?>(
                                value: forums.any((f) => f.forumId == draftForumId)
                                    ? draftForumId
                                    : null,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  prefixIcon: Icon(
                                    Icons.grid_view_outlined,
                                    size: 18,
                                  ),
                                ),
                                items: <DropdownMenuItem<int?>>[
                                  const DropdownMenuItem<int?>(
                                    child: Text('全部版面'),
                                  ),
                                  for (final f in forums)
                                    DropdownMenuItem<int?>(
                                      value: f.forumId,
                                      child: Text(
                                        f.forumName,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                ],
                                onChanged: (val) {
                                  setSheetState(() {
                                    draftForumId = val;
                                    draftForumLabel = val == null
                                        ? null
                                        : forums
                                            .where((f) => f.forumId == val)
                                            .firstOrNull
                                            ?.forumName;
                                  });
                                },
                              ),
                              const SizedBox(height: 18),
                              const _SheetLabel('时间范围'),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: <Widget>[
                                  for (final p in _TimeRangePreset.values)
                                    if (p != _TimeRangePreset.custom)
                                      _FilterPill(
                                        label: p.label,
                                        selected: draftPreset == p,
                                        onTap: () {
                                          final now = DateTime.now();
                                          setSheetState(() {
                                            draftPreset = p;
                                            draftBefore = null;
                                            draftAfter = switch (p) {
                                              _TimeRangePreset.all => null,
                                              _TimeRangePreset.d7 => _formatYmd(
                                                  now.subtract(
                                                    const Duration(days: 7),
                                                  ),
                                                ),
                                              _TimeRangePreset.d30 =>
                                                _formatYmd(
                                                  now.subtract(
                                                    const Duration(days: 30),
                                                  ),
                                                ),
                                              _TimeRangePreset.y1 => _formatYmd(
                                                  now.subtract(
                                                    const Duration(days: 365),
                                                  ),
                                                ),
                                              _TimeRangePreset.custom =>
                                                draftAfter,
                                            };
                                          });
                                        },
                                      ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () => pickDate(isAfter: true),
                                      icon: const Icon(
                                        Icons.calendar_today_rounded,
                                        size: 16,
                                      ),
                                      label: Text(
                                        draftAfter ?? '起始日期',
                                        style: const TextStyle(
                                          fontFeatures: XTheme.tabularFigures,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const Padding(
                                    padding: EdgeInsets.symmetric(horizontal: 8),
                                    child: Text('至'),
                                  ),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: () => pickDate(isAfter: false),
                                      icon: const Icon(
                                        Icons.event_rounded,
                                        size: 16,
                                      ),
                                      label: Text(
                                        draftBefore ?? '截止日期',
                                        style: const TextStyle(
                                          fontFeatures: XTheme.tabularFigures,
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
                      Divider(color: palette.divider, height: 1),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => Navigator.of(ctx).pop(false),
                                child: const Text('取消'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              flex: 2,
                              child: FilledButton(
                                onPressed: () => Navigator.of(ctx).pop(true),
                                child: const Text('应用并搜索'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    final nextAuthor = authorCtrl.text.trim();
    authorCtrl.dispose();
    if (applied == true && mounted) {
      setState(() {
        _scope = draftScope;
        _sort = draftSort;
        _groupBy = draftGroupBy;
        _forumId = draftForumId;
        _forumLabel = draftForumLabel;
        _authorFilter = nextAuthor;
        _hasImages = draftHasImages;
        _hasAttachments = draftHasAttachments;
        _timePreset = draftPreset;
        _afterDate = draftAfter;
        _beforeDate = draftBefore;
      });
      if (_rawInput.trim().isNotEmpty || _hasStructuredFilters) {
        unawaited(_runSearch(_rawInput, reset: true));
      }
    }
  }

  Future<void> _saveCurrentSearch() async {
    final defaultName = _submittedQuery.isNotEmpty
        ? _submittedQuery
        : (_forumLabel ?? (_authorFilter.isNotEmpty ? '@$_authorFilter' : '自定义搜索'));
    final nameCtrl = TextEditingController(text: defaultName);
    final confirmed = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('保存搜索条件'),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '为这条常用搜索起个名字…'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(nameCtrl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    if (confirmed == null || !mounted) return;

    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      setState(() {
        _savedSearches = <SavedSearchItem>[
          SavedSearchItem(
            id: DateTime.now().millisecondsSinceEpoch,
            canonicalKey: 'demo_${DateTime.now().millisecondsSinceEpoch}',
            name: confirmed.isEmpty ? defaultName : confirmed,
            query: _submittedQuery,
            scope: _scope,
            sort: _sort,
            forumId: _forumId,
            forumLabel: _forumLabel,
            author: _authorFilter.isEmpty ? null : _authorFilter,
            after: _afterDate,
            before: _beforeDate,
            hasImages: _hasImages,
            hasAttachments: _hasAttachments,
          ),
          ..._savedSearches,
        ];
      });
      ref.read(xToastProvider.notifier).show(
            '已保存搜索条件（演示）',
            kind: XToastKind.success,
          );
      return;
    }

    try {
      final updated = await ref.read(fuckUestcClientProvider).saveSearch(
            query: _submittedQuery,
            name: confirmed.isEmpty ? defaultName : confirmed,
            scope: _scope,
            sort: _sort,
            forumId: _forumId,
            forumLabel: _forumLabel,
            author: _authorFilter.isEmpty ? null : _authorFilter,
            after: _afterDate,
            before: _beforeDate,
            hasImages: _hasImages,
            hasAttachments: _hasAttachments,
          );
      if (mounted) {
        setState(() => _savedSearches = updated);
        ref.read(xToastProvider.notifier).show(
              '已保存到常用搜索',
              kind: XToastKind.success,
            );
      }
    } on FuckUestcApiException catch (err) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              err.message,
              kind: XToastKind.error,
            );
      }
    } catch (_) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '保存搜索失败，请稍后重试',
              kind: XToastKind.error,
            );
      }
    }
  }

  Future<void> _deleteSavedSearch(SavedSearchItem item) async {
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      setState(() {
        _savedSearches = _savedSearches
            .where((s) => s.canonicalKey != item.canonicalKey)
            .toList(growable: false);
      });
      return;
    }
    try {
      final updated = await ref.read(fuckUestcClientProvider).deleteSavedSearch(
            id: item.id,
            canonicalKey: item.canonicalKey,
          );
      if (mounted) {
        setState(() => _savedSearches = updated);
        ref.read(xToastProvider.notifier).show('已删除保存的搜索');
      }
    } catch (_) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '删除失败，请稍后重试',
              kind: XToastKind.error,
            );
      }
    }
  }

  void _applySavedSearch(SavedSearchItem item) {
    _searchController.text = item.query;
    setState(() {
      _rawInput = item.query;
      _scope = FuckUestcClient.normalizeSearchScope(item.scope);
      _sort = item.sort;
      _groupBy = 'none';
      _forumId = item.forumId;
      _forumLabel = item.forumLabel;
      _authorFilter = item.author ?? '';
      _authorIdFilter = item.authorId;
      _threadIdFilter = item.threadId;
      _afterDate = item.after;
      _beforeDate = item.before;
      _timePreset = (item.after != null || item.before != null)
          ? _TimeRangePreset.custom
          : _TimeRangePreset.all;
      _hasImages = item.hasImages;
      _hasAttachments = item.hasAttachments;
    });
    unawaited(_runSearch(item.query, reset: true));
  }

  void _resetAllSearch() {
    _suggestDebounce?.cancel();
    _searchSeq++;
    _searchController.clear();
    setState(() {
      _rawInput = '';
      _submittedQuery = '';
      _hasExecutedSearch = false;
      _searching = false;
      _loadingMore = false;
      _scope = 'all';
      _sort = 'newest';
      _groupBy = 'none';
      _forumId = null;
      _forumLabel = null;
      _authorFilter = '';
      _authorIdFilter = null;
      _threadIdFilter = null;
      _hasImages = false;
      _hasAttachments = false;
      _timePreset = _TimeRangePreset.all;
      _afterDate = null;
      _beforeDate = null;
      _searchMeta = null;
      _hits = const <SearchHit>[];
      _hasMore = false;
      _suggestions = const <SearchSuggestItem>[];
      _searchError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final jumpTarget = parseThreadJumpTarget(_rawInput);
    final history = ref.watch(_localSearchHistoryProvider);
    final advCount = _advancedFilterCount;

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
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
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
                          suffixIcon: (_rawInput.isNotEmpty || _hasExecutedSearch)
                              ? IconButton(
                                  tooltip: '清空',
                                  onPressed: _resetAllSearch,
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                  ),
                                )
                              : null,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      key: const Key('x_explore_advanced_filter_btn'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: _openAdvancedFilterSheet,
                      child: Container(
                        height: 44,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: advCount > 0
                              ? palette.accentSoft
                              : palette.surfaceElevated,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: advCount > 0
                                ? palette.accent
                                : palette.divider,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.tune_rounded,
                              size: 18,
                              color: advCount > 0
                                  ? palette.accent
                                  : palette.inkSecondary,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              advCount > 0 ? '筛选·$advCount' : '高级筛选',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: advCount > 0
                                    ? palette.accent
                                    : palette.inkPrimary,
                                fontFeatures: XTheme.tabularFigures,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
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

                // Live Autocomplete Suggestions (forums / authors / queries)
                if (_suggestions.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Material(
                    color: palette.surfaceElevated,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: palette.divider),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: <Widget>[
                        for (final sug in _suggestions)
                          ListTile(
                            dense: true,
                            leading: Icon(
                              switch (sug.kind) {
                                'forum' => Icons.grid_view_rounded,
                                'author' => Icons.person_outline_rounded,
                                _ => sug.threadId != null
                                    ? Icons.article_outlined
                                    : Icons.search_rounded,
                              },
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
                              } else if (sug.kind == 'forum' &&
                                  sug.forumId != null) {
                                setState(() {
                                  _forumId = sug.forumId;
                                  _forumLabel = sug.text;
                                  _suggestions = const <SearchSuggestItem>[];
                                });
                                _searchController.clear();
                                _rawInput = '';
                                unawaited(_runSearch('', reset: true));
                              } else if (sug.kind == 'author') {
                                setState(() {
                                  _authorFilter = sug.text;
                                  _suggestions = const <SearchSuggestItem>[];
                                });
                                _searchController.clear();
                                _rawInput = '';
                                unawaited(_runSearch('', reset: true));
                              } else {
                                _searchController.text = sug.text;
                                _rawInput = sug.text;
                                unawaited(_runSearch(sug.text, reset: true));
                              }
                            },
                          ),
                      ],
                    ),
                  ),
                ],

                // Primary Filter Pills Row (BUG-3 fixed: title / body!)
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
                          if (_hasExecutedSearch) {
                            unawaited(_runSearch(_submittedQuery, reset: true));
                          }
                        },
                      ),
                      _FilterPill(
                        label: '仅标题',
                        selected: _scope == 'title',
                        onTap: () {
                          setState(() => _scope = 'title');
                          if (_hasExecutedSearch) {
                            unawaited(_runSearch(_submittedQuery, reset: true));
                          }
                        },
                      ),
                      _FilterPill(
                        label: '仅正文',
                        selected: _scope == 'body',
                        onTap: () {
                          setState(() => _scope = 'body');
                          if (_hasExecutedSearch) {
                            unawaited(_runSearch(_submittedQuery, reset: true));
                          }
                        },
                      ),
                      _FilterPill(
                        label: '仅含图',
                        selected: _hasImages,
                        onTap: () {
                          setState(() => _hasImages = !_hasImages);
                          if (_hasExecutedSearch) {
                            unawaited(_runSearch(_submittedQuery, reset: true));
                          }
                        },
                      ),
                      _FilterPill(
                        label: '含附件',
                        selected: _hasAttachments,
                        onTap: () {
                          setState(() => _hasAttachments = !_hasAttachments);
                          if (_hasExecutedSearch) {
                            unawaited(_runSearch(_submittedQuery, reset: true));
                          }
                        },
                      ),
                      _FilterPill(
                        label: switch (_sort) {
                          'relevance' => '排序：相关度',
                          'hot' => '排序：最热',
                          'oldest' => '排序：最早',
                          _ => '排序：最新',
                        },
                        selected: _sort != 'newest',
                        onTap: () {
                          final nextSort = switch (_sort) {
                            'newest' => 'relevance',
                            'relevance' => 'hot',
                            'hot' => 'oldest',
                            _ => 'newest',
                          };
                          setState(() => _sort = nextSort);
                          if (_hasExecutedSearch) {
                            unawaited(_runSearch(_submittedQuery, reset: true));
                          }
                        },
                      ),
                      for (final preset in _TimeRangePreset.values)
                        if (preset != _TimeRangePreset.all)
                          _FilterPill(
                            label: preset == _TimeRangePreset.custom &&
                                    (_afterDate != null || _beforeDate != null)
                                ? '${_afterDate ?? '..'}~${_beforeDate ?? '..'}'
                                : preset.label,
                            selected: _timePreset == preset,
                            onTap: () => _applyTimePreset(
                              _timePreset == preset
                                  ? _TimeRangePreset.all
                                  : preset,
                            ),
                          ),
                    ],
                  ),
                ),

                // Inline Search Syntax Shortcut Chips
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      Text(
                        '语法：',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: palette.inkTertiary,
                        ),
                      ),
                      for (final chip in _kInlineSyntaxChips)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => _insertSyntaxChip(chip.$2),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: _rawInput.contains(chip.$2.trim()) &&
                                        chip.$2.trim().length > 2
                                    ? palette.accentSoft
                                    : palette.surfaceElevated,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: _rawInput.contains(chip.$2.trim()) &&
                                          chip.$2.trim().length > 2
                                      ? palette.accent
                                      : palette.divider,
                                ),
                              ),
                              child: Text(
                                chip.$1,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: _rawInput.contains(chip.$2.trim()) &&
                                          chip.$2.trim().length > 2
                                      ? palette.accent
                                      : palette.inkSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        Divider(color: palette.divider, height: 1),

        // Body: Search Results OR (Saved Searches + History + Hotlist 3-Tab)
        Expanded(
          child: _hasExecutedSearch
              ? _buildSearchResults(context)
              : Column(
                  children: <Widget>[
                    if (_savedSearches.isNotEmpty ||
                        history.isNotEmpty ||
                        _loadingSavedSearches)
                      _buildSavedAndHistoryStrip(palette, history),
                    TabBar(
                      controller: _hotTabController,
                      tabs: <Tab>[
                        for (final t in _HotWindowTab.values)
                          Tab(text: t.label),
                      ],
                    ),
                    Expanded(
                      child: XAnimatedTabView(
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

  Widget _buildSavedAndHistoryStrip(XPalette palette, List<String> history) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.divider)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (_savedSearches.isNotEmpty) ...<Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.bookmark_added_outlined,
                  size: 14,
                  color: palette.accent,
                ),
                const SizedBox(width: 6),
                Text(
                  '已保存搜索',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: palette.inkSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  for (final item in _savedSearches)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text(item.name),
                        visualDensity: VisualDensity.compact,
                        backgroundColor: palette.accentSoft.withValues(
                          alpha: 0.45,
                        ),
                        side: BorderSide(
                          color: palette.accent.withValues(alpha: 0.4),
                        ),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: palette.accent,
                        ),
                        onPressed: () => _applySavedSearch(item),
                        deleteIcon: Icon(
                          Icons.close_rounded,
                          size: 14,
                          color: palette.accent,
                        ),
                        onDeleted: () => _deleteSavedSearch(item),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (history.isNotEmpty) ...<Widget>[
            if (_savedSearches.isNotEmpty) const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Icon(
                  Icons.history_rounded,
                  size: 14,
                  color: palette.inkSecondary,
                ),
                const SizedBox(width: 6),
                Text(
                  '最近搜索',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: palette.inkSecondary,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () =>
                      ref.read(_localSearchHistoryProvider.notifier).clear(),
                  child: Text(
                    '清空',
                    style: TextStyle(fontSize: 12, color: palette.inkTertiary),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  for (final q in history)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: InputChip(
                        label: Text(q),
                        visualDensity: VisualDensity.compact,
                        backgroundColor: palette.surfaceElevated,
                        side: BorderSide(color: palette.divider),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          color: palette.inkPrimary,
                        ),
                        onPressed: () {
                          _searchController.text = q;
                          _rawInput = q;
                          unawaited(_runSearch(q, reset: true));
                        },
                        deleteIcon: Icon(
                          Icons.close_rounded,
                          size: 13,
                          color: palette.inkSecondary,
                        ),
                        onDeleted: () => ref
                            .read(_localSearchHistoryProvider.notifier)
                            .remove(q),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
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
                onPressed: () => _runSearch(_submittedQuery, reset: true),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }

    final result = _searchMeta;
    if (result == null || _hits.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                _submittedQuery.isEmpty
                    ? '当前筛选条件下没有找到归档帖'
                    : '未找到与「$_submittedQuery」相关的归档帖',
                style: TextStyle(color: palette.inkSecondary),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _resetAllSearch,
                child: const Text('清空筛选返回热榜'),
              ),
            ],
          ),
        ),
      );
    }

    final activeFilterSummaries = <String>[
      if (_forumLabel != null) '版面：$_forumLabel',
      if (_authorFilter.isNotEmpty) '作者：@$_authorFilter',
      if (_afterDate != null || _beforeDate != null)
        '日期：${_afterDate ?? '..'}~${_beforeDate ?? '..'}',
      if (_groupBy == 'thread') '按主题聚合',
    ];

    return ListView.builder(
      controller: _resultsScrollController,
      itemCount: _hits.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: palette.divider)),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${result.totalIsExact ? '' : '约 '}${result.totalEstimate ?? _hits.length} 条命中 · Tantivy 全文引擎',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.inkSecondary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                      if (activeFilterSummaries.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            activeFilterSummaries.join(' · '),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: palette.accent,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: _saveCurrentSearch,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  icon: const Icon(Icons.bookmark_add_outlined, size: 16),
                  label: const Text('保存搜索', style: TextStyle(fontSize: 12.5)),
                ),
              ],
            ),
          );
        }

        if (index == _hits.length + 1) {
          if (_loadingMore) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          }
          if (!_hasMore) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 18),
              child: Center(
                child: Text(
                  '已展示全部 ${_hits.length} 条结果',
                  style: TextStyle(
                    fontSize: 12,
                    color: palette.inkTertiary,
                    fontFeatures: XTheme.tabularFigures,
                  ),
                ),
              ),
            );
          }
          return const SizedBox(height: 24);
        }

        final hit = _hits[index - 1];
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
                    if (hit.hasImages)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Icon(
                          Icons.image_outlined,
                          size: 14,
                          color: palette.inkTertiary,
                        ),
                      ),
                    if (hit.hasAttachments)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Icon(
                          Icons.attach_file_rounded,
                          size: 14,
                          color: palette.inkTertiary,
                        ),
                      ),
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

class _SheetLabel extends StatelessWidget {
  const _SheetLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Text(
      text,
      style: TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w700,
        color: palette.inkPrimary,
      ),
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
      loading: () =>
          const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      error: (_, __) => Center(
        child: FilledButton(
          onPressed: () => ref.invalidate(hotlistProvider(window)),
          child: const Text('重试加载热榜'),
        ),
      ),
    );
  }
}
