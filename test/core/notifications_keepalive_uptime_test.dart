import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/features/notifications/notifications_screen.dart';
import 'package:fuckuestc_app/features/uptime/uptime_screen.dart';
import 'package:fuckuestc_app/shared/state/notifications_keepalive_providers.dart';
import 'package:fuckuestc_app/shared/widgets/x_adaptive_shell.dart';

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

ResponseBody _jsonBody(
  Object data, {
  int statusCode = 200,
  Map<String, List<String>> extraHeaders = const <String, List<String>>{},
}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      ...extraHeaders,
    },
  );
}

ResponseBody _htmlBody(
  String html, {
  int statusCode = 200,
  Map<String, List<String>> extraHeaders = const <String, List<String>>{},
}) {
  return ResponseBody.fromBytes(
    Uint8List.fromList(utf8.encode(html)),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
      ...extraHeaders,
    },
  );
}

HepanDirectSession _sampleHepanSession({
  int uid = 309110,
  String auth = 'token_a',
  String cookie = 'v3hW_2132_auth=abc; v3hW_2132_sid=OLD111',
}) {
  return HepanDirectSession(
    bbsUid: uid,
    bbsUsername: 'test_uestc',
    authorization: auth,
    cookie: cookie,
    refreshedAt: DateTime.now().toUtc(),
  );
}

void main() {
  group('HepanDirectClient notifications & legacy online-time keepalive', () {
    test(
        'fetchMessagesSummary & fetchNotifications(kind: all) parse counts and exact hasMore',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeHepanSession(_sampleHepanSession());

      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.uestc.edu.cn',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _MockAdapter((options) async {
          if (options.path == '/_/messages/summary') {
            return _jsonBody(<String, dynamic>{
              'code': 0,
              'data': <String, dynamic>{
                'new_messages': <String, dynamic>{
                  'chat': 1,
                  'posts': <String, dynamic>{'reply': 2, 'at': 1, 'comment': 0},
                  'system': <String, dynamic>{'system': 1},
                },
                'new_chats': <dynamic>[
                  <String, dynamic>{
                    'conversation_id': 88,
                    'to_uid': 1002,
                    'to_username': '同学甲',
                    'last_summary': '明天见',
                    'last_dateline': 1798600100,
                    'unread': true,
                  },
                ],
              },
            });
          }
          if (options.path == '/_/messages/notifications') {
            final kind = options.queryParameters['kind']?.toString() ?? '';
            if (kind == 'reply') {
              return _jsonBody(<String, dynamic>{
                'code': 0,
                'data': <String, dynamic>{
                  'total': 1,
                  'page_size': 20,
                  'rows': <dynamic>[
                    <String, dynamic>{
                      'id': 501,
                      'kind': 'reply',
                      'unread': true,
                      'author': 'Alice',
                      'author_id': 42,
                      'dateline': 1798600200,
                      'thread_id': 2513226,
                      'post_id': 41912102,
                      'subject': '测试主题',
                      'summary': '<b>收到回复</b>',
                    },
                  ],
                },
              });
            }
            if (kind == 'at') {
              return _jsonBody(<String, dynamic>{
                'code': 0,
                'data': <String, dynamic>{
                  'total': 1,
                  'page_size': 20,
                  'rows': <dynamic>[
                    <String, dynamic>{
                      'id': 502,
                      'kind': 'at',
                      'unread': false,
                      'author': 'Bob',
                      'author_id': 43,
                      'dateline': 1798600500,
                      'thread_id': 2513227,
                      'post_id': 41912200,
                      'subject': '另一个主题',
                      'summary': '@test_uestc 来看看',
                    },
                  ],
                },
              });
            }
            return _jsonBody(<String, dynamic>{
              'code': 0,
              'data': <String, dynamic>{
                'total': 0,
                'page_size': 20,
                'rows': <dynamic>[],
              },
            });
          }
          if (options.path == '/_/messages/notifications/read/501') {
            return _jsonBody(
              <String, dynamic>{'code': 0, 'data': <String, dynamic>{}},
            );
          }
          if (options.path == '/_/user/me/profile') {
            return _jsonBody(<String, dynamic>{
              'code': 0,
              'data': <String, dynamic>{
                'user_summary': <String, dynamic>{'online_time': 128},
              },
            });
          }
          return _jsonBody(<String, dynamic>{'code': 404}, statusCode: 404);
        });

      final client = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );

      final summary = await client.fetchMessagesSummary();
      expect(summary.unreadTotal, 5);
      expect(summary.counts.posts, 3);
      expect(summary.counts.chat, 1);
      expect(summary.counts.system, 1);
      expect(summary.newChats, hasLength(1));
      expect(summary.newChats.single.toUsername, '同学甲');

      final page = await client.fetchNotifications();
      expect(page.viaDirect, isTrue);
      expect(page.items, hasLength(2));
      expect(page.items.first.id, 502); // newer dateline first
      expect(page.items.last.summary, '收到回复'); // HTML stripped
      expect(page.hasMore, isFalse);

      await client.markNotificationRead(id: 501, kind: 'reply');
      final hours = await client.fetchSelfOnlineHours();
      expect(hours, 128);
    });

    test(
        'pingLegacyOnlineKeepalive merges Set-Cookie, guards session swap, and detects guest HTML',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeHepanSession(_sampleHepanSession());

      var mode = 'ok';
      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.uestc.edu.cn',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _MockAdapter((options) async {
          if (mode == 'swap') {
            // Simulate user switching account while ping is in-flight
            await vault.writeHepanSession(
              _sampleHepanSession(
                uid: 999999,
                auth: 'token_b',
                cookie: 'v3hW_2132_auth=newer; v3hW_2132_sid=NEW999',
              ),
            );
          }
          if (mode == 'guest_after_swap') {
            await vault.writeHepanSession(
              _sampleHepanSession(
                uid: 888888,
                auth: 'token_c',
                cookie: 'v3hW_2132_auth=newest; v3hW_2132_sid=NEW888',
              ),
            );
            return _htmlBody(
              "<html><script>var discuz_uid = '0';</script><body>login</body></html>",
            );
          }
          if (mode == 'guest') {
            return _htmlBody(
              "<html><script>var discuz_uid = '0';</script><body>login</body></html>",
            );
          }
          return _htmlBody(
            "<html><script>var discuz_uid = '309110';</script><body>ok</body></html>",
            extraHeaders: <String, List<String>>{
              'set-cookie': <String>[
                'v3hW_2132_sid=FRESH222; path=/; HttpOnly',
                'v3hW_2132_lastact=1798600999%09forum.php%09index; path=/',
              ],
            },
          );
        });

      final client = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );

      // 1. Happy path merges Set-Cookie into vault
      await client.pingLegacyOnlineKeepalive();
      final updated = await vault.readHepanSession();
      expect(updated?.cookie, contains('v3hW_2132_sid=FRESH222'));
      expect(updated?.cookie, contains('v3hW_2132_auth=abc'));

      // 2. Concurrent session swap must NOT be overwritten by stale ping
      mode = 'swap';
      await client.pingLegacyOnlineKeepalive();
      final swapped = await vault.readHepanSession();
      expect(swapped?.bbsUid, 999999);
      expect(swapped?.authorization, 'token_b');
      expect(swapped?.cookie, contains('v3hW_2132_sid=NEW999'));

      // 3. Guest HTML racing with a replacement session must NOT delete the new session
      mode = 'guest_after_swap';
      await expectLater(
        client.pingLegacyOnlineKeepalive,
        throwsA(isA<HepanSessionExpiredException>()),
      );
      final preserved = await vault.readHepanSession();
      expect(preserved?.bbsUid, 888888);
      expect(preserved?.authorization, 'token_c');

      // 4. Guest HTML for matching session triggers expiration and clears vault
      mode = 'guest';
      await expectLater(
        client.pingLegacyOnlineKeepalive,
        throwsA(isA<HepanSessionExpiredException>()),
      );
      expect(await vault.readHepanSession(), isNull);
    });

    test(
        'fetchNotifications(kind: all) preserves strict chronological order across pages',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeHepanSession(_sampleHepanSession());

      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.uestc.edu.cn',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _MockAdapter((options) async {
          final kind = options.queryParameters['kind']?.toString() ?? '';
          final reqPage = int.tryParse(
                options.queryParameters['page']?.toString() ?? '1',
              ) ??
              1;
          if (kind == 'reply') {
            // 25 newer replies: dateline 2025 down to 2001
            final start = (reqPage - 1) * 20;
            final count = (25 - start).clamp(0, 20);
            final rows = List<Map<String, dynamic>>.generate(count, (i) {
              final idx = start + i;
              return <String, dynamic>{
                'id': 1000 - idx,
                'kind': 'reply',
                'unread': idx == 0,
                'author': 'User$idx',
                'author_id': 100 + idx,
                'dateline': 2025 - idx,
                'thread_id': 3000 + idx,
                'post_id': 4000 + idx,
                'subject': '回复 $idx',
                'summary': '内容 $idx',
              };
            });
            return _jsonBody(<String, dynamic>{
              'code': 0,
              'data': <String, dynamic>{
                'total': 25,
                'page_size': 20,
                'rows': rows,
              },
            });
          }
          if (kind == 'at' && reqPage == 1) {
            // 1 older mention: dateline 1990 (older than all 25 replies!)
            return _jsonBody(<String, dynamic>{
              'code': 0,
              'data': <String, dynamic>{
                'total': 1,
                'page_size': 20,
                'rows': <dynamic>[
                  <String, dynamic>{
                    'id': 50,
                    'kind': 'at',
                    'unread': true,
                    'author': 'OldAt',
                    'author_id': 9,
                    'dateline': 1990,
                    'thread_id': 9001,
                    'post_id': 9002,
                    'subject': '旧提及',
                    'summary': '@me',
                  },
                ],
              },
            });
          }
          return _jsonBody(<String, dynamic>{
            'code': 0,
            'data': <String, dynamic>{
              'total': 0,
              'page_size': 20,
              'rows': <dynamic>[],
            },
          });
        });

      final client = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );

      final p1 = await client.fetchNotifications();
      expect(p1.items, hasLength(20));
      expect(p1.items.every((e) => e.kind == 'reply'), isTrue);
      expect(p1.items.first.dateline, 2025);
      expect(p1.items.last.dateline, 2006);
      expect(p1.hasMore, isTrue);

      final p2 = await client.fetchNotifications(page: 2);
      expect(p2.items, hasLength(6));
      expect(p2.items.first.dateline, 2005);
      expect(p2.items[4].dateline, 2001);
      expect(p2.items.last.kind, 'at');
      expect(p2.items.last.dateline, 1990);
      expect(p2.hasMore, isFalse);

      // decrementKind keeps total, bucket, and byKind synchronized
      const counts = HepanNotificationCounts(
        total: 4,
        posts: 3,
        system: 1,
        byKind: <String, int>{'reply': 2, 'at': 1, 'system': 1},
      );
      final next = counts.decrementKind('reply');
      expect(next.total, 3);
      expect(next.posts, 2);
      expect(next.byKind['reply'], 1);
      expect(next.system, 1);
    });
  });

  group('UptimeSnapshot model & Notifications/Uptime/Shell widgets', () {
    test(
        'UptimeSnapshot.fromJson parses crawler, attachment, and AI tagging telemetry',
        () {
      final snap = UptimeSnapshot.fromJson(<String, dynamic>{
        'generated_at': 1798601200,
        'overall': <String, dynamic>{
          'status': 'operational',
          'label': '所有核心系统运行正常',
          'operational_count': 14,
          'total_count': 14,
        },
        'external_probe': <String, dynamic>{
          'url': 'https://uptime.fuckuestc.com/',
        },
        'kpis': <String, dynamic>{
          'crawler_success_rate_24h': 99.64,
          'sync_runs_24h': 1124,
          'attachment_success_rate_24h': 100.0,
          'tagging_success_rate_24h': 99.42,
          'tagged_threads_24h': 172,
          'tagging_coverage_200_pct': 99.0,
          'tantivy_sync_lag_rows': 1,
        },
        'groups': <dynamic>[
          <String, dynamic>{
            'id': 'pipeline',
            'title': '爬虫与 AI 管线',
            'items': <dynamic>[
              <String, dynamic>{
                'id': 'crawler',
                'name': '原站实时增量爬虫',
                'status': 'operational',
                'rate_label': '99.64%',
                'summary': '24h 1124 次同步',
                'rate_pct': 99.64,
                'updated_at': 1798601100,
                'bars': <dynamic>[
                  <String, dynamic>{
                    'hour_ts': 1798597600,
                    'state': 'ok',
                    'ok': 45,
                    'fail': 0,
                    'rate': 100.0,
                  },
                ],
              },
            ],
          },
        ],
      });

      expect(snap.overallStatus, 'operational');
      expect(snap.operationalCount, 14);
      expect(snap.totalCount, 14);
      expect(snap.crawlerSuccessRate24h, 99.64);
      expect(snap.taggingSuccessRate24h, 99.42);
      expect(snap.taggingCoverage200Pct, 99.0);
      expect(snap.groups.single.items.single.bars.single.ok, 45);
    });

    testWidgets(
        'XAdaptiveShell renders X-blue dot on mobile & count pill on desktop',
        (tester) async {
      // Mobile viewport: X-blue dot on slot 4 (通知)
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = MemoryLocalStore();
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(store),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.light),
            home: XAdaptiveShell(
              selectedBranchIndex: 0,
              onSelectBranch: (_) {},
              body: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(XAdaptiveShell)),
      );
      expect(find.byKey(const Key('mobile_notif_blue_dot')), findsNothing);
      container.read(unreadNotificationCountProvider.notifier).setCount(7);
      await tester.pump();
      expect(find.byKey(const Key('mobile_notif_blue_dot')), findsOneWidget);

      // Desktop viewport: X-blue count pill ('7')
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('desktop_notif_blue_badge')), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('通知'), findsOneWidget);
      expect(find.text('服务状态'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('UptimeScreen renders KPI cards and service group rows cleanly',
        (tester) async {
      const sampleSnap = UptimeSnapshot(
        generatedAt: 1798601200,
        overallStatus: 'operational',
        overallLabel: '所有核心系统运行正常',
        operationalCount: 14,
        totalCount: 14,
        crawlerSuccessRate24h: 100.0,
        syncRuns24h: 1124,
        attachmentSuccessRate24h: 99.8,
        taggingSuccessRate24h: 100.0,
        taggedThreads24h: 172,
        taggingCoverage200Pct: 99.0,
        groups: <UptimeGroup>[
          UptimeGroup(
            id: 'pipeline',
            title: '爬虫与 AI 管线',
            items: <UptimeComponentItem>[
              UptimeComponentItem(
                id: 'crawler',
                name: '原站实时增量爬虫',
                status: 'operational',
                rateLabel: '100.00%',
                summary: '24h 1124 次同步全部成功',
                ratePct: 100.0,
                bars: <UptimeHourlyBar>[
                  UptimeHourlyBar(
                    hourTs: 1798597600,
                    ok: 48,
                    fail: 0,
                    state: 'ok',
                    rate: 100.0,
                  ),
                  UptimeHourlyBar(
                    hourTs: 1798601200,
                    ok: 46,
                    fail: 0,
                    state: 'ok',
                    rate: 100.0,
                  ),
                ],
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            uptimeSnapshotProvider.overrideWith((ref) async => sampleSnap),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.light),
            home: const UptimeScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('所有核心系统运行正常'), findsOneWidget);
      expect(find.text('爬虫 24h 成功率'), findsOneWidget);
      expect(find.text('AI 打标 24h 成功率'), findsOneWidget);
      expect(find.text('原站实时增量爬虫'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'NotificationsScreen renders X tabs, auth gate & keepalive strip cleanly',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.light),
            home: const NotificationsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('通知'), findsOneWidget);
      expect(find.text('全部'), findsOneWidget);
      expect(find.text('回复'), findsOneWidget);
      expect(find.text('河畔在线时长'), findsOneWidget);
      expect(find.text('连接清水河畔以同步通知'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
