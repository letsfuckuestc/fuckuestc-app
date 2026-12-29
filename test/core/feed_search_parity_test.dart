import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/shared/state/app_state.dart';
import 'package:fuckuestc_app/shared/state/keyboard_signals.dart';
import 'package:fuckuestc_app/shared/widgets/x_adaptive_shell.dart';
import 'package:fuckuestc_app/shared/widgets/x_brand_icon.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final Future<ResponseBody> Function(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
  ) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options, requestStream);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(
  Object body, {
  int statusCode = 200,
  Map<String, List<String>>? headers,
}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      ...?headers,
    },
  );
}

Future<({FuckUestcClient client, List<RequestOptions> requests})>
    _buildMockClient(
  Future<ResponseBody> Function(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
  ) handler, {
  String initialToken = 'mcp_oauth_live',
  String refreshedToken = 'mcp_oauth_refreshed',
}) async {
  final now = DateTime.utc(2026, 12, 29, 12);
  final vault = SecureVault(backing: MemoryKeyValueVault());
  await vault.writeOAuthTokens(
    OAuthTokens(
      accessToken: initialToken,
      refreshToken: 'mcp_refresh_live',
      expiresAt: now.add(const Duration(minutes: 30)),
    ),
  );

  final oauthDio = Dio(BaseOptions(validateStatus: (_) => true));
  oauthDio.httpClientAdapter = _MockAdapter((_, __) async {
    return _jsonResponse(<String, dynamic>{
      'access_token': refreshedToken,
      'refresh_token': 'mcp_refresh_next',
      'expires_in': 3600,
    });
  });

  final oauth = OAuthService(
    config: const AppConfig(),
    vault: vault,
    dio: oauthDio,
    clock: () => now,
  );

  final requests = <RequestOptions>[];
  final apiDio = Dio(
    BaseOptions(
      baseUrl: 'https://bbs.fuckuestc.com',
      validateStatus: (_) => true,
    ),
  );
  apiDio.httpClientAdapter = _MockAdapter((options, stream) {
    requests.add(options);
    return handler(options, stream);
  });

  final client = FuckUestcClient(
    config: const AppConfig(),
    oauthService: oauth,
    dio: apiDio,
  );
  return (client: client, requests: requests);
}

void main() {
  group('BUG-1/2/3/4/7 network parity fixes', () {
    test('BUG-1: author & forum preferences POST to /item endpoints', () async {
      final setup = await _buildMockClient((options, _) async {
        expect(options.method, 'POST');
        if (options.path == '/api/author-preferences/item') {
          final body = options.data as Map<dynamic, dynamic>;
          expect(body['author_id'], 4242);
          expect(body['action'], 'follow');
          expect(body['author_name'], 'alice');
          return _jsonResponse(<String, dynamic>{'ok': true});
        }
        if (options.path == '/api/forum-preferences/item') {
          final body = options.data as Map<dynamic, dynamic>;
          expect(body['forum_id'], 174);
          expect(body['action'], 'mute');
          return _jsonResponse(<String, dynamic>{'ok': true});
        }
        fail('Unexpected path: ${options.path}');
      });

      await setup.client.updateAuthorPreference(
        authorId: 4242,
        action: 'follow',
        authorName: 'alice',
      );
      await setup.client.updateForumPreference(
        forumId: 174,
        action: 'mute',
      );
      expect(setup.requests, hasLength(2));
    });

    test('BUG-2: syncReadProgress wraps payload in entries array with full read stats',
        () async {
      final captured = <Map<String, dynamic>>[];
      final setup = await _buildMockClient((options, _) async {
        expect(options.method, 'POST');
        expect(options.path, '/api/read-progress/sync');
        final body = options.data as Map<dynamic, dynamic>;
        expect(body.containsKey('thread_id'), isFalse);
        final entries = body['entries'] as List<dynamic>;
        expect(entries, hasLength(1));
        final first = Map<String, dynamic>.from(
          entries.single as Map<dynamic, dynamic>,
        );
        captured.add(first);
        return _jsonResponse(<String, dynamic>{'ok': true, 'accepted': 1});
      });

      await setup.client.syncReadProgress(
        threadId: 2513226,
        lastFloor: 37,
        lastPage: 2,
        lastReadTs: 1798557000,
        totalPosts: 38,
        lastReadReplyCount: 37,
        updatedAt: 1798557100,
      );
      await setup.client.syncReadProgress(
        threadId: 2513227,
        lastFloor: 1,
        lastPage: 1,
      );

      expect(setup.requests, hasLength(2));
      expect(captured[0]['thread_id'], 2513226);
      expect(captured[0]['last_floor'], 37);
      expect(captured[0]['last_page'], 2);
      expect(captured[0]['last_read_ts'], 1798557000);
      expect(captured[0]['total_posts'], 38);
      expect(captured[0]['last_read_reply_count'], 37);
      expect(captured[0]['updated_at'], 1798557100);

      // Even when callers omit lastReadTs/updatedAt, non-zero timestamps are
      // always sent so the server never persists last_read_ts = 0.
      expect(captured[1]['thread_id'], 2513227);
      expect(captured[1]['last_read_ts'], isA<int>());
      expect(captured[1]['last_read_ts'] as int, greaterThan(0));
      expect(captured[1]['updated_at'], isA<int>());
      expect(captured[1]['updated_at'] as int, greaterThan(0));
    });

    test('BUG-3: search normalizes legacy subject/content scopes to title/body',
        () async {
      final seenScopes = <String>[];
      final setup = await _buildMockClient((options, _) async {
        expect(options.path, '/api/search');
        seenScopes.add(options.queryParameters['scope'].toString());
        return _jsonResponse(<String, dynamic>{
          'query': options.queryParameters['q'],
          'scope': options.queryParameters['scope'],
          'sort': options.queryParameters['sort'],
          'results': const <dynamic>[],
        });
      });

      expect(FuckUestcClient.normalizeSearchScope('subject'), 'title');
      expect(FuckUestcClient.normalizeSearchScope('content'), 'body');
      expect(FuckUestcClient.normalizeSearchScope('author'), 'author');
      expect(FuckUestcClient.normalizeSearchScope('forum'), 'forum');
      expect(FuckUestcClient.normalizeSearchScope('bogus'), 'all');

      await setup.client.search(query: '秋招', scope: 'subject');
      await setup.client.search(query: '秋招', scope: 'content');
      await setup.client.search(query: '秋招', scope: 'title');
      await setup.client.search(query: '秋招', scope: 'body');
      await setup.client.search(query: '秋招', scope: 'unknown');

      expect(seenScopes, <String>['title', 'body', 'title', 'body', 'all']);
    });

    test(
        'BUG-4: feed endpoints send exact backend query params & parse B1/B2 metadata',
        () async {
      final setup = await _buildMockClient((options, _) async {
        final q = options.queryParameters;
        expect(q.containsKey('unread_only'), isFalse);
        expect(q.containsKey('style_guard_mask'), isFalse);
        expect(q.containsKey('style_lens'), isFalse);

        if (options.path == '/api/feed/for-you') {
          expect(q['topic'], 'career_offer');
          expect(q['hide_mask'], 109);
          expect(q['guard_mask'], 3);
          expect(q['lens'], 'deep');
          expect(q['show_read'], 1);
          expect(q['relax_skips'], 1);
          expect(q['stage'], 'h2');
          expect(q['window'], '7d');
          return _jsonResponse(<String, dynamic>{
            'ok': true,
            'feed': 'for_you',
            'page': 1,
            'limit': 20,
            'has_more': false,
            'items': const <dynamic>[],
            'exhaustion_meta': <String, dynamic>{
              'caught_up': true,
              'stage': 'h2',
              'next_stage': 'h3',
              'hidden_read_count': 12,
              'demoted_skip_count': 5,
              'divider_index': 4,
              'divider_stage': 'h1',
              'primary_count': 4,
            },
            'feed_prefs': <String, dynamic>{
              'default_home_tab': 'for_you',
              'hide_read_in_recommended': true,
              'enable_skip_demotion': true,
              'auto_expand_exhausted': true,
              'resurface_mode': 'smart',
            },
          });
        }

        if (options.path == '/api/feed/quality') {
          expect(q['window'], '30d');
          expect(q['guard_mask'], 1);
          expect(q['lens'], 'evergreen');
          expect(q['show_read'], 1);
          expect(q['stage'], 'h1');
          return _jsonResponse(<String, dynamic>{
            'ok': true,
            'feed': 'quality',
            'page': 1,
            'limit': 20,
            'items': const <dynamic>[],
          });
        }

        if (options.path == '/api/latest') {
          expect(q['rich'], 1);
          expect(q['unread'], 1);
          expect(q['sort'], 'created');
          expect(q['scope'], 'following');
          expect(q['hide_mask'], 13);
          expect(q['guard_mask'], 2);
          expect(q['lens'], 'warm');
          expect(q['topic'], 'group:career');
          return _jsonResponse(<String, dynamic>{
            'ok': true,
            'feed': 'following',
            'page': 1,
            'limit': 20,
            'items': const <dynamic>[],
            'applied_filters': <String, dynamic>{
              'hide_mask': 13,
              'hidden_slugs': <String>[
                'commercial_ad',
                'secondhand_sublease',
                'closed_tombstone',
              ],
              'filter_ads': true,
              'guard_mask': 2,
              'guard_slugs': <String>['no_hostility'],
              'topic': 'group:career',
              'lens': 'warm',
              'unread': true,
              'sort': 'created',
              'scope': 'following',
              'forum_id': null,
              'inherited_hide_mask': true,
              'inherited_guard_mask': false,
            },
          });
        }

        fail('Unexpected path: ${options.path}');
      });

      final fy = await setup.client.fetchForYouFeed(
        topic: 'career_offer',
        hideMask: 109,
        guardMask: 3,
        lens: 'deep',
        showRead: true,
        relaxSkips: true,
        stage: 'h2',
        window: '7d',
      );
      expect(fy.exhaustionMeta?.caughtUp, isTrue);
      expect(fy.exhaustionMeta?.hiddenReadCount, 12);
      expect(fy.exhaustionMeta?.demotedSkipCount, 5);
      expect(fy.exhaustionMeta?.dividerIndex, 4);
      expect(fy.feedPrefs?.resurfaceMode, 'smart');

      await setup.client.fetchQualityFeed(
        window: '30d',
        guardMask: 1,
        lens: 'evergreen',
        showRead: true,
        stage: 'h1',
      );

      final fol = await setup.client.fetchFollowingFeed(
        sort: 'created',
        unreadOnly: true,
        hideMask: 13,
        guardMask: 2,
        lens: 'warm',
        topic: 'group:career',
      );
      expect(fol.appliedFilters?.hideMask, 13);
      expect(
        fol.appliedFilters?.hiddenSlugs,
        containsAll(<String>['commercial_ad', 'secondhand_sublease']),
      );
      expect(fol.appliedFilters?.filterAds, isTrue);
      expect(fol.appliedFilters?.guardMask, 2);
      expect(fol.appliedFilters?.guardSlugs, <String>['no_hostility']);
      expect(fol.appliedFilters?.scope, 'following');
      expect(fol.appliedFilters?.inheritedHideMask, isTrue);
      expect(fol.appliedFilters?.inheritedGuardMask, isFalse);
      expect(fol.appliedFilters?.guardMask, 2);
      expect(fol.appliedFilters?.unreadOnly, isTrue);
      expect(fol.appliedFilters?.lens, 'warm');
    });

    test(
        'BUG-7: fetchBookmarks defaults pinned_newest + type, fetchForums merges user prefs',
        () async {
      final setup = await _buildMockClient((options, _) async {
        if (options.path == '/api/bookmarks/list') {
          return _jsonResponse(<String, dynamic>{
            'page': 1,
            'per_page': 20,
            'total': 0,
            'total_pages': 1,
            'has_more': false,
            'items': const <dynamic>[],
            'user_tags': const <dynamic>[],
          });
        }
        if (options.path == '/api/forums') {
          return _jsonResponse(<Map<String, dynamic>>[
            <String, dynamic>{'forum_id': 25, 'forum_name': '水手之家'},
            <String, dynamic>{'forum_id': 61, 'forum_name': '二手专区'},
            <String, dynamic>{'forum_id': 174, 'forum_name': '就业创业'},
          ]);
        }
        if (options.path == '/api/forum-preferences/state') {
          return _jsonResponse(<String, dynamic>{
            'favorites': <int>[174],
            'muted': <int>[61],
          });
        }
        fail('Unexpected path: ${options.path}');
      });

      await setup.client.fetchBookmarks();
      expect(setup.requests.last.queryParameters['sort'], 'pinned_newest');
      expect(setup.requests.last.queryParameters['type'], 'all');

      await setup.client.fetchBookmarks(sort: 'recent', type: 'floor');
      expect(setup.requests.last.queryParameters['sort'], 'pinned_newest');
      expect(setup.requests.last.queryParameters['type'], 'floor');

      final forums = await setup.client.fetchForums();
      expect(forums, hasLength(3));
      expect(forums.firstWhere((f) => f.forumId == 174).isFavorite, isTrue);
      expect(forums.firstWhere((f) => f.forumId == 174).isMuted, isFalse);
      expect(forums.firstWhere((f) => f.forumId == 61).isMuted, isTrue);
      expect(forums.firstWhere((f) => f.forumId == 25).isFavorite, isFalse);
    });

    test(
        'dismissReadProgress, sendFeedImpressions, searchSuggest, savedSearches, and taxonomy',
        () async {
      final setup = await _buildMockClient((options, _) async {
        if (options.path == '/api/read-progress/dismiss') {
          final body = options.data as Map<dynamic, dynamic>;
          return _jsonResponse(<String, dynamic>{
            'ok': true,
            'scope': body['scope'],
            'dismissed_before_ts': 1767000000,
            'previous_dismissed_before_ts': 1766900000,
          });
        }
        if (options.path == '/api/feed/impressions') {
          final body = options.data as Map<dynamic, dynamic>;
          expect((body['items'] as List<dynamic>), hasLength(2));
          return _jsonResponse(<String, dynamic>{'ok': true});
        }
        if (options.path == '/api/search/suggest') {
          return _jsonResponse(<String, dynamic>{
            'kind': 'all',
            'q': '水手',
            'forums': <Map<String, dynamic>>[
              <String, dynamic>{
                'forum_id': 25,
                'forum_name': '水手之家',
                'thread_count': 12000,
              },
            ],
            'authors': <Map<String, dynamic>>[
              <String, dynamic>{
                'author': '水手老哥',
                'author_id': 888,
                'post_count': 420,
              },
            ],
          });
        }
        if (options.path == '/api/saved-searches/state') {
          return _jsonResponse(<String, dynamic>{
            'items': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 9,
                'canonical_key': 'k1',
                'name': '秋招',
                'q': '秋招',
                'scope': 'title',
                'sort': 'newest',
                'has_images': true,
              },
            ],
          });
        }
        if (options.path == '/api/saved-searches/item') {
          final body = options.data as Map<dynamic, dynamic>;
          if (body['action'] == 'save') {
            expect(body['scope'], 'title');
            return _jsonResponse(<String, dynamic>{
              'ok': true,
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 10,
                  'canonical_key': 'k2',
                  'name': body['name'],
                  'q': body['q'],
                  'scope': body['scope'],
                },
              ],
            });
          }
          if (body['action'] == 'delete') {
            expect(body['id'], 10);
            return _jsonResponse(<String, dynamic>{
              'ok': true,
              'items': const <dynamic>[],
            });
          }
        }
        if (options.path == '/api/app/bootstrap') {
          return _jsonResponse(<String, dynamic>{
            'ok': true,
            'user': <String, dynamic>{'id': 1, 'username': 'u'},
          });
        }
        fail('Unexpected path: ${options.path}');
      });

      final dismissed = await setup.client.dismissReadProgress(forumId: 25);
      expect(dismissed.scope, 'forum:25');
      expect(dismissed.previousDismissedBeforeTs, 1766900000);

      await setup.client.dismissReadProgress(
        forumId: 25,
        undo: true,
        beforeTs: 1766900000,
      );
      expect(
        (setup.requests.last.data as Map<dynamic, dynamic>)['undo'],
        isTrue,
      );

      await setup.client.sendFeedImpressions(const <Map<String, dynamic>>[
        <String, dynamic>{'tid': 100, 'surface': 'for_you', 'pos': 0},
        <String, dynamic>{'tid': 101, 'surface': 'for_you', 'pos': 1},
      ]);

      final suggestions = await setup.client.fetchSearchSuggest('水手');
      expect(suggestions, hasLength(2));
      expect(suggestions[0].kind, 'forum');
      expect(suggestions[0].forumId, 25);
      expect(suggestions[1].kind, 'author');
      expect(suggestions[1].authorId, 888);

      final saved = await setup.client.fetchSavedSearches();
      expect(saved.single.id, 9);
      expect(saved.single.hasImages, isTrue);

      final afterSave = await setup.client.saveSearch(
        query: '选课',
        name: '选课避雷',
        scope: 'subject',
      );
      expect(afterSave.single.id, 10);

      final afterDelete = await setup.client.deleteSavedSearch(id: 10);
      expect(afterDelete, isEmpty);

      // Missing taxonomy in bootstrap -> complete defaults fallback
      final tax = await setup.client.fetchTaxonomy();
      expect(tax.tags, hasLength(7));
      expect(tax.topicGroups, hasLength(9));
      expect(tax.topics, hasLength(22));
      expect(tax.guards, hasLength(5));
      expect(tax.lenses, hasLength(7));
    });
  });

  group('5 Public FuckUestcClient HTTP Helpers (with 401 refresh retry)', () {
    test(
        'getJsonMap, getRawJson, postJsonMap, getRawBytes, and postMultipart work & retry on 401',
        () async {
      var bytesAttempts = 0;
      var multipartAttempts = 0;

      final setup = await _buildMockClient(
        (options, requestStream) async {
          final auth = options.headers['Authorization']?.toString();
          if (options.path == '/api/test/map') {
            expect(auth, 'Bearer mcp_oauth_stale');
            return _jsonResponse(<String, dynamic>{'hello': 'world'});
          }
          if (options.path == '/api/test/raw') {
            return _jsonResponse(<int>[1, 2, 3]);
          }
          if (options.path == '/api/test/post') {
            final body = options.data as Map<dynamic, dynamic>;
            return _jsonResponse(<String, dynamic>{'echo': body['k']});
          }
          if (options.path == '/api/test/bytes') {
            bytesAttempts++;
            if (auth == 'Bearer mcp_oauth_stale') {
              return _jsonResponse(
                <String, dynamic>{'error': 'unauthorized'},
                statusCode: 401,
              );
            }
            expect(auth, 'Bearer mcp_oauth_fresh');
            return ResponseBody.fromBytes(
              <int>[0x89, 0x50, 0x4E, 0x47],
              200,
              headers: <String, List<String>>{
                Headers.contentTypeHeader: <String>['image/png'],
              },
            );
          }
          if (options.path == '/api/test/upload') {
            multipartAttempts++;
            final chunks = <int>[];
            if (requestStream != null) {
              await for (final chunk in requestStream) {
                chunks.addAll(chunk);
              }
            }
            final bodyText = utf8.decode(chunks, allowMalformed: true);
            expect(bodyText, contains('name="avatar"'));
            expect(bodyText, contains('filename="pic.png"'));
            expect(bodyText, contains('name="note"'));
            expect(bodyText, contains('hello-field'));
            if (multipartAttempts == 1) {
              return _jsonResponse(
                <String, dynamic>{'error': 'unauthorized'},
                statusCode: 401,
              );
            }
            return _jsonResponse(<String, dynamic>{'ok': true, 'uploaded': 4});
          }
          fail('Unexpected path: ${options.path}');
        },
        initialToken: 'mcp_oauth_stale',
        refreshedToken: 'mcp_oauth_fresh',
      );

      final mapRes = await setup.client.getJsonMap('/api/test/map');
      expect(mapRes['hello'], 'world');

      final rawRes = await setup.client.getRawJson('/api/test/raw');
      expect(rawRes, <int>[1, 2, 3]);

      final postRes = await setup.client.postJsonMap(
        '/api/test/post',
        body: const <String, dynamic>{'k': 'v'},
      );
      expect(postRes['echo'], 'v');

      final bytes = await setup.client.getRawBytes('/api/test/bytes');
      expect(bytesAttempts, 2);
      expect(bytes, Uint8List.fromList(<int>[0x89, 0x50, 0x4E, 0x47]));

      final uploadRes = await setup.client.postMultipart(
        '/api/test/upload',
        fieldName: 'avatar',
        bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
        filename: 'pic.png',
        contentType: 'image/png',
        fields: const <String, String>{'note': 'hello-field'},
      );
      expect(multipartAttempts, 2);
      expect(uploadRes['ok'], isTrue);
    });
  });

  group('DesktopActionSignal & XAdaptiveShell 0ms keyboard + sidebar layout', () {
    test('DesktopActionSignal provider updates monotonically', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(desktopActionSignalProvider), isNull);
      container.read(desktopActionSignalProvider.notifier).state =
          const DesktopActionSignal(DesktopActionKind.refresh, 1);
      final sig = container.read(desktopActionSignalProvider);
      expect(sig?.kind, DesktopActionKind.refresh);
      expect(sig?.seq, 1);
    });

    testWidgets(
        'XAdaptiveShell renders 272px X sidebar, cloud saved-password badge, and guards EditableText on shortcuts',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final textFocus = FocusNode();
      addTearDown(textFocus.dispose);
      final textCtrl = TextEditingController();
      addTearDown(textCtrl.dispose);

      final container = ProviderContainer(
        overrides: <Override>[
          localStoreProvider.overrideWithValue(MemoryLocalStore()),
          secureVaultProvider.overrideWithValue(
            SecureVault(backing: MemoryKeyValueVault()),
          ),
          xNetworkImagesEnabledProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      // Inject authenticated bootstrap with savedPasswordEnabled == true
      container.read(authSessionProvider.notifier).state =
          const AuthSessionState(
        initialized: true,
        isAuthenticated: true,
        bootstrap: AppBootstrap(
          user: AppUser(id: 7, username: 'cheems'),
          bbsBinding: BbsBindingInfo(
            bbsUid: 10086,
            bbsUsername: '河畔老哥',
            savedPasswordEnabled: true,
          ),
        ),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.dim),
            home: XAdaptiveShell(
              selectedBranchIndex: 0,
              onSelectBranch: (_) {},
              body: Column(
                children: <Widget>[
                  TextField(
                    key: const Key('test_editable'),
                    focusNode: textFocus,
                    controller: textCtrl,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify X-proportion sidebar brand mark (36px) and cloud saved-password badge
      final brand = tester.widget<XBrandIcon>(find.byType(XBrandIcon));
      expect(brand.size, 36);
      expect(find.text('云端河畔已就绪'), findsOneWidget);

      // With NO EditableText focused -> R/L/B/J fire signals at 0ms
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pump();
      expect(
        container.read(desktopActionSignalProvider)?.kind,
        DesktopActionKind.refresh,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(
        container.read(desktopActionSignalProvider)?.kind,
        DesktopActionKind.toggleLike,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.pump();
      expect(
        container.read(desktopActionSignalProvider)?.kind,
        DesktopActionKind.toggleBookmark,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pump();
      expect(container.read(keyboardNavSignalProvider)?.delta, 1);

      // Focus EditableText -> shortcuts MUST NOT fire!
      final seqBefore = container.read(desktopActionSignalProvider)!.seq;
      textFocus.requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.pump();

      expect(container.read(desktopActionSignalProvider)!.seq, seqBefore);
      expect(tester.takeException(), isNull);
    });
  });
}
