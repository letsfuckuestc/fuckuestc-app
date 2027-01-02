import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/widgets/x_toast.dart';
import 'widgets/explore_filter_sheet.dart';
import 'widgets/explore_hot_and_history.dart';
import 'widgets/explore_models_and_history.dart';
import 'widgets/explore_search_header.dart';
import 'widgets/explore_search_results.dart';

/// X Explore & 37.9M-post Rust Tantivy Search screen:
/// - Legal backend `scope` (`all | title | body | author | forum`, BUG-3 fixed)
/// - Infinite scroll pagination (`offset` + `hasMore`)
/// - Inline syntax shortcut chips (`@作者`/`OR`/`topic:`/`in:title`/`after:`/`with:images`/`-排除词`/`in:seen`/`in:bookmarks`)
/// - Time range presets & custom start/end date pickers (`after` / `before`)
/// - Advanced filter sheet (forum / author / hasImages / hasAttachments / sort / groupBy)
/// - Saved searches CRUD (`/api/saved-searches/*`) + local search history + live autocomplete
/// - Instant Hepan URL / thread ID / goto / pid jump tile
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
  ExploreTimeRangePreset _timePreset = ExploreTimeRangePreset.all;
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
  bool _showAllSavedSearches = false;
  bool _showAllHistory = false;

  int _searchSeq = 0;
  int? _authorIdFilter;
  int? _threadIdFilter;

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
      length: ExploreHotWindowTab.values.length,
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
    if (_scope != 'all') n++;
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
        setState(() => _savedSearches = kDemoSavedSearches);
      }
      return;
    }
    if (!session.isAuthenticated) return;
    try {
      final list =
          await ref.read(fuckUestcClientProvider).fetchSavedSearches();
      if (mounted) {
        setState(() {
          _savedSearches = list;
        });
      }
    } catch (_) {
      // Ignore transient saved-search fetch errors.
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

  void _handleSuggestionSelected(SearchSuggestItem sug) {
    if (sug.threadId != null && sug.threadId! > 0) {
      context.push('/thread/${sug.threadId}');
      return;
    }
    if (sug.kind == 'forum' && sug.forumId != null) {
      setState(() {
        _forumId = sug.forumId;
        _forumLabel = sug.text;
        _suggestions = const <SearchSuggestItem>[];
      });
      _searchController.clear();
      _rawInput = '';
      unawaited(_runSearch('', reset: true));
      return;
    }
    if (sug.kind == 'author') {
      setState(() {
        _authorFilter = sug.text;
        _suggestions = const <SearchSuggestItem>[];
      });
      _searchController.clear();
      _rawInput = '';
      unawaited(_runSearch('', reset: true));
      return;
    }
    _searchController.text = sug.text;
    _rawInput = sug.text;
    unawaited(_runSearch(sug.text, reset: true));
  }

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
        ref.read(localSearchHistoryProvider.notifier).record(trimmed);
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
      final resp = runExploreDemoSearch(
        query: trimmed,
        scope: _scope,
        sort: _sort,
        groupBy: _groupBy,
        forumId: _forumId,
        threadIdFilter: _threadIdFilter,
        authorIdFilter: _authorIdFilter,
        authorFilter: _authorFilter,
        hasImages: _hasImages,
      );
      if (!mounted || _searchSeq != reqSeq) return;
      setState(() {
        _searching = false;
        _loadingMore = false;
        _hits = resp.hits;
        _hasMore = false;
        _searchMeta = resp;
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

  void _insertSyntaxChip(
    String token, {
    bool autoRun = true,
    bool requestFocus = true,
  }) {
    final cur = _searchController.text;
    final applied = applyExploreSyntaxChip(cur, token);
    _searchController.value = TextEditingValue(
      text: applied.text,
      selection: TextSelection.collapsed(offset: applied.text.length),
    );
    _onInputChanged(applied.text);
    if (!applied.toggledOff && requestFocus) {
      _searchFocusNode.requestFocus();
    }
    if (autoRun &&
        ((applied.toggledOff && _hasExecutedSearch) ||
            (!applied.toggledOff &&
                applied.isToggleOp &&
                cur.trim().isNotEmpty))) {
      unawaited(_runSearch(applied.text, reset: true));
    }
  }

  Future<void> _openAdvancedFilterSheet() async {
    final forums =
        ref.read(forumsDirectoryProvider).valueOrNull ?? const <ForumItem>[];
    final nextDraft = await showExploreAdvancedFilterSheet(
      context,
      initial: ExploreFilterDraft(
        scope: _scope,
        sort: _sort,
        groupBy: _groupBy,
        forumId: _forumId,
        forumLabel: _forumLabel,
        authorFilter: _authorFilter,
        hasImages: _hasImages,
        hasAttachments: _hasAttachments,
        timePreset: _timePreset,
        afterDate: _afterDate,
        beforeDate: _beforeDate,
      ),
      forums: forums,
      readCurrentInput: () => _rawInput,
      onInsertSyntaxChip: (token) => _insertSyntaxChip(
        token,
        autoRun: false,
        requestFocus: false,
      ),
    );
    if (nextDraft != null && mounted) {
      setState(() {
        _scope = nextDraft.scope;
        _sort = nextDraft.sort;
        _groupBy = nextDraft.groupBy;
        _forumId = nextDraft.forumId;
        _forumLabel = nextDraft.forumLabel;
        _authorFilter = nextDraft.authorFilter;
        _hasImages = nextDraft.hasImages;
        _hasAttachments = nextDraft.hasAttachments;
        _timePreset = nextDraft.timePreset;
        _afterDate = nextDraft.afterDate;
        _beforeDate = nextDraft.beforeDate;
      });
      if (_rawInput.trim().isNotEmpty || _hasStructuredFilters) {
        unawaited(_runSearch(_rawInput, reset: true));
      }
    }
  }

  Future<void> _saveCurrentSearch() async {
    final defaultName = _submittedQuery.isNotEmpty
        ? _submittedQuery
        : (_forumLabel ??
            (_authorFilter.isNotEmpty ? '@$_authorFilter' : '自定义搜索'));
    final confirmed = await showSaveSearchNameDialog(
      context,
      defaultName: defaultName,
    );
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
          ? ExploreTimeRangePreset.custom
          : ExploreTimeRangePreset.all;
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
      _timePreset = ExploreTimeRangePreset.all;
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
    final history = ref.watch(localSearchHistoryProvider);

    ref.listen<int>(focusSearchSignalProvider, (_, __) {
      if (_searchFocusNode.canRequestFocus) {
        _searchFocusNode.requestFocus();
      }
    });

    return Column(
      children: <Widget>[
        ExploreSearchHeader(
          controller: _searchController,
          focusNode: _searchFocusNode,
          rawInput: _rawInput,
          hasExecutedSearch: _hasExecutedSearch,
          advancedFilterCount: _advancedFilterCount,
          jumpTarget: jumpTarget,
          suggestions: _suggestions,
          onInputChanged: _onInputChanged,
          onSubmitted: _onSubmitted,
          onClearAll: _resetAllSearch,
          onOpenAdvancedFilter: _openAdvancedFilterSheet,
          onSelectSuggestion: _handleSuggestionSelected,
        ),

        Divider(color: palette.divider, height: 1),

        // Body: Search Results OR (Saved Searches + History + Hotlist 3-Tab)
        Expanded(
          child: _hasExecutedSearch
              ? ExploreSearchResultsView(
                  scrollController: _resultsScrollController,
                  searching: _searching,
                  loadingMore: _loadingMore,
                  hasMore: _hasMore,
                  searchError: _searchError,
                  searchMeta: _searchMeta,
                  hits: _hits,
                  submittedQuery: _submittedQuery,
                  forumLabel: _forumLabel,
                  authorFilter: _authorFilter,
                  afterDate: _afterDate,
                  beforeDate: _beforeDate,
                  groupBy: _groupBy,
                  onRetry: () => _runSearch(_submittedQuery, reset: true),
                  onResetAll: _resetAllSearch,
                  onSaveCurrentSearch: _saveCurrentSearch,
                )
              : ExploreLandingBody(
                  hotTabController: _hotTabController,
                  savedSearches: _savedSearches,
                  history: history,
                  showAllSavedSearches: _showAllSavedSearches,
                  showAllHistory: _showAllHistory,
                  onToggleShowAllSaved: () => setState(
                    () => _showAllSavedSearches = !_showAllSavedSearches,
                  ),
                  onToggleShowAllHistory: () =>
                      setState(() => _showAllHistory = !_showAllHistory),
                  onApplySavedSearch: _applySavedSearch,
                  onDeleteSavedSearch: _deleteSavedSearch,
                  onSelectHistoryQuery: (q) {
                    _searchController.text = q;
                    _rawInput = q;
                    unawaited(_runSearch(q, reset: true));
                  },
                  onRemoveHistoryQuery: (q) =>
                      ref.read(localSearchHistoryProvider.notifier).remove(q),
                  onClearHistory: () =>
                      ref.read(localSearchHistoryProvider.notifier).clear(),
                ),
        ),
      ],
    );
  }
}
