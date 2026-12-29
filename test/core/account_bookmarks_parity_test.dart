import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/app.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/core/network/account_parity_api.dart';
import 'package:fuckuestc_app/features/bookmarks/bookmarks_screen.dart';
import 'package:fuckuestc_app/features/hepan_connect/hepan_connect_screen.dart';
import 'package:fuckuestc_app/features/settings/changelog_screen.dart';
import 'package:fuckuestc_app/features/settings/preferences_sections.dart';
import 'package:fuckuestc_app/shared/state/app_state.dart';
import 'package:fuckuestc_app/shared/widgets/x_toast.dart';

class _CapturedRequest {
  _CapturedRequest({
    required this.method,
    required this.path,
    required this.queryParameters,
    required this.data,
    required this.headers,
  });

  final String method;
  final String path;
  final Map<String, dynamic> queryParameters;
  final dynamic data;
  final Map<String, dynamic> headers;
}

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResp(Object body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
    },
  );
}

Future<({FuckUestcClient client, List<_CapturedRequest> requests})>
    _buildMockClient(
  Future<ResponseBody> Function(RequestOptions options) handler,
) async {
  final requests = <_CapturedRequest>[];
  final vault = SecureVault(backing: MemoryKeyValueVault());
  await vault.writeOAuthTokens(
    OAuthTokens(
      accessToken: 'mcp_oauth_test_token',
      refreshToken: 'mcp_refresh_test_token',
      expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
    ),
  );
  const config = AppConfig();
  final oauth = OAuthService(config: config, vault: vault);
  final dio = Dio(
    BaseOptions(
      baseUrl: config.normalizedBbsOrigin,
      validateStatus: (s) => s != null && s < 600,
    ),
  )..httpClientAdapter = _MockAdapter((options) async {
      requests.add(
        _CapturedRequest(
          method: options.method,
          path: options.path,
          queryParameters: Map<String, dynamic>.from(options.queryParameters),
          data: options.data,
          headers: Map<String, dynamic>.from(options.headers),
        ),
      );
      return handler(options);
    });
  final client = FuckUestcClient(
    config: config,
    oauthService: oauth,
    dio: dio,
  );
  return (client: client, requests: requests);
}

void main() {
  group('B8 Cloud Hepan Binding & Double-Confirmation Safety Gate', () {
    test('rejects savePassword=true when confirmSavePassword is false without HTTP call',
        () async {
      final setup = await _buildMockClient((_) async => _jsonResp(<String, dynamic>{}));

      await expectLater(
        setup.client.bindAppBbsAccount(
          bbsUsername: 'alice',
          bbsPassword: 'secret',
          savePassword: true,
        ),
        throwsA(
          isA<FuckUestcApiException>().having(
            (e) => e.code,
            'code',
            'CONFIRM_SAVE_PASSWORD_REQUIRED',
          ),
        ),
      );
      expect(setup.requests, isEmpty);
    });

    test('parses GET /api/app/bbs-binding and sends exact POST /visibility /clear-password /unbind payloads',
        () async {
      final setup = await _buildMockClient((options) async {
        if (options.path == '/api/app/bbs-binding' && options.method == 'GET') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'reply_enabled': true,
            'binding': <String, dynamic>{
              'bbs_uid': 10086,
              'bbs_username': 'hepan_alice',
              'show_bbs_account': true,
              'cred_status': 'valid',
              'saved_password_enabled': true,
            },
          });
        }
        if (options.path == '/api/app/bbs-binding' &&
            options.method == 'POST') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'binding': <String, dynamic>{
              'bbs_uid': 10086,
              'bbs_username': 'hepan_alice',
              'show_bbs_account': false,
              'cred_status': 'valid',
              'saved_password_enabled': true,
            },
          });
        }
        if (options.path == '/api/app/bbs-binding/visibility') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'binding': <String, dynamic>{
              'bbs_uid': 10086,
              'bbs_username': 'hepan_alice',
              'show_bbs_account': true,
              'saved_password_enabled': true,
            },
          });
        }
        if (options.path == '/api/app/bbs-binding/clear-password') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'cleared': true,
            'binding': <String, dynamic>{
              'bbs_uid': 10086,
              'bbs_username': 'hepan_alice',
              'show_bbs_account': true,
              'saved_password_enabled': false,
            },
          });
        }
        if (options.path == '/api/app/bbs-binding/unbind') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'unbound': true,
            'binding': null,
          });
        }
        return _jsonResp(<String, dynamic>{'error': 'not_found'}, statusCode: 404);
      });

      final status = await setup.client.fetchAppBbsBinding();
      expect(status.isBound, isTrue);
      expect(status.binding!.bbsUid, 10086);
      expect(status.binding!.savedPasswordEnabled, isTrue);
      expect(status.binding!.hasServerSession, isTrue);

      final bound = await setup.client.bindAppBbsAccount(
        bbsUsername: 'hepan_alice',
        bbsPassword: 'pw_value',
        savePassword: true,
        confirmSavePassword: true,
        showPublicBinding: false,
      );
      expect(bound.binding!.showBbsAccount, isFalse);
      final bindBody = setup.requests[1].data as Map<String, dynamic>;
      expect(bindBody['bbs_username'], 'hepan_alice');
      expect(bindBody['bbs_password'], 'pw_value');
      expect(bindBody['save_password'], isTrue);
      expect(bindBody['confirm_save_password'], isTrue);
      expect(bindBody['show_public_binding'], isFalse);
      expect(bindBody['show_bbs_account'], isFalse);

      final vis = await setup.client.setAppBbsBindingVisibility(true);
      expect(vis!.showBbsAccount, isTrue);
      final visBody = setup.requests[2].data as Map<String, dynamic>;
      expect(visBody['show_bbs_account'], isTrue);

      final cleared = await setup.client.clearAppBbsSavedPassword();
      expect(cleared!.savedPasswordEnabled, isFalse);

      await setup.client.unbindAppBbsAccount();
      expect(setup.requests.last.path, '/api/app/bbs-binding/unbind');
    });
  });

  group('B9 Profile Editing & B10 Changelog', () {
    test('updates username, uploads multipart avatar with field avatar, clears avatar, and parses B10 changelog',
        () async {
      final setup = await _buildMockClient((options) async {
        if (options.path == '/api/app/profile/username') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'username': 'new_cheems',
          });
        }
        if (options.path == '/api/app/profile/avatar') {
          expect(options.data, isA<FormData>());
          final form = options.data as FormData;
          expect(form.files.any((f) => f.key == 'avatar'), isTrue);
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'avatar_version': 3,
            'avatar_url': '/account/avatar/42?v=3',
          });
        }
        if (options.path == '/api/app/profile/avatar/clear') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'cleared': true,
            'avatar_url': '',
          });
        }
        if (options.path == '/api/changelog') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'releases': <Map<String, dynamic>>[
              <String, dynamic>{
                'date': '2026-12-29',
                'title': '原生端全量 Web 对齐',
                'summary': '覆盖收藏、历史、绑定、资料编辑与缓存管理',
                'items': <String>['支持云端河畔密码二次确认', '支持持久化图片缓存清零'],
              },
            ],
          });
        }
        return _jsonResp(<String, dynamic>{}, statusCode: 404);
      });

      final nextName = await setup.client.updateProfileUsername('  new_cheems ');
      expect(nextName, 'new_cheems');
      expect(
        (setup.requests[0].data as Map<String, dynamic>)['username'],
        'new_cheems',
      );

      final avatarUrl = await setup.client.uploadProfileAvatar(
        bytes: Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47]),
        filename: 'me.png',
      );
      expect(avatarUrl, '/account/avatar/42?v=3');

      await setup.client.clearProfileAvatar();
      expect(setup.requests[2].path, '/api/app/profile/avatar/clear');

      final changelog = await setup.client.fetchChangelog();
      expect(changelog.releases, hasLength(1));
      expect(changelog.releases.first.date, '2026-12-29');
      expect(changelog.releases.first.items, hasLength(2));
    });
  });

  group('Bookmarks & Reading History Parity + B7 Clear All', () {
    test('sanitizes bookmark type/sort, supports remove+restore, bulk, tags & export',
        () async {
      final setup = await _buildMockClient((options) async {
        if (options.path == '/api/bookmarks/list') {
          return _jsonResp(<String, dynamic>{
            'page': 2,
            'per_page': 20,
            'total': 25,
            'total_pages': 2,
            'has_more': false,
            'user_tags': <Map<String, dynamic>>[
              <String, dynamic>{'name': '求职', 'count': 4},
            ],
            'items': <Map<String, dynamic>>[
              <String, dynamic>{
                'thread_id': 2513226,
                'source_post_id': '41912102',
                'type': 'floor',
                'floor': 5,
                'subject': '秋招汇总',
                'pinned': true,
                'tags': <String>['求职'],
                'note': '重要',
              },
            ],
          });
        }
        if (options.path == '/api/bookmarks/remove') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'removed': true,
            'bookmark': <String, dynamic>{
              'thread_id': 2513226,
              'source_post_id': '41912102',
              'note': '重要',
              'pinned': true,
              'tags': <String>['求职'],
              'created_at': 1700000000,
              'updated_at': 1700000100,
            },
          });
        }
        if (options.path == '/api/bookmarks/restore') {
          return _jsonResp(<String, dynamic>{'ok': true, 'restored': true});
        }
        if (options.path == '/api/bookmarks/bulk') {
          return _jsonResp(<String, dynamic>{'ok': true, 'affected': 2});
        }
        if (options.path == '/bookmarks/export') {
          return ResponseBody.fromBytes(
            utf8.encode('# My Bookmarks\n- 秋招汇总\n'),
            200,
            headers: <String, List<String>>{
              Headers.contentTypeHeader: <String>['text/markdown; charset=utf-8'],
            },
          );
        }
        return _jsonResp(<String, dynamic>{}, statusCode: 404);
      });

      final list = await setup.client.fetchBookmarksParity(
        type: 'floor',
        sort: 'invalid_legacy_recent',
        tag: '求职',
        pinned: true,
        page: 2,
      );
      expect(list.items, hasLength(1));
      expect(setup.requests[0].queryParameters['type'], 'floor');
      expect(setup.requests[0].queryParameters['sort'], 'pinned_newest');
      expect(setup.requests[0].queryParameters['pinned'], 1);

      final snap = await setup.client.removeBookmark(
        threadId: 2513226,
        sourcePostId: '41912102',
      );
      expect(snap, isNotNull);
      expect(snap!.note, '重要');

      await setup.client.restoreBookmark(snap);
      final restoreBody = setup.requests[2].data as Map<String, dynamic>;
      expect(restoreBody['thread_id'], 2513226);
      expect(restoreBody['source_post_id'], '41912102');
      expect(restoreBody['pinned'], isTrue);
      expect(restoreBody['tags'], <String>['求职']);

      await setup.client.bulkUpdateBookmarks(
        action: 'add_tags',
        items: const <({int threadId, String? sourcePostId})>[
          (threadId: 1001, sourcePostId: null),
          (threadId: 1002, sourcePostId: '999'),
        ],
        tags: const <String>['必看'],
      );
      final bulkBody = setup.requests[3].data as Map<String, dynamic>;
      expect(bulkBody['action'], 'add_tags');
      expect(bulkBody['tags'], <String>['必看']);

      final exported = await setup.client.exportBookmarksBytes(
        type: 'thread',
        sort: 'oldest',
      );
      expect(utf8.decode(exported), contains('# My Bookmarks'));
      expect(setup.requests[4].queryParameters['format'], 'markdown');
      expect(setup.requests[4].queryParameters['sort'], 'oldest');
    });

    test('history normalizes legacy unread filter, supports remove+restore and B7 clearAllHistory',
        () async {
      final setup = await _buildMockClient((options) async {
        if (options.path == '/api/history/list') {
          return _jsonResp(<String, dynamic>{
            'filter': 'all',
            'sort': 'recent',
            'page': 1,
            'per_page': 20,
            'total': 1,
            'total_pages': 1,
            'has_more': false,
            'items': <Map<String, dynamic>>[
              <String, dynamic>{
                'thread_id': 2513226,
                'subject': '秋招汇总',
                'last_floor': 12,
                'unread_replies': 3,
              },
            ],
          });
        }
        if (options.path == '/api/history/bulk') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'action': 'remove',
            'affected': 1,
            'removed_snapshots': <Map<String, dynamic>>[
              <String, dynamic>{
                'thread_id': 2513226,
                'last_floor': 12,
                'last_page': 1,
                'last_read_ts': 1700000500,
              },
            ],
          });
        }
        if (options.path == '/api/history/restore') {
          return _jsonResp(<String, dynamic>{'ok': true, 'restored': 1});
        }
        if (options.path == '/api/history/clear') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'action': 'clear_all',
            'cleared': 14,
            'affected': 14,
          });
        }
        return _jsonResp(<String, dynamic>{}, statusCode: 404);
      });

      await setup.client.fetchHistoryParity(filter: 'unread');
      expect(setup.requests[0].queryParameters['filter'], 'all');

      final snaps = await setup.client.bulkUpdateHistory(
        action: 'remove',
        threadIds: const <int>[2513226],
      );
      expect(snaps, hasLength(1));
      expect(snaps.first.threadId, 2513226);

      await setup.client.restoreHistoryEntries(snaps);
      final restoreBody = setup.requests[2].data as Map<String, dynamic>;
      expect((restoreBody['entries'] as List<dynamic>), hasLength(1));

      final cleared = await setup.client.clearAllHistory();
      expect(cleared, 14);
      expect(setup.requests[3].path, '/api/history/clear');
    });
  });

  group('Preferences & Author/Forum Moderation APIs', () {
    test('parses UserPreferencesState, AuthorPreferencesState & sends exact preference updates',
        () async {
      final setup = await _buildMockClient((options) async {
        if (options.path == '/api/preferences/state') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'hide_mask': 13,
            'default_hide_mask': 13,
            'style_guard_mask': 3,
            'topics': <String, dynamic>{'tech_ai': 'follow'},
            'styles': <String, dynamic>{'evergreen': 'more'},
            'effective_ranking': <String, dynamic>{
              'beta_weight': 0.9,
              'hide_read_in_recommended': true,
            },
            'implicit_profile': <String, dynamic>{
              'enabled': true,
              'total_clicks': 42.5,
              'top_topics': <String, dynamic>{'tech_ai': 1.85},
              'top_styles': <String, dynamic>{'evergreen': 0.24},
            },
          });
        }
        if (options.path == '/api/author-preferences/state') {
          return _jsonResp(<String, dynamic>{
            'followed_list': <Map<String, dynamic>>[
              <String, dynamic>{
                'author_id': 77,
                'author_name_snapshot': 'alice_dev',
              },
            ],
            'list': <Map<String, dynamic>>[
              <String, dynamic>{
                'author_id': 88,
                'author_name_snapshot': 'spam_bot',
              },
            ],
          });
        }
        if (options.path == '/api/preferences/tags') {
          return _jsonResp(<String, dynamic>{'ok': true, 'hide_mask': 45});
        }
        if (options.path == '/api/preferences/style-guards') {
          return _jsonResp(<String, dynamic>{'ok': true, 'guard_mask': 7});
        }
        if (options.path == '/api/author-preferences/item') {
          return _jsonResp(<String, dynamic>{'ok': true});
        }
        return _jsonResp(<String, dynamic>{'ok': true});
      });

      final prefs = await setup.client.fetchUserPreferencesState();
      expect(prefs.hideMask, 13);
      expect(prefs.styleGuardMask, 3);
      expect(prefs.topics['tech_ai'], 'follow');
      expect(prefs.styles['evergreen'], 'more');
      expect(prefs.rankingDouble('beta_weight', 0.5), 0.9);
      expect(prefs.implicitProfile.totalClicks, 42.5);
      expect(prefs.implicitProfile.topTopics['tech_ai'], 1.85);

      final authors = await setup.client.fetchAuthorPreferencesState();
      expect(authors.followedIds, <int>{77});
      expect(authors.mutedIds, <int>{88});
      expect(authors.followed.first.displayName, 'alice_dev');

      expect(await setup.client.updateTagHideMask(45), 45);
      expect(await setup.client.updateStyleGuardMask(7), 7);
      await setup.client.setAuthorPreferenceItem(
        authorId: 88,
        action: 'unmute',
      );
      expect(setup.requests.last.path, '/api/author-preferences/item');
    });
  });

  group('ReadingPreferences persistence & ProviderContainer state', () {
    test('persists fontScale, cardDensity & postsPerPage atomically to disk',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('reading_prefs_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final storeFile = File('${tmpDir.path}/reading_prefs_v1.json');
      final store = FileReadingPreferencesStore(file: storeFile);

      final container = ProviderContainer(
        overrides: <Override>[
          readingPreferencesStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(readingPreferencesProvider.notifier);
      await notifier.setFontScale(1.20);
      await notifier.setCardDensity(CardDensity.compact);
      await notifier.setPostsPerPage(30);

      expect(container.read(readingPreferencesProvider).fontScale, 1.20);
      expect(
        container.read(readingPreferencesProvider).cardDensity,
        CardDensity.compact,
      );
      expect(container.read(readingPreferencesProvider).postsPerPage, 30);

      // Re-open from disk and confirm full durability.
      final reloaded =
          await FileReadingPreferencesStore(file: storeFile).read();
      expect(reloaded.fontScale, 1.20);
      expect(reloaded.cardDensity, CardDensity.compact);
      expect(reloaded.postsPerPage, 30);

      // Clamping invariants.
      await notifier.setFontScale(5.0);
      expect(container.read(readingPreferencesProvider).fontScale, 1.35);
      await notifier.resetDefaults();
      expect(
        container.read(readingPreferencesProvider),
        const ReadingPreferences(),
      );
    });
  });

  group('Widget parity checks (Hepan cloud badge, Bookmarks/History, Changelog, MediaCacheStatsCard)',
      () {
    testWidgets(
        'HepanConnectScreen shows green saved-password status & double-confirm dialog on toggle',
        (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
            xNetworkImagesEnabledProvider.overrideWithValue(false),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.dim),
            home: XToastOverlay(
              child: Consumer(
                builder: (context, ref, _) {
                  final session = ref.watch(authSessionProvider);
                  if (!session.isDemoMode) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      final notifier = ref.read(authSessionProvider.notifier)
                        ..enterDemoMode()
                        ..updateBootstrapBinding(
                          const BbsBindingInfo(
                            bbsUid: 10086,
                            bbsUsername: 'cloud_sailor',
                            savedPasswordEnabled: true,
                            credStatus: 'valid',
                          ),
                        );
                      expect(notifier.mounted, isTrue);
                    });
                  }
                  return const HepanConnectScreen();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('服务端已保存河畔密码，可直接点赞/回复，免每台设备重登'),
        findsOneWidget,
      );

      // Toggle save-password switch -> double-confirmation dialog must pop up.
      final sw = find.byKey(const Key('x_cloud_save_password_switch'));
      await tester.ensureVisible(sw);
      await tester.tap(sw);
      await tester.pumpAndSettle();
      expect(find.text('确认保存河畔密码到服务端？'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_save_password_btn')));
      await tester.pumpAndSettle();
      expect(find.text('确认保存河畔密码到服务端？'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'BookmarksScreen exposes type tabs & removes duplicate unread history chip',
        (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
            xNetworkImagesEnabledProvider.overrideWithValue(false),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.dim),
            home: XToastOverlay(
              child: Consumer(
                builder: (context, ref, _) {
                  if (!ref.watch(authSessionProvider).isDemoMode) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      ref.read(authSessionProvider.notifier).enterDemoMode();
                    });
                  }
                  return const Scaffold(body: BookmarksScreen());
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('全部'), findsOneWidget);
      expect(find.text('主题'), findsOneWidget);
      expect(find.text('楼层'), findsOneWidget);

      await tester.tap(find.text('阅读历史'));
      await tester.pumpAndSettle();
      expect(find.text('全部历史'), findsOneWidget);
      expect(find.text('有新回复'), findsOneWidget);
      expect(find.text('未读完'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'ChangelogScreen renders releases and /changelog works inside persistent ShellRoute',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final router = buildAppRouter(initialLocation: '/changelog');
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
            xNetworkImagesEnabledProvider.overrideWithValue(false),
          ],
          child: FuckUestcApp(routerOverride: router),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(FuckUestcApp)),
      );
      container.read(authSessionProvider.notifier).enterDemoMode();
      await tester.pumpAndSettle();

      expect(find.byType(ChangelogScreen), findsOneWidget);
      expect(find.text('更新日志'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MediaCacheStatsCard renders real disk usage metrics cleanly',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            mediaCacheStatsProvider.overrideWith(
              (ref) async => const MediaCacheStats(
                avatarBytes: 12 * 1024 * 1024,
                mediaBytes: 28 * 1024 * 1024,
                avatarFileCount: 180,
                mediaFileCount: 64,
                negativeCacheEntries: 19,
              ),
            ),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.dim),
            home: const Scaffold(
              body: Padding(
                padding: EdgeInsets.all(16),
                child: MediaCacheStatsCard(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('40.0 MB'), findsOneWidget);
      expect(find.textContaining('180 个'), findsOneWidget);
      expect(find.textContaining('64 个'), findsOneWidget);
      expect(find.textContaining('19 条'), findsOneWidget);
      expect(find.text('清理图片与头像缓存'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
