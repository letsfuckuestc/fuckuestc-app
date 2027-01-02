import 'package:meta/meta.dart';

import '../json_helpers.dart';

/// Business tag bitmask definition (`tag_masks.py`, 7 bits).
@immutable
class TaxonomyTagSpec {
  const TaxonomyTagSpec({
    required this.bit,
    required this.slug,
    required this.label,
    this.defaultHidden = false,
  });

  final int bit;
  final String slug;
  final String label;
  final bool defaultHidden;

  factory TaxonomyTagSpec.fromJson(Map<String, dynamic> json) {
    return TaxonomyTagSpec(
      bit: jsonIntOr(json['bit'], 0),
      slug: jsonStringOr(json['slug'] ?? json['key']),
      label: jsonStringOr(json['label_zh'] ?? json['label']),
      defaultHidden: jsonBool(json['default_hidden']),
    );
  }
}

/// Parent topic group definition (`decision_taxonomy.py`, 9 groups).
@immutable
class TaxonomyTopicGroup {
  const TaxonomyTopicGroup({
    required this.slug,
    required this.label,
  });

  final String slug;
  final String label;

  String get filterValue => 'group:$slug';

  factory TaxonomyTopicGroup.fromJson(Map<String, dynamic> json) {
    return TaxonomyTopicGroup(
      slug: jsonStringOr(json['slug'] ?? json['key']),
      label: jsonStringOr(json['label_zh'] ?? json['label']),
    );
  }
}

/// Fine-grained topic definition (`decision_taxonomy.py`, 22 topics).
@immutable
class TaxonomyTopicSpec {
  const TaxonomyTopicSpec({
    required this.slug,
    required this.label,
    required this.groupSlug,
    this.groupLabel = '',
    this.description = '',
  });

  final String slug;
  final String label;
  final String groupSlug;
  final String groupLabel;
  final String description;

  factory TaxonomyTopicSpec.fromJson(Map<String, dynamic> json) {
    return TaxonomyTopicSpec(
      slug: jsonStringOr(json['key'] ?? json['slug']),
      label: jsonStringOr(json['label_zh'] ?? json['label']),
      groupSlug: jsonStringOr(json['group_slug'] ?? json['group']),
      groupLabel: jsonStringOr(json['group_label_zh'] ?? json['group_label']),
      description: jsonStringOr(json['description_zh'] ?? json['description']),
    );
  }
}

/// Style guardrail bitmask definition (`abstract_styles.py`, 5 bits).
@immutable
class TaxonomyGuardSpec {
  const TaxonomyGuardSpec({
    required this.bit,
    required this.slug,
    required this.label,
    this.description = '',
  });

  final int bit;
  final String slug;
  final String label;
  final String description;

  factory TaxonomyGuardSpec.fromJson(Map<String, dynamic> json) {
    return TaxonomyGuardSpec(
      bit: jsonIntOr(json['bit'], 0),
      slug: jsonStringOr(json['slug'] ?? json['key']),
      label: jsonStringOr(json['label_zh'] ?? json['label']),
      description: jsonStringOr(json['description_zh'] ?? json['description']),
    );
  }
}

/// Discovery lens definition (`abstract_styles.py`, 7 lenses).
@immutable
class TaxonomyLensSpec {
  const TaxonomyLensSpec({
    required this.slug,
    required this.label,
    this.description = '',
  });

  final String slug;
  final String label;
  final String description;

  factory TaxonomyLensSpec.fromJson(Map<String, dynamic> json) {
    return TaxonomyLensSpec(
      slug: jsonStringOr(json['slug'] ?? json['key']),
      label: jsonStringOr(json['label_zh'] ?? json['label']),
      description: jsonStringOr(json['description'] ?? json['description_zh']),
    );
  }
}

/// Complete feed taxonomy (7 hide_mask tags, 9 topic groups / 22 topics,
/// 5 content guards, 7 discovery lenses), parsed from `/api/app/bootstrap`'s
/// `taxonomy` payload with full static fallback matching `/srv/bbs-archive`.
@immutable
class FeedTaxonomy {
  const FeedTaxonomy({
    required this.tags,
    required this.topicGroups,
    required this.topics,
    required this.guards,
    required this.lenses,
  });

  /// All 7 hide_mask bits enabled.
  static const int kAllHideMask = 0x7F;

  /// Default server hide_mask: all 7 tag filters enabled (127).
  static const int kDefaultHideMask = kAllHideMask;

  /// One-tap clean-stream preset: commercial_ad + secondhand + closed + water + coord = 109.
  static const int kCleanStreamHideMask = 1 | 4 | 8 | 32 | 64;

  final List<TaxonomyTagSpec> tags;
  final List<TaxonomyTopicGroup> topicGroups;
  final List<TaxonomyTopicSpec> topics;
  final List<TaxonomyGuardSpec> guards;
  final List<TaxonomyLensSpec> lenses;

  List<TaxonomyTopicSpec> topicsInGroup(String groupSlug) =>
      topics.where((t) => t.groupSlug == groupSlug).toList(growable: false);

  String? topicLabelFor(String? rawTopic) {
    if (rawTopic == null || rawTopic.trim().isEmpty) return null;
    final clean = rawTopic.trim();
    if (clean.startsWith('group:')) {
      final grpSlug = clean.substring(6);
      for (final g in topicGroups) {
        if (g.slug == grpSlug) return g.label;
      }
      return grpSlug;
    }
    for (final t in topics) {
      if (t.slug == clean) return t.label;
    }
    return clean;
  }

  String? lensLabelFor(String? rawLens) {
    if (rawLens == null || rawLens.trim().isEmpty) return null;
    final clean = rawLens.trim();
    for (final l in lenses) {
      if (l.slug == clean) return l.label;
    }
    return clean;
  }

  static const FeedTaxonomy defaults = FeedTaxonomy(
    tags: <TaxonomyTagSpec>[
      TaxonomyTagSpec(
        bit: 1 << 0,
        slug: 'commercial_ad',
        label: '商业推广',
        defaultHidden: true,
      ),
      TaxonomyTagSpec(
        bit: 1 << 1,
        slug: 'job_referral',
        label: '内推招聘',
        defaultHidden: true,
      ),
      TaxonomyTagSpec(
        bit: 1 << 2,
        slug: 'secondhand_sublease',
        label: '二手租转',
        defaultHidden: true,
      ),
      TaxonomyTagSpec(
        bit: 1 << 3,
        slug: 'closed_tombstone',
        label: '已出/失效',
        defaultHidden: true,
      ),
      TaxonomyTagSpec(
        bit: 1 << 4,
        slug: 'price_shopping_qa',
        label: '问价避坑',
        defaultHidden: true,
      ),
      TaxonomyTagSpec(
        bit: 1 << 5,
        slug: 'water_spam',
        label: '灌水/散水',
        defaultHidden: true,
      ),
      TaxonomyTagSpec(
        bit: 1 << 6,
        slug: 'coord_utility',
        label: '撮合/跑腿事务',
        defaultHidden: true,
      ),
    ],
    topicGroups: <TaxonomyTopicGroup>[
      TaxonomyTopicGroup(slug: 'academics', label: '学业教务'),
      TaxonomyTopicGroup(slug: 'grad', label: '升学科研'),
      TaxonomyTopicGroup(slug: 'career', label: '求职职场'),
      TaxonomyTopicGroup(slug: 'campus', label: '校园治理'),
      TaxonomyTopicGroup(slug: 'emotion', label: '情感心理'),
      TaxonomyTopicGroup(slug: 'lifestyle', label: '生活消费'),
      TaxonomyTopicGroup(slug: 'utility', label: '互助事务'),
      TaxonomyTopicGroup(slug: 'tech_culture', label: '技术文娱'),
      TaxonomyTopicGroup(slug: 'society_misc', label: '社会与兜底'),
    ],
    topics: <TaxonomyTopicSpec>[
      TaxonomyTopicSpec(
        slug: 'course_exam',
        label: '选课真题与资料',
        groupSlug: 'academics',
        groupLabel: '学业教务',
      ),
      TaxonomyTopicSpec(
        slug: 'campus_admin',
        label: '体测乐跑与微教务',
        groupSlug: 'academics',
        groupLabel: '学业教务',
      ),
      TaxonomyTopicSpec(
        slug: 'grad_apply',
        label: '保研考研与留学',
        groupSlug: 'grad',
        groupLabel: '升学科研',
      ),
      TaxonomyTopicSpec(
        slug: 'advisor_lab',
        label: '导师教研室与竞赛',
        groupSlug: 'grad',
        groupLabel: '升学科研',
      ),
      TaxonomyTopicSpec(
        slug: 'career_offer',
        label: '校招实习与Offer',
        groupSlug: 'career',
        groupLabel: '求职职场',
      ),
      TaxonomyTopicSpec(
        slug: 'career_gov_work',
        label: '考公选调与职场',
        groupSlug: 'career',
        groupLabel: '求职职场',
      ),
      TaxonomyTopicSpec(
        slug: 'campus_breaking',
        label: '校园突发与维权舆情',
        groupSlug: 'campus',
        groupLabel: '校园治理',
      ),
      TaxonomyTopicSpec(
        slug: 'dorm_logistics',
        label: '宿舍后勤与资助',
        groupSlug: 'campus',
        groupLabel: '校园治理',
      ),
      TaxonomyTopicSpec(
        slug: 'ebike_transit',
        label: '电动车与校园交通',
        groupSlug: 'campus',
        groupLabel: '校园治理',
      ),
      TaxonomyTopicSpec(
        slug: 'love_relation',
        label: '恋爱情感与两性',
        groupSlug: 'emotion',
        groupLabel: '情感心理',
      ),
      TaxonomyTopicSpec(
        slug: 'dating_match',
        label: '征友脱单与鹊桥',
        groupSlug: 'emotion',
        groupLabel: '情感心理',
      ),
      TaxonomyTopicSpec(
        slug: 'mental_emo',
        label: '心理内耗与情绪树洞',
        groupSlug: 'emotion',
        groupLabel: '情感心理',
      ),
      TaxonomyTopicSpec(
        slug: 'family_life',
        label: '原生家庭与亲友',
        groupSlug: 'emotion',
        groupLabel: '情感心理',
      ),
      TaxonomyTopicSpec(
        slug: 'food_local',
        label: '吃喝探店与周边消费',
        groupSlug: 'lifestyle',
        groupLabel: '生活消费',
      ),
      TaxonomyTopicSpec(
        slug: 'health_fitness',
        label: '医疗健康与运动健身',
        groupSlug: 'lifestyle',
        groupLabel: '生活消费',
      ),
      TaxonomyTopicSpec(
        slug: 'buddy_social',
        label: '找搭子约伴与组局',
        groupSlug: 'utility',
        groupLabel: '互助事务',
      ),
      TaxonomyTopicSpec(
        slug: 'errand_lost',
        label: '失物拼车与跑腿借物',
        groupSlug: 'utility',
        groupLabel: '互助事务',
      ),
      TaxonomyTopicSpec(
        slug: 'tech_ai',
        label: '数码IT与AI工具',
        groupSlug: 'tech_culture',
        groupLabel: '技术文娱',
      ),
      TaxonomyTopicSpec(
        slug: 'photo_art',
        label: '视觉摄影与文艺创作',
        groupSlug: 'tech_culture',
        groupLabel: '技术文娱',
      ),
      TaxonomyTopicSpec(
        slug: 'game_acg_ent',
        label: '游戏电竞ACG与文娱',
        groupSlug: 'tech_culture',
        groupLabel: '技术文娱',
      ),
      TaxonomyTopicSpec(
        slug: 'news_finance',
        label: '社科时政与投资理财',
        groupSlug: 'society_misc',
        groupLabel: '社会与兜底',
      ),
      TaxonomyTopicSpec(
        slug: 'meta_water_trade',
        label: '灌水站务与交易广告',
        groupSlug: 'society_misc',
        groupLabel: '社会与兜底',
      ),
    ],
    guards: <TaxonomyGuardSpec>[
      TaxonomyGuardSpec(
        bit: 1 << 0,
        slug: 'no_nsfw',
        label: '公共防社死',
        description: '隐藏性/身体露骨内容',
      ),
      TaxonomyGuardSpec(
        bit: 1 << 1,
        slug: 'no_hostility',
        label: '免戾气',
        description: '隐藏外向攻击/挂人/脏话泄愤帖',
      ),
      TaxonomyGuardSpec(
        bit: 1 << 2,
        slug: 'no_distress',
        label: '护心少致郁',
        description: '隐藏极度绝望/重度致郁焦虑帖',
      ),
      TaxonomyGuardSpec(
        bit: 1 << 3,
        slug: 'no_flex',
        label: '免凡尔赛焦虑',
        description: '隐藏凡尔赛炫耀与攀比焦虑帖',
      ),
      TaxonomyGuardSpec(
        bit: 1 << 4,
        slug: 'no_drama',
        label: '免狗血吃瓜',
        description: '隐藏高狗血/窥私吃瓜帖',
      ),
    ],
    lenses: <TaxonomyLensSpec>[
      TaxonomyLensSpec(
        slug: 'fun',
        label: '抽象乐子',
        description: '高抽象玩梗与幽默整活内容',
      ),
      TaxonomyLensSpec(
        slug: 'deep',
        label: '深度思辨',
        description: '具备系统视野与深度思辨的讨论',
      ),
      TaxonomyLensSpec(
        slug: 'rational_debate',
        label: '理性热议',
        description: '高立场争议但低戾气的理性辩论',
      ),
      TaxonomyLensSpec(
        slug: 'drama',
        label: '吃瓜现场',
        description: '戏剧反转、神人奇事与后续追踪',
      ),
      TaxonomyLensSpec(
        slug: 'story',
        label: '真人故事',
        description: '第一人称真实自剖与完整经历叙事',
      ),
      TaxonomyLensSpec(
        slug: 'warm',
        label: '温暖治愈',
        description: '正向温暖治愈且低戾气的内容',
      ),
      TaxonomyLensSpec(
        slug: 'evergreen',
        label: '常青指南',
        description: '跨学期不过时的实测攻略与参考',
      ),
    ],
  );

  factory FeedTaxonomy.fromJson(Map<String, dynamic>? json) {
    if (json == null || json.isEmpty) return defaults;

    final parsedTags = jsonList(json['tags'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(TaxonomyTagSpec.fromJson)
        .where((t) => t.bit > 0 && t.slug.isNotEmpty && t.label.isNotEmpty)
        .toList(growable: false);

    final parsedGroups = jsonList(json['topic_groups'] ?? json['groups'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(TaxonomyTopicGroup.fromJson)
        .where((g) => g.slug.isNotEmpty && g.label.isNotEmpty)
        .toList(growable: false);

    final parsedTopics = jsonList(json['topics'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(TaxonomyTopicSpec.fromJson)
        .where((t) => t.slug.isNotEmpty && t.label.isNotEmpty)
        .toList(growable: false);

    final parsedGuards = jsonList(json['guards'] ?? json['style_guards'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(TaxonomyGuardSpec.fromJson)
        .where((g) => g.bit > 0 && g.slug.isNotEmpty && g.label.isNotEmpty)
        .toList(growable: false);

    final parsedLenses = jsonList(json['lenses'] ?? json['style_lenses'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(TaxonomyLensSpec.fromJson)
        .where((l) => l.slug.isNotEmpty && l.label.isNotEmpty)
        .toList(growable: false);

    return FeedTaxonomy(
      tags: parsedTags.isNotEmpty ? parsedTags : defaults.tags,
      topicGroups:
          parsedGroups.isNotEmpty ? parsedGroups : defaults.topicGroups,
      topics: parsedTopics.isNotEmpty ? parsedTopics : defaults.topics,
      guards: parsedGuards.isNotEmpty ? parsedGuards : defaults.guards,
      lenses: parsedLenses.isNotEmpty ? parsedLenses : defaults.lenses,
    );
  }
}
