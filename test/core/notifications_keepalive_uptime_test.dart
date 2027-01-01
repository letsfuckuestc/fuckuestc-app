import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/features/notifications/notifications_screen.dart';
import 'package:fuckuestc_app/features/tools/hepan_tools_screen.dart';
import 'package:fuckuestc_app/features/uptime/uptime_screen.dart';
import 'package:fuckuestc_app/shared/state/notifications_keepalive_providers.dart';
import 'package:fuckuestc_app/shared/widgets/x_adaptive_shell.dart';
import 'package:fuckuestc_app/shared/widgets/x_notification_banner.dart';

class _RecordingLocalNotificationService implements LocalNotificationService {
  final List<({int id, String title, String body, String route, int unread, bool silent})>
      shown = <({
    int id,
    String title,
    String body,
    String route,
    int unread,
    bool silent,
  })>[];
  int clearCalls = 0;
  int permissionRequests = 0;

  @override
  Future<bool> ensurePermission({bool requestIfNeeded = false}) async {
    if (requestIfNeeded) permissionRequests++;
    return true;
  }

  @override
  Future<bool> showMessageNotification({
    required int id,
    required String title,
    required String body,
    required String route,
    required int unreadCount,
    bool silent = false,
  }) async {
    shown.add((
      id: id,
      title: title,
      body: body,
      route: route,
      unread: unreadCount,
      silent: silent,
    ));
    return true;
  }

  @override
  Future<void> clearAll() async {
    clearCalls++;
  }

  @override
  Future<String?> takeInitialRoute() async => null;

  @override
  void setOnNotificationTap(void Function(String route)? handler) {}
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
        'NotificationsScreen is pure X notifications without keepalive or water tools',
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
      expect(find.text('连接清水河畔以同步通知'), findsOneWidget);
      expect(find.text('河畔在线时长'), findsNothing);
      expect(find.text('大红楼自动水水'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'HepanToolsScreen renders keepalive tab cleanly and switches to water tab',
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
            home: const HepanToolsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('河畔助手'), findsOneWidget);
      expect(find.text('在线时长'), findsOneWidget);
      expect(find.text('大红楼自动水水'), findsOneWidget);
      expect(find.text('本机直连挂时长'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('CloudWaterStatus.fromJson parses allowed threads, limits, and 9-streak status',
        () {
      final status = CloudWaterStatus.fromJson(<String, dynamic>{
        'ok': true,
        'feature_enabled': true,
        'whitelisted': true,
        'bbs_bound': true,
        'cred_valid': true,
        'saved_password_enabled': true,
        'allowed_threads': <dynamic>[
          <String, dynamic>{'thread_id': 2234791, 'label': '官方 16 号大红楼'},
        ],
        'limits': <String, dynamic>{
          'min_interval_seconds': 30,
          'max_interval_seconds': 86400,
          'max_burst_count': 9,
          'max_daily_limit': 200,
          'hard_streak_limit': 9,
        },
        'water': <String, dynamic>{
          'enabled': true,
          'thread_id': 2234791,
          'burst_count': 3,
          'interval_seconds': 600,
          'daily_limit': 50,
          'message_template': '水水',
          'randomize_message': true,
          'last_status': 'skipped_streak',
          'last_streak_seen': 9,
          'today_sent_count': 12,
          'total_sent_count': 88,
          'last_post_position': 742010,
        },
      });
      expect(status.whitelisted, isTrue);
      expect(status.hasUsableSession, isTrue);
      expect(status.allowedThreads.single.threadId, 2234791);
      expect(status.burstCount, 3);
      expect(status.intervalSeconds, 600);
      expect(status.todaySentCount, 12);
      expect(status.lastStreakSeen, 9);
      expect(status.statusLabel, '9连保护跳过');
      expect(status.isActiveHealthy, isTrue);

      // Uncapped server (max_daily_limit: null) supports both high limits (>500) and 0 (unlimited)
      final highStatus = CloudWaterStatus.fromJson(<String, dynamic>{
        'ok': true,
        'limits': <String, dynamic>{'max_daily_limit': null},
        'water': <String, dynamic>{'daily_limit': 10000, 'today_sent_count': 600},
      });
      expect(highStatus.maxDailyLimit, isNull);
      expect(highStatus.dailyLimit, 10000);

      final unlimitedStatus = CloudWaterStatus.fromJson(<String, dynamic>{
        'ok': true,
        'limits': <String, dynamic>{'max_daily_limit': null},
        'water': <String, dynamic>{'daily_limit': 0, 'today_sent_count': 12},
      });
      expect(unlimitedStatus.maxDailyLimit, isNull);
      expect(unlimitedStatus.dailyLimit, 0);

      // Random range fields (burstCountMin/Max, intervalMin/MaxSeconds, dailyLimitMin/Max, todayDailyLimit)
      final rangeStatus = CloudWaterStatus.fromJson(<String, dynamic>{
        'ok': true,
        'whitelisted': true,
        'bbs_bound': true,
        'cred_valid': true,
        'limits': <String, dynamic>{
          'min_interval_seconds': 30,
          'max_interval_seconds': 86400,
          'max_burst_count': 9,
          'max_daily_limit': null,
        },
        'water': <String, dynamic>{
          'enabled': true,
          'thread_id': 2234791,
          'burst_count': 5,
          'burst_count_min': 2,
          'burst_count_max': 5,
          'interval_seconds': 180,
          'interval_min_seconds': 180,
          'interval_max_seconds': 600,
          'daily_limit': 80,
          'daily_limit_min': 30,
          'daily_limit_max': 80,
          'today_daily_limit': 57,
          'today_sent_count': 14,
        },
        'accounts': <dynamic>[
          <String, dynamic>{
            'binding_id': 11,
            'bbs_uid': 309110,
            'bbs_username': 'test_uestc',
            'burst_count_min': 7,
            'burst_count_max': 3,
            'interval_min_seconds': 900,
            'interval_max_seconds': 300,
            'daily_limit_min': 40,
            'daily_limit_max': 90,
            'today_daily_limit': 66,
          },
        ],
      });
      expect(rangeStatus.burstCountMin, 2);
      expect(rangeStatus.burstCountMax, 5);
      expect(rangeStatus.intervalMinSeconds, 180);
      expect(rangeStatus.intervalMaxSeconds, 600);
      expect(rangeStatus.dailyLimitMin, 30);
      expect(rangeStatus.dailyLimitMax, 80);
      expect(rangeStatus.todayDailyLimit, 57);
      expect(rangeStatus.effectiveDailyLimit, 57);
      // Inverted min/max in accounts entry is normalized automatically
      final acct = rangeStatus.accounts.single;
      expect(acct.burstCountMin, 3);
      expect(acct.burstCountMax, 7);
      expect(acct.intervalMinSeconds, 300);
      expect(acct.intervalMaxSeconds, 900);
      expect(acct.dailyLimitMin, 40);
      expect(acct.dailyLimitMax, 90);
      expect(acct.todayDailyLimit, 66);
      expect(acct.effectiveDailyLimit, 66);
    });

    testWidgets(
        'HepanToolsScreen renders unlimited daily limit (0) without upper cap',
        (tester) async {
      const unlimitedWater = CloudWaterStatus(
        whitelisted: true,
        bbsBound: true,
        credValid: true,
        savedPasswordEnabled: true,
        allowedThreads: <WaterAllowedThread>[
          WaterAllowedThread(threadId: 2234791, label: '官方 16 号大红楼'),
        ],
        enabled: true,
        threadId: 2234791,
        dailyLimit: 0,
        todaySentCount: 12,
        lastStatus: 'ok',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
            cloudWaterProvider.overrideWith((ref) async => unlimitedWater),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.light),
            home: const HepanToolsScreen(initialTab: 'water'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('12 条 · 不限'), findsOneWidget);
      expect(find.text('0 为不限'), findsOneWidget);
      expect(find.byKey(const Key('tools_water_unlim_toggle')), findsOneWidget);

      // Clearing daily limit must NOT silently submit 0 (unlimited)
      await tester.enterText(
        find.byKey(const Key('notif_water_daily_input')),
        '',
      );
      await tester.drag(
        find.byKey(const Key('tools_water_panel')),
        const Offset(0, -400),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存设置'));
      await tester.pumpAndSettle();
      expect(find.text('请输入有效的单日上限整数（显式填 0 表示不限）。'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'HepanToolsScreen renders DaHongLou auto-water controls cleanly',
        (tester) async {
      const sampleWater = CloudWaterStatus(
        whitelisted: true,
        bbsBound: true,
        credValid: true,
        savedPasswordEnabled: true,
        allowedThreads: <WaterAllowedThread>[
          WaterAllowedThread(threadId: 2234791, label: '官方 16 号大红楼'),
        ],
        enabled: true,
        threadId: 2234791,
        burstCount: 3,
        todaySentCount: 5,
        totalSentCount: 20,
        lastStatus: 'ok',
        lastStreakSeen: 2,
        lastPostPosition: 742015,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
            cloudWaterProvider.overrideWith((ref) async => sampleWater),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.light),
            home: const HepanToolsScreen(initialTab: 'water'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('tools_water_panel')), findsOneWidget);
      expect(find.text('大红楼自动水水'), findsOneWidget);
      expect(find.text('5/50 条'), findsOneWidget);
      expect(find.text('#2234791 ↗'), findsOneWidget);
      expect(find.text('开启服务端自动水水'), findsOneWidget);
      await tester.drag(
        find.byKey(const Key('tools_water_panel')),
        const Offset(0, -400),
      );
      await tester.pumpAndSettle();
      expect(find.text('保存设置'), findsOneWidget);
      expect(find.text('试水 1 条'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'HepanToolsScreen water panel fits narrow short screen with long status and allows disabling when session expired',
        (tester) async {
      tester.view.physicalSize = const Size(320, 520);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const expiredActiveWater = CloudWaterStatus(
        whitelisted: true,
        bbsBound: true,
        allowedThreads: <WaterAllowedThread>[
          WaterAllowedThread(threadId: 2234791, label: '官方 16 号大红楼'),
        ],
        enabled: true,
        threadId: 2234791,
        lastStatus: 'thread_disallowed',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
            cloudWaterProvider.overrideWith((ref) async => expiredActiveWater),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.light),
            home: const HepanToolsScreen(initialTab: 'water'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Narrow header with long status label renders without overflow
      expect(find.textContaining('帖子不在允许列表'), findsOneWidget);

      // Switch MUST remain enabled so user can still turn off an active schedule
      // even after session expiration.
      final sw = tester.widget<Switch>(
        find.byKey(const Key('notif_water_enable_switch')),
      );
      expect(sw.onChanged, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'HepanToolsScreen water range inputs show todayDailyLimit, validate bounds, and submit min/max payload',
        (tester) async {
      tester.view.physicalSize = const Size(540, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Map<String, dynamic>? submittedBody;
      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.fuckuestc.com',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _MockAdapter((options) async {
          if (options.path == '/api/bbs/water' && options.method == 'POST') {
            submittedBody = Map<String, dynamic>.from(
              options.data as Map<dynamic, dynamic>,
            );
            return _jsonBody(<String, dynamic>{
              'ok': true,
              'whitelisted': true,
              'bbs_bound': true,
              'cred_valid': true,
              'water': <String, dynamic>{
                'enabled': true,
                'thread_id': 2234791,
                ...submittedBody!,
                'today_daily_limit': 63,
              },
            });
          }
          return _jsonBody(<String, dynamic>{'ok': true});
        });

      final vault = SecureVault(backing: MemoryKeyValueVault());
      final client = FuckUestcClient(
        config: const AppConfig(),
        oauthService: OAuthService(
          config: const AppConfig(),
          vault: vault,
          dio: dio,
        ),
        dio: dio,
      );

      const rangedWater = CloudWaterStatus(
        whitelisted: true,
        bbsBound: true,
        credValid: true,
        savedPasswordEnabled: true,
        allowedThreads: <WaterAllowedThread>[
          WaterAllowedThread(threadId: 2234791, label: '官方 16 号大红楼'),
        ],
        enabled: true,
        threadId: 2234791,
        burstCount: 4,
        burstCountMin: 2,
        burstCountMax: 4,
        intervalMinSeconds: 300,
        intervalMaxSeconds: 600,
        dailyLimit: 80,
        dailyLimitMin: 40,
        dailyLimitMax: 80,
        todayDailyLimit: 63,
        todaySentCount: 15,
        lastStatus: 'ok',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(vault),
            fuckUestcClientProvider.overrideWithValue(client),
            cloudWaterProvider.overrideWith((ref) async => rangedWater),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.light),
            home: const HepanToolsScreen(initialTab: 'water'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Displays rolled todayDailyLimit & configured range
      expect(find.text('15/63 条'), findsOneWidget);
      expect(find.textContaining('今日随机上限 63 (40–80)'), findsOneWidget);

      // All 6 range fields hydrated cleanly
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('notif_water_burst_min_input')),
            )
            .controller
            ?.text,
        '2',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('notif_water_burst_max_input')),
            )
            .controller
            ?.text,
        '4',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('notif_water_intv_min_input')),
            )
            .controller
            ?.text,
        '5',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('notif_water_intv_max_input')),
            )
            .controller
            ?.text,
        '10',
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('notif_water_daily_input')))
            .controller
            ?.text,
        '40',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('notif_water_daily_max_input')),
            )
            .controller
            ?.text,
        '80',
      );

      // Invalid min > max blocks submit with clear validation error
      await tester.enterText(
        find.byKey(const Key('notif_water_burst_min_input')),
        '6',
      );
      await tester.enterText(
        find.byKey(const Key('notif_water_burst_max_input')),
        '3',
      );
      await tester.ensureVisible(find.text('保存设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存设置'));
      await tester.pumpAndSettle();
      expect(find.textContaining('每轮条数范围须满足'), findsOneWidget);
      expect(submittedBody, isNull);

      // Enter valid random ranges and submit -> verifies exact min/max POST body
      await tester.enterText(
        find.byKey(const Key('notif_water_burst_min_input')),
        '1',
      );
      await tester.enterText(
        find.byKey(const Key('notif_water_burst_max_input')),
        '5',
      );
      await tester.enterText(
        find.byKey(const Key('notif_water_intv_min_input')),
        '3',
      );
      await tester.enterText(
        find.byKey(const Key('notif_water_intv_max_input')),
        '8',
      );
      await tester.enterText(
        find.byKey(const Key('notif_water_daily_input')),
        '25',
      );
      await tester.enterText(
        find.byKey(const Key('notif_water_daily_max_input')),
        '75',
      );
      await tester.ensureVisible(find.text('保存设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存设置'));
      await tester.pumpAndSettle();

      expect(submittedBody, isNotNull);
      expect(submittedBody!['burst_count_min'], 1);
      expect(submittedBody!['burst_count_max'], 5);
      expect(submittedBody!['interval_min_seconds'], 180);
      expect(submittedBody!['interval_max_seconds'], 480);
      expect(submittedBody!['daily_limit_min'], 25);
      expect(submittedBody!['daily_limit_max'], 75);
      expect(tester.takeException(), isNull);
    });

    test(
        'FuckUestcClient.fetchNotifications defaults to DB-only (no refresh=1) and forwards refresh=1 on manual sync',
        () async {
      final seenQueries = <Map<String, dynamic>>[];
      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.fuckuestc.com',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _MockAdapter((options) async {
          seenQueries.add(Map<String, dynamic>.from(options.queryParameters));
          final isRefresh = options.queryParameters['refresh'] == '1';
          return _jsonBody(<String, dynamic>{
            'ok': true,
            'kind': options.queryParameters['kind'] ?? 'all',
            'page': 1,
            'page_size': 20,
            'total': 1,
            'has_more': false,
            'unread_total': 2,
            'counts': <String, dynamic>{
              'total': 2,
              'posts': 2,
              'system': 0,
              'chat': 0,
              'by_kind': <String, dynamic>{'reply': 2},
            },
            'items': <dynamic>[
              <String, dynamic>{
                'id': 8801,
                'kind': 'reply',
                'unread': true,
                'author': '畔友',
                'author_id': 77,
                'dateline': 1798785000,
                'thread_id': 2513226,
                'post_id': 41990001,
                'subject': '测试帖',
                'summary': '数据库秒读',
                'archived': true,
                'local_url': '/thread/2513226#post-41990001',
              },
            ],
            'chats': <dynamic>[],
            'synced_at': 1798785100,
            'from_db': !isRefresh,
          });
        });

      final vault = SecureVault(backing: MemoryKeyValueVault());
      final client = FuckUestcClient(
        config: const AppConfig(),
        oauthService: OAuthService(
          config: const AppConfig(),
          vault: vault,
          dio: dio,
        ),
        dio: dio,
      );

      final dbPage = await client.fetchNotifications(kind: 'reply');
      expect(seenQueries.first.containsKey('refresh'), isFalse);
      expect(dbPage.fromDb, isTrue);
      expect(dbPage.syncedAt, 1798785100);
      expect(dbPage.items.single.id, 8801);

      final livePage = await client.fetchNotifications(
        kind: 'reply',
        refresh: true,
      );
      expect(seenQueries.last['refresh'], '1');
      expect(livePage.fromDb, isFalse);
    });

    testWidgets(
        'XNotificationBannerOverlay displays incoming alert and navigates on tap; test notification fires both banner and OS notification',
        (tester) async {
      final recordedRoutes = <String>[];
      final fakeOs = _RecordingLocalNotificationService();
      final store = MemoryLocalStore();

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(store),
            localNotificationServiceProvider.overrideWithValue(fakeOs),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.light),
            home: XNotificationBannerOverlay(
              onNavigate: recordedRoutes.add,
              child: const Scaffold(body: Center(child: Text('Home'))),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(XNotificationBannerOverlay)),
      );
      await container
          .read(unreadNotificationCountProvider.notifier)
          .sendTestNotification();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('清水河畔消息提醒已就绪'), findsOneWidget);
      expect(fakeOs.permissionRequests, 1);
      expect(fakeOs.shown, hasLength(1));
      expect(fakeOs.shown.single.silent, isFalse);

      await tester.tap(find.byKey(const Key('in_app_notification_banner')));
      await tester.pumpAndSettle();
      expect(recordedRoutes, <String>['/notifications']);

      // Setting unread count back to 0 clears OS notifications & launcher dot.
      container.read(unreadNotificationCountProvider.notifier).setCount(0);
      await tester.pump();
      expect(fakeOs.clearCalls, greaterThanOrEqualTo(1));
      expect(tester.takeException(), isNull);
    });

    test(
        'counts parse upstream posts.other, decrement thread_collect, and direct kind=all includes rate from summary',
        () async {
      final counts = HepanNotificationCounts.fromUpstreamNewMessages(
        <String, dynamic>{
          'chat': 0,
          'posts': <String, dynamic>{
            'reply': 0,
            'comment': 0,
            'at': 0,
            'rate': 1,
            'other': 1,
          },
          'system': <String, dynamic>{'friend': 1},
        },
      );
      expect(counts.total, 3);
      expect(counts.posts, 2);
      expect(counts.system, 1);
      expect(counts.byKind['rate'], 1);
      expect(counts.byKind['post_other'], 1);
      expect(counts.byKind['friend'], 1);

      final afterCollect = counts.decrementKind('thread_collect');
      expect(afterCollect.total, 2);
      expect(afterCollect.posts, 1);
      expect(afterCollect.byKind['post_other'], 0);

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
                  'chat': 0,
                  'posts': <String, dynamic>{'reply': 0, 'rate': 1},
                  'system': <String, dynamic>{},
                },
                'new_notifications': <dynamic>[
                  <String, dynamic>{
                    'id': 5795579,
                    'kind': 'rate',
                    'unread': true,
                    'author': 'Ah!',
                    'author_id': 2001,
                    'dateline': 1798807774,
                    'thread_id': 2484012,
                    'post_id': 41912102,
                    'subject': '大红16号楼',
                    'summary': '评分 水滴 +20',
                  },
                ],
                'new_chats': <dynamic>[],
              },
            });
          }
          if (options.path == '/_/messages/notifications') {
            return _jsonBody(<String, dynamic>{
              'code': 0,
              'data': <String, dynamic>{
                'total': 0,
                'page_size': 20,
                'rows': <dynamic>[],
              },
            });
          }
          return _jsonBody(<String, dynamic>{'code': 404}, statusCode: 404);
        });
      final direct = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );
      final page = await direct.fetchNotifications();
      expect(page.unreadTotal, 1);
      expect(page.items, hasLength(1));
      expect(page.items.single.id, 5795579);
      expect(page.items.single.kind, 'rate');
      expect(page.items.single.unread, isTrue);
    });
  });
}
