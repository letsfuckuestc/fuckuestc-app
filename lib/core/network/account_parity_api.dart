import 'dart:typed_data';

import '../models/models.dart';
import 'fuckuestc_client.dart';

/// Allowed sort values for `GET /api/bookmarks/list`.
const List<String> kValidBookmarkSorts = <String>[
  'pinned_newest',
  'newest',
  'oldest',
  'updated',
];

/// Allowed type filter values for `GET /api/bookmarks/list`.
const List<String> kValidBookmarkTypes = <String>[
  'all',
  'thread',
  'floor',
];

/// Client 1 parity endpoints for cloud Hepan binding (B8), profile editing
/// (B9), bookmarks & reading history full management (B7), author/forum
/// preferences, content filters/guards/ranking preferences, and changelog (B10).
extension AccountParityApi on FuckUestcClient {
  // ---------------------------------------------------------------------------
  // B8: First-party App Cloud Hepan Binding
  // ---------------------------------------------------------------------------

  /// `GET /api/app/bbs-binding`
  Future<BbsBindingStatusResponse> fetchAppBbsBinding() async {
    final json = await getJsonMap('/api/app/bbs-binding');
    return BbsBindingStatusResponse.fromJson(json);
  }

  /// `POST /api/app/bbs-binding`
  ///
  /// Enforces the mandatory double-confirmation safety gate when
  /// [savePassword] is `true`: callers MUST pass [confirmSavePassword] = `true`
  /// obtained from an explicit user confirmation dialog.
  Future<BbsBindingStatusResponse> bindAppBbsAccount({
    required String bbsUsername,
    required String bbsPassword,
    bool savePassword = false,
    bool confirmSavePassword = false,
    bool showPublicBinding = true,
  }) async {
    final trimmedUser = bbsUsername.trim();
    if (trimmedUser.isEmpty || bbsPassword.isEmpty) {
      throw const FuckUestcApiException(
        statusCode: 400,
        code: 'INVALID_PARAMETERS',
        message: '请输入清水河畔用户名与密码。',
      );
    }
    if (savePassword && !confirmSavePassword) {
      throw const FuckUestcApiException(
        statusCode: 400,
        code: 'CONFIRM_SAVE_PASSWORD_REQUIRED',
        message: '开启「保存密码到服务端」前必须完成二次确认。',
      );
    }

    final json = await postJsonMap(
      '/api/app/bbs-binding',
      body: <String, dynamic>{
        'bbs_username': trimmedUser,
        'bbs_password': bbsPassword,
        'save_password': savePassword,
        'confirm_save_password': savePassword && confirmSavePassword,
        'show_public_binding': showPublicBinding,
        'show_bbs_account': showPublicBinding,
      },
    );
    return BbsBindingStatusResponse.fromJson(json);
  }

  /// `POST /api/app/bbs-binding/switch`
  Future<BbsBindingStatusResponse> switchAppBbsBinding({
    int? bindingId,
    int? bbsUid,
  }) async {
    final json = await postJsonMap(
      '/api/app/bbs-binding/switch',
      body: <String, dynamic>{
        if (bindingId != null && bindingId > 0) 'binding_id': bindingId,
        if (bbsUid != null && bbsUid > 0) 'bbs_uid': bbsUid,
      },
    );
    return BbsBindingStatusResponse.fromJson(json);
  }

  /// `POST /api/app/bbs-binding/visibility`
  Future<BbsBindingInfo?> setAppBbsBindingVisibility(
    bool showPublic, {
    int? bindingId,
    int? bbsUid,
  }) async {
    final json = await postJsonMap(
      '/api/app/bbs-binding/visibility',
      body: <String, dynamic>{
        'show_public_binding': showPublic,
        'show_bbs_account': showPublic,
        if (bindingId != null && bindingId > 0) 'binding_id': bindingId,
        if (bbsUid != null && bbsUid > 0) 'bbs_uid': bbsUid,
      },
    );
    final raw = jsonMap(json['binding'] ?? json['bbs_binding']);
    if (raw == null || jsonIntOr(raw['bbs_uid'], 0) <= 0) return null;
    return BbsBindingInfo.fromJson(raw);
  }

  /// `POST /api/app/bbs-binding/clear-password`
  Future<BbsBindingInfo?> clearAppBbsSavedPassword({
    int? bindingId,
    int? bbsUid,
  }) async {
    final json = await postJsonMap(
      '/api/app/bbs-binding/clear-password',
      body: <String, dynamic>{
        if (bindingId != null && bindingId > 0) 'binding_id': bindingId,
        if (bbsUid != null && bbsUid > 0) 'bbs_uid': bbsUid,
      },
    );
    final raw = jsonMap(json['binding'] ?? json['bbs_binding']);
    if (raw == null || jsonIntOr(raw['bbs_uid'], 0) <= 0) return null;
    return BbsBindingInfo.fromJson(raw);
  }

  /// `POST /api/app/bbs-binding/unbind`
  Future<BbsBindingStatusResponse> unbindAppBbsAccount({
    int? bindingId,
    int? bbsUid,
  }) async {
    final json = await postJsonMap(
      '/api/app/bbs-binding/unbind',
      body: <String, dynamic>{
        if (bindingId != null && bindingId > 0) 'binding_id': bindingId,
        if (bbsUid != null && bbsUid > 0) 'bbs_uid': bbsUid,
      },
    );
    return BbsBindingStatusResponse.fromJson(json);
  }

  // ---------------------------------------------------------------------------
  // B9: First-party App Profile Editing (Username & Avatar)
  // ---------------------------------------------------------------------------

  /// `POST /api/app/profile/username`
  Future<String> updateProfileUsername(String username) async {
    final trimmed = username.trim();
    if (trimmed.isEmpty) {
      throw const FuckUestcApiException(
        statusCode: 400,
        code: 'INVALID_USERNAME',
        message: '用户名不能为空。',
      );
    }
    final json = await postJsonMap(
      '/api/app/profile/username',
      body: <String, dynamic>{'username': trimmed},
    );
    final userMap = jsonMap(json['user']);
    return jsonString(userMap?['username'] ?? json['username']) ?? trimmed;
  }

  /// `POST /api/app/profile/avatar` (multipart form field `avatar`)
  Future<String?> uploadProfileAvatar({
    required Uint8List bytes,
    required String filename,
    String? contentType,
  }) async {
    if (bytes.isEmpty) {
      throw const FuckUestcApiException(
        statusCode: 400,
        code: 'EMPTY_AVATAR',
        message: '请选择有效的图片文件。',
      );
    }
    final json = await postMultipart(
      '/api/app/profile/avatar',
      fieldName: 'avatar',
      bytes: bytes,
      filename: filename,
      contentType: contentType ?? _inferImageMimeType(filename),
    );
    final userMap = jsonMap(json['user']);
    return jsonString(userMap?['avatar_url'] ?? json['avatar_url']);
  }

  /// `POST /api/app/profile/avatar/clear`
  Future<void> clearProfileAvatar() async {
    await postJsonMap(
      '/api/app/profile/avatar/clear',
      body: const <String, dynamic>{},
    );
  }

  // ---------------------------------------------------------------------------
  // Bookmarks Parity
  // ---------------------------------------------------------------------------

  /// `GET /api/bookmarks/list` with full Web filter parity (`type`, valid `sort`,
  /// `tag`, `q`, `pinned`, pagination).
  Future<BookmarksListResponse> fetchBookmarksParity({
    String type = 'all',
    String sort = 'pinned_newest',
    String? tag,
    String? query,
    bool? pinned,
    int page = 1,
    int perPage = 20,
  }) async {
    final safeType =
        kValidBookmarkTypes.contains(type) ? type : 'all';
    final safeSort =
        kValidBookmarkSorts.contains(sort) ? sort : 'pinned_newest';
    final json = await getJsonMap(
      '/api/bookmarks/list',
      queryParameters: _cleanMap(<String, dynamic>{
        'type': safeType,
        'sort': safeSort,
        'tag': tag,
        'q': query,
        if (pinned != null) 'pinned': pinned ? 1 : 0,
        'page': page < 1 ? 1 : page,
        'per_page': perPage.clamp(1, 50),
      }),
    );
    return BookmarksListResponse.fromJson(json);
  }

  /// `POST /api/bookmarks/remove` — returns a snapshot suitable for undo via
  /// [restoreBookmark].
  Future<BookmarkRemovalSnapshot?> removeBookmark({
    required int threadId,
    String? sourcePostId,
  }) async {
    final json = await postJsonMap(
      '/api/bookmarks/remove',
      body: <String, dynamic>{
        'thread_id': threadId,
        'source_post_id': (sourcePostId ?? '').trim(),
      },
    );
    final snapMap = jsonMap(json['bookmark']);
    if (snapMap != null) {
      return BookmarkRemovalSnapshot.fromJson(snapMap);
    }
    return BookmarkRemovalSnapshot(
      threadId: threadId,
      sourcePostId: (sourcePostId ?? '').trim(),
    );
  }

  /// `POST /api/bookmarks/restore`
  Future<void> restoreBookmark(BookmarkRemovalSnapshot snapshot) async {
    await postJsonMap(
      '/api/bookmarks/restore',
      body: snapshot.toRestoreBody(),
    );
  }

  /// `POST /api/bookmarks/bulk` (`delete`, `pin`, `unpin`, `add_tags`, `remove_tags`)
  Future<Map<String, dynamic>> bulkUpdateBookmarks({
    required String action,
    required List<({int threadId, String? sourcePostId})> items,
    List<String>? tags,
  }) async {
    return postJsonMap(
      '/api/bookmarks/bulk',
      body: <String, dynamic>{
        'action': action,
        'items': items
            .map(
              (item) => <String, dynamic>{
                'thread_id': item.threadId,
                'source_post_id': (item.sourcePostId ?? '').trim(),
              },
            )
            .toList(growable: false),
        if (tags != null) 'tags': tags,
      },
    );
  }

  /// `POST /api/bookmarks/tags` (`rename` | `delete`)
  Future<List<BookmarkTagCount>> manageBookmarkTag({
    required String action,
    required String name,
    String? newName,
  }) async {
    final json = await postJsonMap(
      '/api/bookmarks/tags',
      body: <String, dynamic>{
        'action': action,
        'name': name.trim(),
        if (newName != null && newName.trim().isNotEmpty)
          'new_name': newName.trim(),
      },
    );
    return jsonList(json['tags'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(BookmarkTagCount.fromJson)
        .toList(growable: false);
  }

  /// `GET /bookmarks/export?format=markdown|json`
  Future<Uint8List> exportBookmarksBytes({
    String format = 'markdown',
    String type = 'all',
    String sort = 'pinned_newest',
    String? tag,
    String? query,
    bool? pinned,
  }) async {
    final normFmt = format.trim().toLowerCase() == 'json' ? 'json' : 'markdown';
    final safeType = kValidBookmarkTypes.contains(type) ? type : 'all';
    final safeSort =
        kValidBookmarkSorts.contains(sort) ? sort : 'pinned_newest';
    return getRawBytes(
      '/bookmarks/export',
      queryParameters: _cleanMap(<String, dynamic>{
        'format': normFmt,
        'type': safeType,
        'sort': safeSort,
        'tag': tag,
        'q': query,
        if (pinned != null) 'pinned': pinned ? 1 : 0,
      }),
    );
  }

  // ---------------------------------------------------------------------------
  // Reading History Parity + B7 Clear All
  // ---------------------------------------------------------------------------

  /// `GET /api/history/list`
  Future<HistoryListResponse> fetchHistoryParity({
    String filter = 'all',
    String sort = 'recent',
    String? query,
    int? forumId,
    int page = 1,
    int perPage = 20,
  }) async {
    final safeFilter = filter == 'updated' ? 'updated' : 'all';
    final json = await getJsonMap(
      '/api/history/list',
      queryParameters: _cleanMap(<String, dynamic>{
        'filter': safeFilter,
        'sort': sort,
        'q': query,
        'forum_id': forumId,
        'page': page < 1 ? 1 : page,
        'per_page': perPage.clamp(1, 50),
      }),
    );
    return HistoryListResponse.fromJson(json);
  }

  /// `POST /api/history/bulk` (`remove`, `dismiss`, `dismiss_all`).
  ///
  /// When [action] == `'remove'`, returns removed snapshots for undo via
  /// [restoreHistoryEntries].
  Future<List<HistoryRemovalSnapshot>> bulkUpdateHistory({
    required String action,
    List<int> threadIds = const <int>[],
  }) async {
    final json = await postJsonMap(
      '/api/history/bulk',
      body: <String, dynamic>{
        'action': action,
        if (threadIds.isNotEmpty) 'thread_ids': threadIds,
      },
    );
    return jsonList(json['removed_snapshots'])
        .map(jsonMap)
        .whereType<Map<String, dynamic>>()
        .map(HistoryRemovalSnapshot.fromJson)
        .toList(growable: false);
  }

  /// `POST /api/history/restore`
  Future<void> restoreHistoryEntries(
    List<HistoryRemovalSnapshot> snapshots,
  ) async {
    if (snapshots.isEmpty) return;
    await postJsonMap(
      '/api/history/restore',
      body: <String, dynamic>{
        'entries': snapshots
            .map((e) => e.toRestoreEntry())
            .toList(growable: false),
      },
    );
  }

  /// B7: `POST /api/history/clear`
  Future<int> clearAllHistory() async {
    final json = await postJsonMap(
      '/api/history/clear',
      body: const <String, dynamic>{'clear_all': true},
    );
    return jsonIntOr(json['cleared'] ?? json['affected'], 0);
  }

  // ---------------------------------------------------------------------------
  // Author & Forum Preferences State + Item Mutations
  // ---------------------------------------------------------------------------

  /// `GET /api/author-preferences/state`
  Future<AuthorPreferencesState> fetchAuthorPreferencesState() async {
    final json = await getJsonMap('/api/author-preferences/state');
    return AuthorPreferencesState.fromJson(json);
  }

  /// `POST /api/author-preferences/item`
  Future<Map<String, dynamic>> setAuthorPreferenceItem({
    required int authorId,
    required String action,
    String? authorName,
  }) async {
    return postJsonMap(
      '/api/author-preferences/item',
      body: <String, dynamic>{
        'author_id': authorId,
        'action': action,
        if (authorName != null && authorName.trim().isNotEmpty)
          'author_name': authorName.trim(),
      },
    );
  }

  /// `GET /api/forum-preferences/state`
  Future<ForumModerationPreferences> fetchForumModerationPreferences() async {
    final json = await getJsonMap('/api/forum-preferences/state');
    return ForumModerationPreferences.fromJson(json);
  }

  /// `POST /api/forum-preferences/item`
  Future<Map<String, dynamic>> setForumPreferenceItem({
    required int forumId,
    required String action,
  }) async {
    return postJsonMap(
      '/api/forum-preferences/item',
      body: <String, dynamic>{
        'forum_id': forumId,
        'action': action,
      },
    );
  }

  // ---------------------------------------------------------------------------
  // User Preferences: Tags / Style Guards / Topics / Styles / Ranking
  // ---------------------------------------------------------------------------

  /// `GET /api/preferences/state`
  Future<UserPreferencesState> fetchUserPreferencesState() async {
    final json = await getJsonMap('/api/preferences/state');
    return UserPreferencesState.fromJson(json);
  }

  /// `POST /api/preferences/tags`
  Future<int> updateTagHideMask(int hideMask) async {
    final json = await postJsonMap(
      '/api/preferences/tags',
      body: <String, dynamic>{'hide_mask': hideMask},
    );
    return jsonIntOr(json['hide_mask'], hideMask);
  }

  /// `POST /api/preferences/style-guards`
  Future<int> updateStyleGuardMask(int guardMask) async {
    final json = await postJsonMap(
      '/api/preferences/style-guards',
      body: <String, dynamic>{'guard_mask': guardMask},
    );
    return jsonIntOr(json['guard_mask'], guardMask);
  }

  /// `POST /api/preferences/topics`
  Future<Map<String, String>> updateTopicPreference({
    required String topic,
    required String state,
  }) async {
    final json = await postJsonMap(
      '/api/preferences/topics',
      body: <String, dynamic>{'topic': topic, 'state': state},
    );
    return _stringMap(jsonMap(json['preferences']));
  }

  /// `POST /api/preferences/styles`
  Future<Map<String, String>> updateStylePreference({
    required String style,
    required String state,
  }) async {
    final json = await postJsonMap(
      '/api/preferences/styles',
      body: <String, dynamic>{'style': style, 'state': state},
    );
    return _stringMap(jsonMap(json['preferences']));
  }

  /// `POST /api/preferences/ranking`
  Future<Map<String, dynamic>> updateRankingPreferences({
    String? preset,
    Map<String, dynamic>? overrides,
    bool reset = false,
    bool resetImplicit = false,
    bool resetImplicitOnly = false,
    String? scope,
  }) async {
    final body = <String, dynamic>{
      if (preset != null && preset.trim().isNotEmpty) 'preset': preset.trim(),
      if (overrides != null) 'overrides': overrides,
      if (reset) 'reset': true,
      if (resetImplicit) 'reset_implicit': true,
      if (resetImplicitOnly) 'reset_implicit_only': true,
      if (scope != null && scope.trim().isNotEmpty) 'scope': scope.trim(),
    };
    return postJsonMap('/api/preferences/ranking', body: body);
  }

  // ---------------------------------------------------------------------------
  // B10: Public Changelog
  // ---------------------------------------------------------------------------

  /// `GET /api/changelog`
  Future<ChangelogResponse> fetchChangelog() async {
    final raw = await getRawJson('/api/changelog');
    if (raw is List) {
      return ChangelogResponse.fromJson(<String, dynamic>{'releases': raw});
    }
    final map = jsonMap(raw) ?? const <String, dynamic>{};
    return ChangelogResponse.fromJson(map);
  }

  static Map<String, dynamic> _cleanMap(Map<String, dynamic> raw) {
    final out = <String, dynamic>{};
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value == null) continue;
      if (value is String && value.trim().isEmpty) continue;
      out[entry.key] = value;
    }
    return out;
  }

  static Map<String, String> _stringMap(Map<String, dynamic>? raw) {
    if (raw == null) return const <String, String>{};
    final out = <String, String>{};
    for (final entry in raw.entries) {
      final v = jsonString(entry.value);
      if (v != null && v.isNotEmpty) {
        out[entry.key] = v;
      }
    }
    return out;
  }

  static String _inferImageMimeType(String filename) {
    final lower = filename.trim().toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    return 'image/jpeg';
  }
}
