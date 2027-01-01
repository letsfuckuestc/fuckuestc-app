import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:path/path.dart' as p;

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

ResponseBody _jsonResponse(Object body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
    },
  );
}

void main() {
  group('FileLocalStore durability & coalescing', () {
    test('persists preferences, caches, and pending_reaction_syncs atomically',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('fuckuestc_store_');
      try {
        final storeFile = File(p.join(tmpDir.path, 'store.json'));
        final store1 = FileLocalStore(file: storeFile);

        await store1.writeThemeMode(XThemeMode.lightsOut);
        await store1.writeAccentColor(XAccentColor.pink);
        await store1.writeProxyConfig(
          const DualProxyConfig(
            fuckuestc: ProxyEndpointConfig(
              mode: ProxyMode.custom,
              customUrl: 'socks5://127.0.0.1:1080',
            ),
          ),
        );

        final t0 = DateTime.utc(2026, 12, 29, 10);
        await store1.enqueueReactionSync(
          PendingReactionSync(
            threadId: 2513226,
            sourcePostId: '41912102',
            reaction: 'support',
            supportCount: 10,
            opposeCount: 0,
            createdAt: t0,
            nextAttemptAt: t0,
          ),
        );
        // Enqueueing same (tid, pid) coalesces to latest state!
        await store1.enqueueReactionSync(
          PendingReactionSync(
            threadId: 2513226,
            sourcePostId: '41912102',
            reaction: null,
            supportCount: 9,
            opposeCount: 0,
            createdAt: t0.add(const Duration(seconds: 2)),
            nextAttemptAt: t0.add(const Duration(seconds: 2)),
          ),
        );

        // Fresh instance reads persisted state from disk.
        final store2 = FileLocalStore(file: storeFile);
        expect(await store2.readThemeMode(), XThemeMode.lightsOut);
        expect(await store2.readAccentColor(), XAccentColor.pink);
        expect(
          (await store2.readProxyConfig()).fuckuestc.customUrl,
          'socks5://127.0.0.1:1080',
        );
        final pending = await store2.listPendingReactionSyncs();
        expect(pending.length, 1);
        expect(pending.single.reaction, isNull);
        expect(pending.single.supportCount, 9);

        // Concurrent cold reads MUST wait for disk hydration (never return defaults).
        final store3 = FileLocalStore(file: storeFile);
        final coldPair = await Future.wait<Object?>(<Future<Object?>>[
          store3.readThemeMode(),
          store3.readAccentColor(),
        ]);
        expect(coldPair[0], XThemeMode.lightsOut);
        expect(coldPair[1], XAccentColor.pink);

        // Exercise static Isolate.run JSON encoding path (`_threads.isNotEmpty`).
        const sampleThread = ThreadDetailResponse(
          thread: ThreadMeta(
            threadId: 2513226,
            forumId: 25,
            forumName: '水手之家',
            subject: 'Isolate 编码验证',
            author: 'tester',
          ),
          posts: <PostItem>[
            PostItem(
              sourcePostId: '1001',
              sequenceNo: 1,
              author: 'tester',
              content: 'ok',
            ),
          ],
          totalPosts: 1,
        );
        await store3.writeThreadCache(2513226, 1, sampleThread);
        final store4 = FileLocalStore(file: storeFile);
        expect((await store4.readThreadCache(2513226, 1))?.thread.subject,
            'Isolate 编码验证');

        // Revision guard: removing stale revision 1 must NOT delete newer revision.
        final revBefore = (await store4.listPendingReactionSyncs()).single.revision;
        await store4.removePendingReactionSync(
          2513226,
          '41912102',
          expectedRevision: revBefore - 1,
        );
        expect((await store4.listPendingReactionSyncs()).length, 1);
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });

    test('HepanDirectClient sanitizes anonymous posts in live post list (P0-1)',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeHepanSession(
        HepanDirectSession(
          bbsUid: 309110,
          bbsUsername: 'RealSecretUser',
          authorization: 'HEPAN_AUTH',
          cookie: 'v3hW_2132_auth=ok',
          refreshedAt: DateTime.utc(2026, 12, 29),
        ),
      );
      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.uestc.edu.cn',
          validateStatus: (_) => true,
        ),
      )..httpClientAdapter = _MockAdapter((_) async {
          return _jsonResponse(<String, dynamic>{
            'code': 0,
            'data': <String, dynamic>{
              'post_list': <Map<String, dynamic>>[
                <String, dynamic>{
                  'post_id': 99001,
                  'position': 2,
                  'author': 'RealSecretUser',
                  'author_id': 309110,
                  'avatar': 'https://bbs.uestc.edu.cn/avatar/309110',
                  'is_anonymous': 1,
                  'message': '匿名树洞内容',
                  'support': 3,
                  'oppose': 0,
                },
              ],
            },
          });
        });
      final client = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );
      final snap = await client.fetchLiveThreadPage(threadId: 2513226);
      expect(snap.posts, hasLength(1));
      final p = snap.posts.single;
      expect(p.isAnonymous, isTrue);
      expect(p.author, '匿名');
      expect(p.authorId, isNull);
      expect(p.avatarUrl, isNull);
    });
  });

  group('ReactionSyncWorker & ReactionCoordinator', () {
    Future<
        ({
          SecureVault vault,
          MemoryLocalStore store,
          ReactionSyncWorker worker,
          ReactionCoordinator coordinator,
        })> buildHarness({
      required Future<ResponseBody> Function(RequestOptions) hepanHandler,
      required Future<ResponseBody> Function(RequestOptions) bbsHandler,
      DateTime Function()? clock,
    }) async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeOAuthTokens(
        OAuthTokens(
          accessToken: 'mcp_oauth_live',
          expiresAt: DateTime.utc(2027),
        ),
      );
      await vault.writeHepanSession(
        HepanDirectSession(
          bbsUid: 1001,
          bbsUsername: 'main_user',
          authorization: 'HEPAN_AUTH',
          cookie: 'v3hW_2132_auth=ok',
          refreshedAt: DateTime.utc(2026, 12, 29),
        ),
      );

      final oauth = OAuthService(config: const AppConfig(), vault: vault);
      final bbsDio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.fuckuestc.com',
          validateStatus: (_) => true,
        ),
      )..httpClientAdapter = _MockAdapter(bbsHandler);
      final bbsClient = FuckUestcClient(
        config: const AppConfig(),
        oauthService: oauth,
        dio: bbsDio,
      );

      final hepanDio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.uestc.edu.cn',
          validateStatus: (_) => true,
        ),
      )..httpClientAdapter = _MockAdapter(hepanHandler);
      final hepanClient = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
        dio: hepanDio,
      );

      final store = MemoryLocalStore();
      final worker = ReactionSyncWorker(
        store: store,
        client: bbsClient,
        clock: clock,
      );
      final coordinator = ReactionCoordinator(
        vault: vault,
        hepanClient: hepanClient,
        fuckUestcClient: bbsClient,
        store: store,
        syncWorker: worker,
        clock: clock,
      );

      return (
        vault: vault,
        store: store,
        worker: worker,
        coordinator: coordinator,
      );
    }

    test('matched UID writes direct to Hepan and silently drains sync queue',
        () async {
      var syncCalls = 0;
      final h = await buildHarness(
        hepanHandler: (_) async =>
            _jsonResponse(<String, dynamic>{'code': 0, 'data': 0}),
        bbsHandler: (opts) async {
          if (opts.path == '/api/bbs/reactions/sync') {
            syncCalls++;
            return _jsonResponse(<String, dynamic>{'ok': true});
          }
          return _jsonResponse(<String, dynamic>{'ok': true});
        },
      );

      ReactionSnapshot? optimisticSeen;
      final result = await h.coordinator.toggleReaction(
        threadId: 2513226,
        postId: 41912102,
        support: true,
        current: const ReactionSnapshot(
          reaction: null,
          supportCount: 4,
          opposeCount: 0,
        ),
        boundBbsUid: 1001,
        boundBbsUsername: 'main_user',
        onOptimistic: (snap) => optimisticSeen = snap,
        triggerBackgroundDrain: false,
      );

      expect(optimisticSeen?.supportCount, 5);
      expect(result.isSuccess, isTrue);
      expect(result.snapshot.reaction, 'support');
      expect(result.snapshot.supportCount, 5);
      expect(result.syncedToFuckuestc, isTrue);
      expect((await h.store.listPendingReactionSyncs()).length, 1);

      // Strict ownership guard: worker defers boundBbsUid tasks until active identity matches.
      final guarded = await h.worker.drainOnce();
      expect(guarded.synced, 0);
      expect(guarded.deferred, 1);
      expect(syncCalls, 0);

      h.worker.setActiveIdentity(boundBbsUid: 1001);
      final summary = await h.worker.drainOnce();
      expect(summary.synced, 1);
      expect(syncCalls, 1);
      expect(await h.store.listPendingReactionSyncs(), isEmpty);
    });

    test('P0-01: direct-only and mismatch guards never fall back to cloud server',
        () async {
      var serverReactCalls = 0;
      var hepanStatus = 401;
      final h = await buildHarness(
        hepanHandler: (_) async => _jsonResponse(
          <String, dynamic>{'code': 401, 'message': 'unauthorized'},
          statusCode: hepanStatus,
        ),
        bbsHandler: (opts) async {
          if (opts.path == '/api/bbs/react') {
            serverReactCalls++;
            return _jsonResponse(<String, dynamic>{
              'ok': true,
              'status': 'added',
              'user_reaction': 'support',
              'support_count': 6,
              'oppose_count': 0,
            });
          }
          return _jsonResponse(<String, dynamic>{'ok': true});
        },
      );

      const before = ReactionSnapshot(
        reaction: null,
        supportCount: 5,
        opposeCount: 0,
      );
      ReactionSnapshot? rolledBack;

      // 1) Mismatched UID + allowDirectOnlyOnMismatch + allowServerFallback:
      // when direct Hepan expires (401), MUST NOT fall back to mismatched cloud binding!
      final mismatchExpired = await h.coordinator.toggleReaction(
        threadId: 2513226,
        postId: 41912102,
        support: true,
        current: before,
        boundBbsUid: 9999,
        boundBbsUsername: 'cloud_other',
        allowDirectOnlyOnMismatch: true,
        allowServerFallback: true,
        onRollback: (snap) => rolledBack = snap,
      );
      expect(mismatchExpired.kind, ReactionActionKind.needsHepanLogin);
      expect(serverReactCalls, 0);
      expect(rolledBack, before);
      expect(await h.store.listPendingReactionSyncs(), isEmpty);

      // 2) Missing/cleared local session + allowDirectOnlyOnMismatch + allowServerFallback:
      // MUST NOT silently route through cloud server when direct-only was requested!
      await h.vault.clearHepanSession();
      final missingDirectOnly = await h.coordinator.toggleReaction(
        threadId: 2513226,
        postId: 41912102,
        support: true,
        current: before,
        boundBbsUid: 9999,
        boundBbsUsername: 'cloud_other',
        allowDirectOnlyOnMismatch: true,
        allowServerFallback: true,
      );
      expect(missingDirectOnly.kind, ReactionActionKind.needsHepanLogin);
      expect(serverReactCalls, 0);

      // 3) Positive control: matched UID with allowServerFallback == true and
      // allowDirectOnlyOnMismatch == false MAY fall back cleanly on 401.
      await h.vault.writeHepanSession(
        HepanDirectSession(
          bbsUid: 1001,
          bbsUsername: 'main_user',
          authorization: 'HEPAN_AUTH',
          cookie: 'v3hW_2132_auth=ok',
          refreshedAt: DateTime.utc(2026, 12, 29),
        ),
      );
      hepanStatus = 401;
      final matchedFallback = await h.coordinator.toggleReaction(
        threadId: 2513226,
        postId: 41912102,
        support: true,
        current: before,
        boundBbsUid: 1001,
        boundBbsUsername: 'main_user',
        allowServerFallback: true,
      );
      expect(matchedFallback.isSuccess, isTrue);
      expect(serverReactCalls, 1);
      expect(matchedFallback.snapshot.supportCount, 6);
    });

    test('mismatched UID blocks sync by default; direct-only skips sync queue',
        () async {
      var hepanCalls = 0;
      final h = await buildHarness(
        hepanHandler: (_) async {
          hepanCalls++;
          return _jsonResponse(<String, dynamic>{'code': 0, 'data': 0});
        },
        bbsHandler: (_) async => _jsonResponse(<String, dynamic>{'ok': true}),
      );

      final blocked = await h.coordinator.toggleReaction(
        threadId: 100,
        postId: 200,
        support: true,
        current: const ReactionSnapshot(
          reaction: null,
          supportCount: 1,
          opposeCount: 0,
        ),
        boundBbsUid: 9999,
        boundBbsUsername: 'other_bound',
      );
      expect(blocked.kind, ReactionActionKind.accountMismatch);
      expect(hepanCalls, 0);
      expect(await h.store.listPendingReactionSyncs(), isEmpty);

      final directOnly = await h.coordinator.toggleReaction(
        threadId: 100,
        postId: 200,
        support: true,
        current: const ReactionSnapshot(
          reaction: null,
          supportCount: 1,
          opposeCount: 0,
        ),
        boundBbsUid: 9999,
        boundBbsUsername: 'other_bound',
        allowDirectOnlyOnMismatch: true,
      );
      expect(directOnly.kind, ReactionActionKind.succeeded);
      expect(directOnly.syncedToFuckuestc, isFalse);
      expect(hepanCalls, 1);
      expect(await h.store.listPendingReactionSyncs(), isEmpty);
    });

    test('401 and locked (3) roll back optimistic state and never enqueue sync',
        () async {
      var nextStatus = 200;
      const nextData = 3; // locked
      final h = await buildHarness(
        hepanHandler: (_) async =>
            _jsonResponse(<String, dynamic>{'code': 0, 'data': nextData}, statusCode: nextStatus),
        bbsHandler: (_) async => _jsonResponse(<String, dynamic>{'ok': true}),
      );

      ReactionSnapshot? rolledBack;
      const before = ReactionSnapshot(
        reaction: null,
        supportCount: 3,
        opposeCount: 0,
      );
      final lockedRes = await h.coordinator.toggleReaction(
        threadId: 10,
        postId: 20,
        support: true,
        current: before,
        boundBbsUid: 1001,
        onRollback: (snap) => rolledBack = snap,
      );
      expect(lockedRes.kind, ReactionActionKind.locked);
      expect(rolledBack, before);
      expect(await h.store.listPendingReactionSyncs(), isEmpty);

      // Now simulate 401 session expired -> rollback + needsHepanLogin.
      nextStatus = 401;
      rolledBack = null;
      final expiredRes = await h.coordinator.toggleReaction(
        threadId: 10,
        postId: 20,
        support: true,
        current: before,
        boundBbsUid: 1001,
        onRollback: (snap) => rolledBack = snap,
      );
      expect(expiredRes.kind, ReactionActionKind.needsHepanLogin);
      expect(rolledBack, before);
    });

    test('worker retries 503 with exponential backoff and drops permanent 400',
        () async {
      var now = DateTime.utc(2026, 12, 29, 12);
      var status = 503;
      final h = await buildHarness(
        clock: () => now,
        hepanHandler: (_) async => _jsonResponse(<String, dynamic>{'code': 0}),
        bbsHandler: (_) async =>
            _jsonResponse(<String, dynamic>{'error': 'busy'}, statusCode: status),
      );

      await h.store.enqueueReactionSync(
        PendingReactionSync(
          threadId: 1,
          sourcePostId: '2',
          reaction: 'support',
          createdAt: now,
          nextAttemptAt: now,
        ),
      );

      final s1 = await h.worker.drainOnce(now: now);
      expect(s1.deferred, 1);
      final taskAfter1 = (await h.store.listPendingReactionSyncs()).single;
      expect(taskAfter1.attempts, 1);
      expect(taskAfter1.nextAttemptAt, now.add(const Duration(seconds: 2)));

      // Permanent 400 drops task cleanly once due.
      status = 400;
      now = now.add(const Duration(seconds: 3));
      final s2 = await h.worker.drainOnce(now: now);
      expect(s2.dropped, 1);
      expect(await h.store.listPendingReactionSyncs(), isEmpty);
    });
  });

  group('BbCodeParser', () {
    test('parses BBCode, quotes, code blocks, emojis, attachments, mentions & Markdown',
        () {
      const sample = '''
# 标题一

[quote=楼主]
这是引用内容，含 [b]加粗[/b] 与 [a:12] ![5](s)
[/quote]

你好 [@cheems](at:12345) 请看 [url=https://bbs.fuckuestc.com]归档站[/url] 和 [url=javascript:alert(1)]危险链接[/url]。

[code=dart]
final x = 42;
[/code]

[attach]987654[/attach] 以及 ![截图](i:987655) 和 [s:3]

[i=s]本帖最后由 cheems 于 2026-12-29 编辑[/i]

- 列表项 **粗体** `inline_code`
- 列表项二
''';

      final doc = BbCodeParser.parse(sample);
      expect(doc.referencedAttachmentIds, <int>[987654, 987655]);
      expect(doc.blocks.whereType<BbHeadingNode>().single.level, 1);
      expect(doc.blocks.whereType<BbQuoteNode>().single.header, '楼主');
      final code = doc.blocks.whereType<BbCodeBlockNode>().single;
      expect(code.language, 'dart');
      expect(code.code, 'final x = 42;');
      expect(doc.blocks.whereType<BbEditNoteNode>().length, 1);
      expect(doc.blocks.whereType<BbListNode>().single.items.length, 2);

      // Verify mention, emoji, and XSS rejection
      final allInlines = doc.blocks
          .whereType<BbParagraphNode>()
          .expand((p) => p.children)
          .toList();
      expect(
        allInlines.whereType<BbMentionNode>().single.uid,
        12345,
      );
      expect(
        allInlines.whereType<BbLinkNode>().map((l) => l.url),
        <String>['https://bbs.fuckuestc.com'],
      );
      expect(
        allInlines.whereType<BbEmojiNode>().any((e) => e.kind == 's' && e.id == '3'),
        isTrue,
      );
      expect(doc.toPlainText(), contains('@cheems'));
    });
  });

  group('parseThreadJumpTarget', () {
    test('parses all supported Hepan & FuckUESTC URLs and shorthands', () {
      expect(
        parseThreadJumpTarget(
          'https://bbs.uestc.edu.cn/forum.php?mod=viewthread&tid=2513226&page=3#pid41912102',
        ),
        const ThreadJumpTarget(
          threadId: 2513226,
          page: 3,
          pid: '41912102',
        ),
      );
      expect(
        parseThreadJumpTarget(
          'https://bbs.uestc.edu.cn/forum.php?mod=redirect&goto=findpost&ptid=2513226&pid=41912102',
        ),
        const ThreadJumpTarget(
          threadId: 2513226,
          pid: '41912102',
        ),
      );
      expect(
        parseThreadJumpTarget('https://bbs.uestc.edu.cn/thread-2513226-2-1.html'),
        const ThreadJumpTarget(threadId: 2513226, page: 2),
      );
      expect(
        parseThreadJumpTarget('分享一个帖子 https://bbs.fuckuestc.com/thread/2513226?floor=12 快看！'),
        const ThreadJumpTarget(threadId: 2513226, floor: 12),
      );
      expect(
        parseThreadJumpTarget('/thread/2513226'),
        const ThreadJumpTarget(threadId: 2513226),
      );
      expect(
        parseThreadJumpTarget('tid/2513226'),
        const ThreadJumpTarget(threadId: 2513226),
      );
      expect(
        parseThreadJumpTarget('TID=2513226'),
        const ThreadJumpTarget(threadId: 2513226),
      );
      expect(
        parseThreadJumpTarget('#2513226'),
        const ThreadJumpTarget(threadId: 2513226),
      );
      expect(
        parseThreadJumpTarget('2513226'),
        const ThreadJumpTarget(threadId: 2513226, explicit: false),
      );
      expect(
        const ThreadJumpTarget(threadId: 2513226, floor: 12, pid: '41912102')
            .toAppRoute(),
        '/thread/2513226?floor=12&pid=41912102',
      );
    });

    test('rejects external domains, out-of-range IDs, and control chars', () {
      expect(parseThreadJumpTarget('https://example.com/?tid=2513226'), isNull);
      expect(parseThreadJumpTarget('https://evil.com/thread/2513226'), isNull);
      expect(parseThreadJumpTarget('0'), isNull);
      expect(parseThreadJumpTarget('99999999999'), isNull);
      expect(parseThreadJumpTarget('2513226\n<script>'), isNull);
      expect(parseThreadJumpTarget('tid:2513226 关键词'), isNull);
    });
  });
}
