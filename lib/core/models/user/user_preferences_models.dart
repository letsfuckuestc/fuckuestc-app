import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

import '../json_helpers.dart';
import 'preference_catalog_models.dart';

const _listEq = ListEquality<dynamic>();

/// Implicit reading interest summary returned inside `GET /api/preferences/state`.
@immutable
class ImplicitProfileSummary {
  const ImplicitProfileSummary({
    this.enabled = true,
    this.totalClicks = 0,
    this.topTopics = const <String, double>{},
    this.topStyles = const <String, double>{},
    this.topForums = const <dynamic>[],
    this.engagementBoost = 0,
  });

  final bool enabled;
  final double totalClicks;
  final Map<String, double> topTopics;
  final Map<String, double> topStyles;
  final List<dynamic> topForums;
  final double engagementBoost;

  factory ImplicitProfileSummary.fromJson(Map<String, dynamic> json) {
    Map<String, double> parseDoubleMap(dynamic raw) {
      final map = jsonMap(raw);
      if (map == null) return const <String, double>{};
      final out = <String, double>{};
      for (final entry in map.entries) {
        final v = jsonDouble(entry.value);
        if (v != null) out[entry.key] = v;
      }
      return Map<String, double>.unmodifiable(out);
    }

    return ImplicitProfileSummary(
      enabled: jsonBool(json['enabled'], fallback: true),
      totalClicks: jsonDouble(json['total_clicks']) ?? 0.0,
      topTopics: parseDoubleMap(json['top_topics']),
      topStyles: parseDoubleMap(json['top_styles']),
      topForums: List<dynamic>.unmodifiable(jsonList(json['top_forums'])),
      engagementBoost: jsonDouble(json['engagement_boost']) ?? 0.0,
    );
  }
}

/// Complete account preference state returned by `GET /api/preferences/state`.
@immutable
class UserPreferencesState {
  const UserPreferencesState({
    this.hideMask = kDefaultTagHideMask,
    this.defaultHideMask = kDefaultTagHideMask,
    this.hiddenSlugs = const <String>[],
    this.styleGuardMask = 0,
    this.defaultStyleGuardMask = 0,
    this.styleGuardSlugs = const <String>[],
    this.topics = const <String, String>{},
    this.expandedTopics = const <String, String>{},
    this.styles = const <String, String>{},
    this.rankingOverrides = const <String, dynamic>{},
    this.effectiveRanking = const <String, dynamic>{},
    this.rankingDefaults = const <String, dynamic>{},
    this.implicitResetAt = 0,
    this.rankingPresets = kDefaultRankingPresets,
    this.implicitProfile = const ImplicitProfileSummary(),
  });

  final int hideMask;
  final int defaultHideMask;
  final List<String> hiddenSlugs;
  final int styleGuardMask;
  final int defaultStyleGuardMask;
  final List<String> styleGuardSlugs;
  final Map<String, String> topics;
  final Map<String, String> expandedTopics;
  final Map<String, String> styles;
  final Map<String, dynamic> rankingOverrides;
  final Map<String, dynamic> effectiveRanking;
  final Map<String, dynamic> rankingDefaults;
  final int implicitResetAt;
  final List<RankingPresetInfo> rankingPresets;
  final ImplicitProfileSummary implicitProfile;

  double rankingDouble(String key, double fallback) {
    return jsonDouble(effectiveRanking[key] ?? rankingDefaults[key]) ??
        fallback;
  }

  bool rankingBool(String key, {bool fallback = true}) {
    final raw = effectiveRanking[key] ?? rankingDefaults[key];
    if (raw == null) return fallback;
    return jsonBool(raw, fallback: fallback);
  }

  String rankingString(String key, String fallback) {
    return jsonString(effectiveRanking[key] ?? rankingDefaults[key]) ??
        fallback;
  }

  factory UserPreferencesState.fromJson(Map<String, dynamic> json) {
    Map<String, String> parseStringMap(dynamic raw) {
      final map = jsonMap(raw);
      if (map == null) return const <String, String>{};
      final out = <String, String>{};
      for (final entry in map.entries) {
        final v = jsonString(entry.value);
        if (v != null && v.isNotEmpty) out[entry.key] = v;
      }
      return Map<String, String>.unmodifiable(out);
    }

    final rawPresets = jsonList(json['ranking_presets'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(RankingPresetInfo.fromJson)
        .where((p) => p.slug.isNotEmpty)
        .toList(growable: false);
    final impMap = jsonMap(json['implicit_profile']);

    return UserPreferencesState(
      hideMask: jsonIntOr(json['hide_mask'], kDefaultTagHideMask),
      defaultHideMask:
          jsonIntOr(json['default_hide_mask'], kDefaultTagHideMask),
      hiddenSlugs: jsonStringList(json['hidden_slugs']),
      styleGuardMask: jsonIntOr(
        json['style_guard_mask'] ?? json['guard_mask'],
        0,
      ),
      defaultStyleGuardMask: jsonIntOr(
        json['default_style_guard_mask'] ?? json['default_guard_mask'],
        0,
      ),
      styleGuardSlugs: jsonStringList(
        json['style_guard_slugs'] ?? json['guard_slugs'],
      ),
      topics: parseStringMap(json['topics']),
      expandedTopics: parseStringMap(json['expanded_topics']),
      styles: parseStringMap(json['styles']),
      rankingOverrides: Map<String, dynamic>.unmodifiable(
        jsonMap(json['ranking_overrides']) ?? const <String, dynamic>{},
      ),
      effectiveRanking: Map<String, dynamic>.unmodifiable(
        jsonMap(json['effective_ranking']) ?? const <String, dynamic>{},
      ),
      rankingDefaults: Map<String, dynamic>.unmodifiable(
        jsonMap(json['ranking_defaults']) ?? const <String, dynamic>{},
      ),
      implicitResetAt: jsonIntOr(json['implicit_reset_at'], 0),
      rankingPresets:
          rawPresets.isNotEmpty ? rawPresets : kDefaultRankingPresets,
      implicitProfile: impMap != null
          ? ImplicitProfileSummary.fromJson(impMap)
          : const ImplicitProfileSummary(),
    );
  }

  UserPreferencesState copyWith({
    int? hideMask,
    int? styleGuardMask,
    Map<String, String>? topics,
    Map<String, String>? styles,
    Map<String, dynamic>? rankingOverrides,
    Map<String, dynamic>? effectiveRanking,
    int? implicitResetAt,
    ImplicitProfileSummary? implicitProfile,
  }) {
    return UserPreferencesState(
      hideMask: hideMask ?? this.hideMask,
      defaultHideMask: defaultHideMask,
      hiddenSlugs: hiddenSlugs,
      styleGuardMask: styleGuardMask ?? this.styleGuardMask,
      defaultStyleGuardMask: defaultStyleGuardMask,
      styleGuardSlugs: styleGuardSlugs,
      topics: topics ?? this.topics,
      expandedTopics: expandedTopics,
      styles: styles ?? this.styles,
      rankingOverrides: rankingOverrides ?? this.rankingOverrides,
      effectiveRanking: effectiveRanking ?? this.effectiveRanking,
      rankingDefaults: rankingDefaults,
      implicitResetAt: implicitResetAt ?? this.implicitResetAt,
      rankingPresets: rankingPresets,
      implicitProfile: implicitProfile ?? this.implicitProfile,
    );
  }
}

/// Single release entry returned by B10 `GET /api/changelog`.
@immutable
class ChangelogRelease {
  const ChangelogRelease({
    required this.date,
    required this.title,
    this.summary = '',
    this.items = const <String>[],
  });

  final String date;
  final String title;
  final String summary;
  final List<String> items;

  factory ChangelogRelease.fromJson(Map<String, dynamic> json) {
    return ChangelogRelease(
      date: jsonStringOr(json['date']),
      title: jsonStringOr(json['title']),
      summary: jsonStringOr(json['summary']),
      items: jsonStringList(json['items'] ?? json['changes']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'date': date,
        'title': title,
        'summary': summary,
        'items': items,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ChangelogRelease &&
          other.date == date &&
          other.title == title &&
          other.summary == summary &&
          _listEq.equals(other.items, items));

  @override
  int get hashCode => Object.hash(date, title, summary, _listEq.hash(items));
}

/// Response wrapper for B10 `GET /api/changelog`.
@immutable
class ChangelogResponse {
  const ChangelogResponse({
    this.releases = const <ChangelogRelease>[],
    this.total = 0,
  });

  final List<ChangelogRelease> releases;
  final int total;

  factory ChangelogResponse.fromJson(Map<String, dynamic> json) {
    final rawList = jsonList(
      json['releases'] ?? json['items'] ?? json['changelog'],
    );
    final releases = rawList
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(ChangelogRelease.fromJson)
        .where((r) => r.title.isNotEmpty || r.items.isNotEmpty)
        .toList(growable: false);
    return ChangelogResponse(
      releases: releases,
      total: jsonIntOr(json['total'] ?? json['count'], releases.length),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ChangelogResponse &&
          other.total == total &&
          _listEq.equals(other.releases, releases));

  @override
  int get hashCode => Object.hash(total, _listEq.hash(releases));
}

/// Feed & list card vertical density preference.
enum CardDensity {
  compact('compact', '紧凑'),
  standard('standard', '标准'),
  comfortable('comfortable', '舒展');

  const CardDensity(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static CardDensity fromStorageKey(String? raw) {
    for (final value in values) {
      if (value.storageKey == raw) return value;
    }
    return CardDensity.standard;
  }
}

/// Local reading ergonomics persisted across sessions.
@immutable
class ReadingPreferences {
  const ReadingPreferences({
    this.fontScale = 1.0,
    this.cardDensity = CardDensity.standard,
    this.postsPerPage = 20,
    this.siteIconStyle = 'boat-ink',
    this.showRecommendationReason = false,
    this.enableClientThreadReport = true,
  });

  static const List<double> fontScaleChoices = <double>[
    0.90,
    1.00,
    1.10,
    1.20,
    1.30,
  ];
  static const List<int> postsPerPageChoices = <int>[10, 20, 30, 50];

  final double fontScale;
  final CardDensity cardDensity;
  final int postsPerPage;
  final String siteIconStyle;
  final bool showRecommendationReason;
  final bool enableClientThreadReport;

  factory ReadingPreferences.fromJson(Map<String, dynamic> json) {
    final scale = (jsonDouble(json['font_scale']) ?? 1.0).clamp(0.85, 1.35);
    final rawPerPage = jsonIntOr(json['posts_per_page'], 20);
    final perPage = postsPerPageChoices.contains(rawPerPage)
        ? rawPerPage
        : rawPerPage.clamp(10, 50);
    final rawIcon = (jsonString(json['site_icon_style']) ?? '').trim();
    return ReadingPreferences(
      fontScale: scale,
      cardDensity: CardDensity.fromStorageKey(jsonString(json['card_density'])),
      postsPerPage: perPage,
      siteIconStyle: rawIcon.isEmpty ? 'boat-ink' : rawIcon,
      showRecommendationReason:
          jsonBool(json['show_recommendation_reason']),
      enableClientThreadReport: jsonBool(
        json['enable_client_thread_report'],
        fallback: true,
      ),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'font_scale': fontScale,
        'card_density': cardDensity.storageKey,
        'posts_per_page': postsPerPage,
        'site_icon_style': siteIconStyle,
        'show_recommendation_reason': showRecommendationReason,
        'enable_client_thread_report': enableClientThreadReport,
      };

  ReadingPreferences copyWith({
    double? fontScale,
    CardDensity? cardDensity,
    int? postsPerPage,
    String? siteIconStyle,
    bool? showRecommendationReason,
    bool? enableClientThreadReport,
  }) {
    return ReadingPreferences(
      fontScale: (fontScale ?? this.fontScale).clamp(0.85, 1.35),
      cardDensity: cardDensity ?? this.cardDensity,
      postsPerPage: (postsPerPage ?? this.postsPerPage).clamp(10, 50),
      siteIconStyle: siteIconStyle ?? this.siteIconStyle,
      showRecommendationReason:
          showRecommendationReason ?? this.showRecommendationReason,
      enableClientThreadReport:
          enableClientThreadReport ?? this.enableClientThreadReport,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ReadingPreferences &&
          other.fontScale == fontScale &&
          other.cardDensity == cardDensity &&
          other.postsPerPage == postsPerPage &&
          other.siteIconStyle == siteIconStyle &&
          other.showRecommendationReason == showRecommendationReason &&
          other.enableClientThreadReport == enableClientThreadReport);

  @override
  int get hashCode => Object.hash(
        fontScale,
        cardDensity,
        postsPerPage,
        siteIconStyle,
        showRecommendationReason,
        enableClientThreadReport,
      );
}
