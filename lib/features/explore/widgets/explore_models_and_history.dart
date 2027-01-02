import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/core.dart';
import '../../../shared/utils/sample_data.dart';

enum ExploreHotWindowTab {
  now('now', '今日热榜'),
  h24('24h', '24h 热议'),
  d7('7d', '7日精华');

  const ExploreHotWindowTab(this.window, this.label);

  final String window;
  final String label;
}

enum ExploreTimeRangePreset {
  all('全部时间'),
  d7('近 7 天'),
  d30('近 30 天'),
  y1('近 1 年'),
  custom('自定义日期');

  const ExploreTimeRangePreset(this.label);

  final String label;
}

const List<(String, String)> kExploreInlineSyntaxChips = <(String, String)>[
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

String formatExploreYmd(DateTime dt) {
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Applies or toggles an inline Tantivy search syntax token on [currentText].
({String text, bool toggledOff, bool isToggleOp}) applyExploreSyntaxChip(
  String currentText,
  String token,
) {
  final isToggleOp = token == 'in:seen' ||
      token == 'in:bookmarks' ||
      token == 'with:images' ||
      token == 'in:title';
  if (isToggleOp && currentText.contains(token)) {
    final cleaned = currentText
        .replaceAll(token, '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return (text: cleaned, toggledOff: true, isToggleOp: true);
  }
  final needsSpace = currentText.isNotEmpty && !currentText.endsWith(' ');
  return (
    text: '${needsSpace ? '$currentText ' : currentText}$token',
    toggledOff: false,
    isToggleOp: isToggleOp,
  );
}

const List<SavedSearchItem> kDemoSavedSearches = <SavedSearchItem>[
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

/// Runs local demo-mode search filtering against [DemoFixtures.feedCards].
SearchResponse runExploreDemoSearch({
  required String query,
  required String scope,
  required String sort,
  required String groupBy,
  int? forumId,
  int? threadIdFilter,
  int? authorIdFilter,
  required String authorFilter,
  required bool hasImages,
}) {
  final authorTrimmed = authorFilter.trim();
  final matched = DemoFixtures.feedCards
      .where((c) {
        if (forumId != null && c.forumId != forumId) return false;
        if (threadIdFilter != null && c.threadId != threadIdFilter) {
          return false;
        }
        if (authorIdFilter != null && c.authorId != authorIdFilter) {
          return false;
        }
        if (hasImages && c.images.isEmpty) return false;
        if (authorTrimmed.isNotEmpty && !c.author.contains(authorTrimmed)) {
          return false;
        }
        if (query.isEmpty) return true;
        return c.subject.contains(query) ||
            c.excerpt.contains(query) ||
            c.author.contains(query) ||
            c.forumName.contains(query);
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
  return SearchResponse(
    query: query,
    scope: scope,
    sort: sort,
    groupBy: groupBy,
    totalEstimate: matched.length,
    totalIsExact: true,
    hits: matched,
  );
}

/// Immutable draft passed into and returned by the Explore advanced filter sheet.
@immutable
class ExploreFilterDraft {
  const ExploreFilterDraft({
    required this.scope,
    required this.sort,
    required this.groupBy,
    required this.forumId,
    required this.forumLabel,
    required this.authorFilter,
    required this.hasImages,
    required this.hasAttachments,
    required this.timePreset,
    required this.afterDate,
    required this.beforeDate,
  });

  final String scope;
  final String sort;
  final String groupBy;
  final int? forumId;
  final String? forumLabel;
  final String authorFilter;
  final bool hasImages;
  final bool hasAttachments;
  final ExploreTimeRangePreset timePreset;
  final String? afterDate;
  final String? beforeDate;
}

/// Local search history controller (persisted to app support dir outside tests).
final localSearchHistoryProvider =
    StateNotifierProvider<LocalSearchHistoryNotifier, List<String>>((ref) {
  return LocalSearchHistoryNotifier();
});

class LocalSearchHistoryNotifier extends StateNotifier<List<String>> {
  LocalSearchHistoryNotifier() : super(const <String>[]) {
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
