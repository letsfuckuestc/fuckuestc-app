import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:meta/meta.dart';

/// Immutable descriptor for an offline emoji bundled inside `assets/emojis/`.
@immutable
class BundledEmojiEntry {
  const BundledEmojiEntry({
    required this.key,
    required this.prefix,
    required this.code,
    required this.token,
    required this.category,
    required this.categoryLabel,
    required this.assetPath,
  });

  final String key;
  final String prefix;
  final int code;
  final String token;
  final String category;
  final String categoryLabel;
  final String assetPath;

  factory BundledEmojiEntry.fromJson(Map<String, dynamic> json) {
    final key = (json['key'] ?? '').toString().trim();
    final prefix = (json['prefix'] ?? '').toString().trim().toLowerCase();
    final code = json['code'] is int
        ? json['code'] as int
        : int.tryParse('${json['code']}') ?? 0;
    final token = (json['token'] ?? '[$prefix:$code]').toString();
    final category = (json['category'] ?? '').toString().trim().toLowerCase();
    final categoryLabel =
        (json['category_label'] ?? (category.isEmpty ? prefix : category))
            .toString();
    final assetPath = (json['asset'] ?? '').toString().trim();
    return BundledEmojiEntry(
      key: key,
      prefix: prefix,
      code: code,
      token: token,
      category: category,
      categoryLabel: categoryLabel,
      assetPath: assetPath,
    );
  }
}

/// Offline registry of all Qingshuihepan emojis bundled directly inside the app
/// (`assets/emojis/manifest.json` + deduplicated GIF/PNG assets).
///
/// Guarantees ZERO network requests and ZERO disk-cache overhead when rendering
/// `[s:N]` / `[a:N]` emojis in threads, share cards, and the reply picker.
class BundledEmojiRegistry {
  BundledEmojiRegistry._();

  static final BundledEmojiRegistry instance = BundledEmojiRegistry._();

  static const String manifestAssetPath = 'assets/emojis/manifest.json';

  final Map<String, BundledEmojiEntry> _byKey = <String, BundledEmojiEntry>{};
  List<BundledEmojiEntry> _entries = const <BundledEmojiEntry>[];
  List<(String, String)> _categories = const <(String, String)>[];
  bool _loaded = false;
  Future<void>? _loadFuture;

  bool get isLoaded => _loaded;
  List<BundledEmojiEntry> get entries => _entries;

  /// Ordered `(categorySlug, categoryLabel)` pairs present in the bundled pack.
  List<(String, String)> get categories => _categories;

  /// Loads `assets/emojis/manifest.json` once from Flutter's asset bundle.
  Future<void> ensureLoaded({AssetBundle? bundle}) {
    if (_loaded) return Future<void>.value();
    return _loadFuture ??= _loadInternal(bundle ?? rootBundle);
  }

  Future<void> _loadInternal(AssetBundle bundle) async {
    try {
      final raw = await bundle.loadString(manifestAssetPath);
      loadFromJsonString(raw);
    } catch (_) {
      // Headless unit tests without asset bundle gracefully stay empty.
      _loaded = true;
    } finally {
      _loadFuture = null;
    }
  }

  /// Parses manifest JSON synchronously (also usable directly in unit tests).
  void loadFromJsonString(String rawJson) {
    _byKey.clear();
    final parsed = <BundledEmojiEntry>[];
    final catMap = <String, String>{};
    final decoded = jsonDecode(rawJson);
    if (decoded is Map && decoded['items'] is List) {
      for (final rawItem in decoded['items'] as List) {
        if (rawItem is! Map) continue;
        final entry = BundledEmojiEntry.fromJson(
          Map<String, dynamic>.from(rawItem),
        );
        if (entry.key.isEmpty || entry.assetPath.isEmpty) continue;
        _byKey[entry.key] = entry;
        parsed.add(entry);
        final catKey = entry.category.isEmpty ? entry.prefix : entry.category;
        catMap.putIfAbsent(catKey, () => entry.categoryLabel);
      }
    }
    _entries = List<BundledEmojiEntry>.unmodifiable(parsed);
    _categories = List<(String, String)>.unmodifiable(
      catMap.entries.map((e) => (e.key, e.value)),
    );
    _loaded = true;
  }

  /// Synchronous O(1) lookup for `[s:34]` (`prefix='s', code=34` or `'34'`) -> asset path.
  String? assetPathFor(String prefix, Object code) {
    final normPrefix = prefix.trim().toLowerCase();
    final normCode = code.toString().trim();
    if (normPrefix.isEmpty || normCode.isEmpty) return null;
    return _byKey['$normPrefix-$normCode']?.assetPath;
  }

  /// Synchronous O(1) lookup by key (`s-34`, `a-1170`).
  String? assetPathForKey(String key) => _byKey[key.trim().toLowerCase()]?.assetPath;

  /// Returns bundled entries matching [category] (or all when empty).
  List<BundledEmojiEntry> entriesForCategory(String category) {
    final norm = category.trim().toLowerCase();
    if (norm.isEmpty) return _entries;
    return _entries
        .where((e) => (e.category.isEmpty ? e.prefix : e.category) == norm)
        .toList(growable: false);
  }
}
