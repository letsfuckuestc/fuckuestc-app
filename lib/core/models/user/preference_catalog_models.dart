import 'package:meta/meta.dart';

import '../json_helpers.dart';

/// Single followed or muted author entry from `GET /api/author-preferences/state`.
@immutable
class AuthorPreferenceEntry {
  const AuthorPreferenceEntry({
    required this.authorId,
    this.authorName = '',
    this.updatedAt,
    this.isFollowed = false,
    this.isMuted = false,
  });

  final int authorId;
  final String authorName;
  final int? updatedAt;
  final bool isFollowed;
  final bool isMuted;

  String get displayName =>
      authorName.trim().isNotEmpty ? authorName.trim() : 'UID $authorId';

  factory AuthorPreferenceEntry.fromJson(
    Map<String, dynamic> json, {
    bool? forceFollowed,
    bool? forceMuted,
  }) {
    return AuthorPreferenceEntry(
      authorId: jsonIntOr(json['author_id'] ?? json['uid'], 0),
      authorName: jsonStringOr(
        json['author_name_snapshot'] ??
            json['author_name'] ??
            json['username'],
      ),
      updatedAt: jsonInt(json['updated_at'] ?? json['created_at']),
      isFollowed: forceFollowed ?? jsonBool(json['is_followed']),
      isMuted: forceMuted ?? jsonBool(json['is_muted']),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AuthorPreferenceEntry &&
          other.authorId == authorId &&
          other.authorName == authorName &&
          other.updatedAt == updatedAt &&
          other.isFollowed == isFollowed &&
          other.isMuted == isMuted);

  @override
  int get hashCode =>
      Object.hash(authorId, authorName, updatedAt, isFollowed, isMuted);
}

/// Aggregated response from `GET /api/author-preferences/state`.
@immutable
class AuthorPreferencesState {
  const AuthorPreferencesState({
    this.followed = const <AuthorPreferenceEntry>[],
    this.muted = const <AuthorPreferenceEntry>[],
    this.maxFollowed = 200,
    this.maxMuted = 200,
  });

  final List<AuthorPreferenceEntry> followed;
  final List<AuthorPreferenceEntry> muted;
  final int maxFollowed;
  final int maxMuted;

  Set<int> get followedIds => followed.map((e) => e.authorId).toSet();
  Set<int> get mutedIds => muted.map((e) => e.authorId).toSet();

  factory AuthorPreferencesState.fromJson(Map<String, dynamic> json) {
    final followed = <AuthorPreferenceEntry>[];
    final seenFollowed = <int>{};
    for (final raw in jsonList(json['followed_list'])) {
      final map = jsonMap(raw);
      if (map == null) continue;
      final item = AuthorPreferenceEntry.fromJson(map, forceFollowed: true);
      if (item.authorId > 0 && seenFollowed.add(item.authorId)) {
        followed.add(item);
      }
    }
    final followedItemsMap = jsonMap(json['followed_items']);
    if (followedItemsMap != null) {
      for (final entry in followedItemsMap.entries) {
        final map = jsonMap(entry.value);
        if (map == null) continue;
        final item = AuthorPreferenceEntry.fromJson(
          <String, dynamic>{'author_id': entry.key, ...map},
          forceFollowed: true,
        );
        if (item.authorId > 0 && seenFollowed.add(item.authorId)) {
          followed.add(item);
        }
      }
    }
    for (final rawId in jsonList(json['followed'])) {
      final aid = jsonInt(rawId);
      if (aid != null && aid > 0 && seenFollowed.add(aid)) {
        followed.add(AuthorPreferenceEntry(authorId: aid, isFollowed: true));
      }
    }

    final muted = <AuthorPreferenceEntry>[];
    final seenMuted = <int>{};
    for (final raw in jsonList(json['list'])) {
      final map = jsonMap(raw);
      if (map == null) continue;
      final item = AuthorPreferenceEntry.fromJson(map, forceMuted: true);
      if (item.authorId > 0 && seenMuted.add(item.authorId)) {
        muted.add(item);
      }
    }
    final mutedItemsMap = jsonMap(json['items']);
    if (mutedItemsMap != null) {
      for (final entry in mutedItemsMap.entries) {
        final map = jsonMap(entry.value);
        if (map == null) continue;
        final item = AuthorPreferenceEntry.fromJson(
          <String, dynamic>{'author_id': entry.key, ...map},
          forceMuted: true,
        );
        if (item.authorId > 0 && seenMuted.add(item.authorId)) {
          muted.add(item);
        }
      }
    }
    for (final rawId in jsonList(json['muted'])) {
      final aid = jsonInt(rawId);
      if (aid != null && aid > 0 && seenMuted.add(aid)) {
        muted.add(AuthorPreferenceEntry(authorId: aid, isMuted: true));
      }
    }

    final limits = jsonMap(json['limits']);
    return AuthorPreferencesState(
      followed: List<AuthorPreferenceEntry>.unmodifiable(followed),
      muted: List<AuthorPreferenceEntry>.unmodifiable(muted),
      maxFollowed: jsonIntOr(limits?['max_followed'], 200),
      maxMuted: jsonIntOr(limits?['max_muted'], 200),
    );
  }
}

/// Forum preference entry from `GET /api/forum-preferences/state`.
@immutable
class ForumPreferenceEntry {
  const ForumPreferenceEntry({
    required this.forumId,
    this.forumName = '',
    this.isFavorite = false,
    this.isMuted = false,
    this.updatedAt,
  });

  final int forumId;
  final String forumName;
  final bool isFavorite;
  final bool isMuted;
  final int? updatedAt;

  factory ForumPreferenceEntry.fromJson(
    int forumId,
    Map<String, dynamic> json,
  ) {
    return ForumPreferenceEntry(
      forumId: jsonIntOr(json['forum_id'], forumId),
      forumName: jsonStringOr(json['forum_name'] ?? json['name']),
      isFavorite: jsonBool(json['is_favorite'] ?? json['favorite']),
      isMuted: jsonBool(json['is_muted'] ?? json['muted']),
      updatedAt: jsonInt(json['updated_at']),
    );
  }
}

/// Detailed forum preferences state from `GET /api/forum-preferences/state`
/// used by Settings moderation & management views.
@immutable
class ForumModerationPreferences {
  const ForumModerationPreferences({
    this.favorites = const <int>[],
    this.muted = const <int>[],
    this.items = const <int, ForumPreferenceEntry>{},
    this.maxFavorites = 50,
    this.maxMuted = 50,
  });

  final List<int> favorites;
  final List<int> muted;
  final Map<int, ForumPreferenceEntry> items;
  final int maxFavorites;
  final int maxMuted;

  factory ForumModerationPreferences.fromJson(Map<String, dynamic> json) {
    final favs = jsonList(json['favorites'])
        .map(jsonInt)
        .whereType<int>()
        .where((id) => id > 0)
        .toList(growable: false);
    final muted = jsonList(json['muted'])
        .map(jsonInt)
        .whereType<int>()
        .where((id) => id > 0)
        .toList(growable: false);
    final items = <int, ForumPreferenceEntry>{};
    final rawItems = jsonMap(json['items']);
    if (rawItems != null) {
      for (final entry in rawItems.entries) {
        final fid = int.tryParse(entry.key) ?? 0;
        final map = jsonMap(entry.value);
        if (fid > 0 && map != null) {
          items[fid] = ForumPreferenceEntry.fromJson(fid, map);
        }
      }
    }
    final limits = jsonMap(json['limits']);
    return ForumModerationPreferences(
      favorites: favs,
      muted: muted,
      items: Map<int, ForumPreferenceEntry>.unmodifiable(items),
      maxFavorites: jsonIntOr(limits?['max_favorites'], 50),
      maxMuted: jsonIntOr(limits?['max_muted'], 50),
    );
  }
}

/// Static 7-bit tag filter specification (`hide_mask`).
@immutable
class TagFilterSpec {
  const TagFilterSpec({
    required this.bit,
    required this.slug,
    required this.label,
    required this.defaultHidden,
  });

  final int bit;
  final String slug;
  final String label;
  final bool defaultHidden;
}

const int kAllTagHideMask = 0x7F; // 127
const int kDefaultTagHideMask = kAllTagHideMask; // 127 (all 7 tags hidden by default)

const List<TagFilterSpec> kTagFilterSpecs = <TagFilterSpec>[
  TagFilterSpec(
    bit: 1 << 0,
    slug: 'commercial_ad',
    label: '商业推广',
    defaultHidden: true,
  ),
  TagFilterSpec(
    bit: 1 << 1,
    slug: 'job_referral',
    label: '内推招聘',
    defaultHidden: true,
  ),
  TagFilterSpec(
    bit: 1 << 2,
    slug: 'secondhand_sublease',
    label: '二手租转',
    defaultHidden: true,
  ),
  TagFilterSpec(
    bit: 1 << 3,
    slug: 'closed_tombstone',
    label: '已出/失效',
    defaultHidden: true,
  ),
  TagFilterSpec(
    bit: 1 << 4,
    slug: 'price_shopping_qa',
    label: '问价避坑',
    defaultHidden: true,
  ),
  TagFilterSpec(
    bit: 1 << 5,
    slug: 'water_spam',
    label: '灌水/散水',
    defaultHidden: true,
  ),
  TagFilterSpec(
    bit: 1 << 6,
    slug: 'coord_utility',
    label: '撮合/跑腿事务',
    defaultHidden: true,
  ),
];

/// Static 5-bit content guardrail specification (`guard_mask`).
@immutable
class StyleGuardSpec {
  const StyleGuardSpec({
    required this.bit,
    required this.slug,
    required this.label,
    required this.description,
  });

  final int bit;
  final String slug;
  final String label;
  final String description;
}

const List<StyleGuardSpec> kStyleGuardSpecs = <StyleGuardSpec>[
  StyleGuardSpec(
    bit: 1 << 0,
    slug: 'no_nsfw',
    label: '公共防社死',
    description: '隐藏性/身体露骨内容，适合在公共场合浏览',
  ),
  StyleGuardSpec(
    bit: 1 << 1,
    slug: 'no_hostility',
    label: '免戾气',
    description: '隐藏外向攻击、挂人与激烈对骂帖',
  ),
  StyleGuardSpec(
    bit: 1 << 2,
    slug: 'no_distress',
    label: '护心少致郁',
    description: '隐藏重度致郁焦虑与极端负能量内容',
  ),
  StyleGuardSpec(
    bit: 1 << 3,
    slug: 'no_flex',
    label: '免凡尔赛焦虑',
    description: '隐藏晒薪资/绩点/家境的凡尔赛攀比帖',
  ),
  StyleGuardSpec(
    bit: 1 << 4,
    slug: 'no_drama',
    label: '免狗血吃瓜',
    description: '隐藏高狗血窥私与情感抓马吃瓜帖',
  ),
];

/// Fine-grained topic definition inside the 9-group / 22-topic catalog.
@immutable
class TopicSpec {
  const TopicSpec({
    required this.key,
    required this.label,
    required this.groupSlug,
  });

  final String key;
  final String label;
  final String groupSlug;
}

/// Parent topic group in the 9-group catalog.
@immutable
class TopicGroupSpec {
  const TopicGroupSpec({
    required this.slug,
    required this.label,
    required this.topics,
  });

  final String slug;
  final String label;
  final List<TopicSpec> topics;

  String get preferenceKey => 'group:$slug';
}

const List<TopicGroupSpec> kTopicGroupCatalog = <TopicGroupSpec>[
  TopicGroupSpec(
    slug: 'academics',
    label: '学业教务',
    topics: <TopicSpec>[
      TopicSpec(key: 'course_exam', label: '选课真题与资料', groupSlug: 'academics'),
      TopicSpec(key: 'campus_admin', label: '体测乐跑与微教务', groupSlug: 'academics'),
    ],
  ),
  TopicGroupSpec(
    slug: 'grad',
    label: '升学科研',
    topics: <TopicSpec>[
      TopicSpec(key: 'grad_apply', label: '保研考研与留学', groupSlug: 'grad'),
      TopicSpec(key: 'advisor_lab', label: '导师教研室与竞赛', groupSlug: 'grad'),
    ],
  ),
  TopicGroupSpec(
    slug: 'career',
    label: '求职职场',
    topics: <TopicSpec>[
      TopicSpec(key: 'career_offer', label: '校招实习与Offer', groupSlug: 'career'),
      TopicSpec(key: 'career_gov_work', label: '考公选调与职场', groupSlug: 'career'),
    ],
  ),
  TopicGroupSpec(
    slug: 'campus',
    label: '校园治理',
    topics: <TopicSpec>[
      TopicSpec(key: 'campus_breaking', label: '校园突发与维权舆情', groupSlug: 'campus'),
      TopicSpec(key: 'dorm_logistics', label: '宿舍后勤与资助', groupSlug: 'campus'),
      TopicSpec(key: 'ebike_transit', label: '电动车与校园交通', groupSlug: 'campus'),
    ],
  ),
  TopicGroupSpec(
    slug: 'emotion',
    label: '情感心理',
    topics: <TopicSpec>[
      TopicSpec(key: 'love_relation', label: '恋爱情感与两性', groupSlug: 'emotion'),
      TopicSpec(key: 'dating_match', label: '征友脱单与鹊桥', groupSlug: 'emotion'),
      TopicSpec(key: 'mental_emo', label: '心理内耗与情绪树洞', groupSlug: 'emotion'),
      TopicSpec(key: 'family_life', label: '原生家庭与亲友', groupSlug: 'emotion'),
    ],
  ),
  TopicGroupSpec(
    slug: 'lifestyle',
    label: '生活消费',
    topics: <TopicSpec>[
      TopicSpec(key: 'food_local', label: '吃喝探店与周边消费', groupSlug: 'lifestyle'),
      TopicSpec(key: 'health_fitness', label: '医疗健康与运动健身', groupSlug: 'lifestyle'),
    ],
  ),
  TopicGroupSpec(
    slug: 'utility',
    label: '互助事务',
    topics: <TopicSpec>[
      TopicSpec(key: 'buddy_social', label: '找搭子约伴与组局', groupSlug: 'utility'),
      TopicSpec(key: 'errand_lost', label: '失物拼车与跑腿借物', groupSlug: 'utility'),
    ],
  ),
  TopicGroupSpec(
    slug: 'tech_culture',
    label: '技术文娱',
    topics: <TopicSpec>[
      TopicSpec(key: 'tech_ai', label: '数码IT与AI工具', groupSlug: 'tech_culture'),
      TopicSpec(key: 'photo_art', label: '视觉摄影与文艺创作', groupSlug: 'tech_culture'),
      TopicSpec(key: 'game_acg_ent', label: '游戏电竞ACG与文娱', groupSlug: 'tech_culture'),
    ],
  ),
  TopicGroupSpec(
    slug: 'society_misc',
    label: '社会与兜底',
    topics: <TopicSpec>[
      TopicSpec(key: 'news_finance', label: '社科时政与投资理财', groupSlug: 'society_misc'),
      TopicSpec(key: 'meta_water_trade', label: '灌水站务与交易广告', groupSlug: 'society_misc'),
    ],
  ),
];

/// Lookup helper for topic Chinese label by key.
String topicLabelForKey(String key) {
  for (final group in kTopicGroupCatalog) {
    if (group.preferenceKey == key || group.slug == key) {
      return group.label;
    }
    for (final topic in group.topics) {
      if (topic.key == key) return topic.label;
    }
  }
  return key;
}

/// 10-dimension abstract style preference catalog.
@immutable
class StyleDimSpec {
  const StyleDimSpec({
    required this.slug,
    required this.label,
    required this.description,
  });

  final String slug;
  final String label;
  final String description;
}

const List<StyleDimSpec> kStyleDimCatalog = <StyleDimSpec>[
  StyleDimSpec(
    slug: 'humor_irony',
    label: '抽象玩梗与幽默整活',
    description: '反讽反转、自嘲整活与幽默表达',
  ),
  StyleDimSpec(
    slug: 'hostility',
    label: '外向戾气与攻击挂人',
    description: '对外争执、挂人泄愤与群体开炮',
  ),
  StyleDimSpec(
    slug: 'controversy',
    label: '立场争议与辩论张力',
    description: '价值观分歧、路线辩经与多方讨论',
  ),
  StyleDimSpec(
    slug: 'valence',
    label: '情绪效价（致郁↔治愈）',
    description: '多看偏向温暖治愈，少看偏向低落树洞',
  ),
  StyleDimSpec(
    slug: 'drama_gossip',
    label: '戏剧吃瓜与狗血窥私',
    description: '强反转抓马、神人奇事与追剧吃瓜',
  ),
  StyleDimSpec(
    slug: 'narrative_self',
    label: '活人自剖与故事叙事',
    description: '第一人称真实自白与完整个人经历',
  ),
  StyleDimSpec(
    slug: 'reflective_depth',
    label: '思辨深度与系统视野',
    description: '框架分析、制度拆解与系统反思',
  ),
  StyleDimSpec(
    slug: 'flex_anxiety',
    label: '凡尔赛炫耀与攀比焦虑',
    description: '晒薪资/绩点/家境与同辈攀比',
  ),
  StyleDimSpec(
    slug: 'nsfw_explicit',
    label: '性/身体禁忌露骨度',
    description: '亲密话题与公共场合敏感图文',
  ),
  StyleDimSpec(
    slug: 'evergreen',
    label: '常青保质期',
    description: '跨学期不过时的攻略与长效经验参考',
  ),
];

/// Lookup helper for style dimension Chinese label by slug.
String styleLabelForSlug(String slug) {
  for (final spec in kStyleDimCatalog) {
    if (spec.slug == slug) return spec.label;
  }
  return slug;
}

/// Recommendation algorithm preset metadata returned inside `/api/preferences/state`.
@immutable
class RankingPresetInfo {
  const RankingPresetInfo({
    required this.slug,
    required this.label,
    required this.summary,
    this.overrides = const <String, dynamic>{},
  });

  final String slug;
  final String label;
  final String summary;
  final Map<String, dynamic> overrides;

  factory RankingPresetInfo.fromJson(Map<String, dynamic> json) {
    return RankingPresetInfo(
      slug: jsonStringOr(json['slug']),
      label: jsonStringOr(json['label'] ?? json['label_zh']),
      summary: jsonStringOr(json['summary'] ?? json['summary_zh']),
      overrides: Map<String, dynamic>.unmodifiable(
        jsonMap(json['overrides']) ?? const <String, dynamic>{},
      ),
    );
  }
}

const List<RankingPresetInfo> kDefaultRankingPresets = <RankingPresetInfo>[
  RankingPresetInfo(
    slug: 'balanced',
    label: '均衡默认',
    summary: '恢复全部出厂参数，兼顾热度、兴趣与探索。',
  ),
  RankingPresetInfo(
    slug: 'focused',
    label: '专注兴趣',
    summary: '强化关注话题与偏爱画风，减少圈外打扰。',
    overrides: <String, dynamic>{
      'beta_weight': 0.9,
      'style_weight': 1.3,
      'explicit_follow_boost': 1.75,
      'max_mult': 2.2,
      'explore_ratio': 0.05,
    },
  ),
  RankingPresetInfo(
    slug: 'explore',
    label: '破茧探索',
    summary: '提高跨圈探索比例，温和参考历史点击。',
    overrides: <String, dynamic>{
      'beta_weight': 0.3,
      'style_weight': 0.6,
      'explore_ratio': 0.35,
      'alpha': 36.0,
    },
  ),
  RankingPresetInfo(
    slug: 'quality',
    label: '高质干货',
    summary: '偏好长文干货与经验复盘，收紧屏蔽与精选门槛。',
    overrides: <String, dynamic>{
      'quality_boost_weight': 0.6,
      'explicit_mute_conf_threshold': 0.45,
      'curated_min_quality': 0.70,
    },
  ),
];
