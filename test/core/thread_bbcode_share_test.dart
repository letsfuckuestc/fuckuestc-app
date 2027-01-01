import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/core/network/thread_parity_api.dart';
import 'package:fuckuestc_app/features/thread/thread_screen.dart';
import 'package:fuckuestc_app/shared/state/app_state.dart';
import 'package:fuckuestc_app/shared/widgets/x_bbcode_view.dart';
import 'package:fuckuestc_app/shared/widgets/x_share_sheet.dart';
import 'package:fuckuestc_app/shared/widgets/x_toast.dart';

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

class _FakeNativeShareService implements NativeShareService {
  @override
  bool get supportsSystemShareSheet => true;
  @override
  bool get supportsImageClipboard => true;
  @override
  bool get supportsImagePicker => false;

  Uint8List? lastSavedBytes;
  String? lastSavedFileName;
  Uint8List? lastSharedBytes;
  String? lastCopiedFileName;
  Uint8List? lastCopiedBytes;
  String? lastRevealedPath;

  @override
  Future<ShareSaveResult> saveImageToGallery({
    required Uint8List pngBytes,
    required String fileName,
  }) async {
    lastSavedBytes = pngBytes;
    lastSavedFileName = fileName;
    return ShareSaveResult(
      savedPath: '/tmp/Pictures/Qingshuihepan/$fileName',
      savedToGallery: true,
    );
  }

  @override
  Future<bool> shareImage({
    required Uint8List pngBytes,
    required String fileName,
    String? text,
    String? subject,
  }) async {
    lastSharedBytes = pngBytes;
    return true;
  }

  @override
  Future<bool> copyImageToClipboard({
    required Uint8List pngBytes,
    required String fileName,
  }) async {
    lastCopiedBytes = pngBytes;
    lastCopiedFileName = fileName;
    return true;
  }

  @override
  Future<void> revealSavedFile(String filePath) async {
    lastRevealedPath = filePath;
  }

  @override
  Future<PickedImageFile?> pickImageFile() async => null;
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

Future<FuckUestcClient> _buildMockClient(
  Future<ResponseBody> Function(RequestOptions options) handler,
) async {
  final vault = SecureVault(backing: MemoryKeyValueVault());
  await vault.writeOAuthTokens(
    OAuthTokens(
      accessToken: 'test_bearer_token',
      expiresAt: DateTime.utc(2028),
    ),
  );
  final oauth = OAuthService(config: const AppConfig(), vault: vault);
  final dio = Dio(
    BaseOptions(
      baseUrl: 'https://bbs.fuckuestc.com',
      validateStatus: (_) => true,
    ),
  )..httpClientAdapter = _MockAdapter(handler);
  return FuckUestcClient(
    config: const AppConfig(),
    oauthService: oauth,
    dio: dio,
  );
}

Widget _wrapTestApp(
  Widget child, {
  List<Override> extraOverrides = const <Override>[],
}) {
  return ProviderScope(
    overrides: <Override>[
      localStoreProvider.overrideWithValue(MemoryLocalStore()),
      secureVaultProvider.overrideWithValue(
        SecureVault(backing: MemoryKeyValueVault()),
      ),
      xNetworkImagesEnabledProvider.overrideWithValue(false),
      ...extraOverrides,
    ],
    child: MaterialApp(
      theme: XTheme.build(XThemeMode.dim),
      home: XToastOverlay(child: Scaffold(body: child)),
    ),
  );
}

void main() {
  group('BbCodeParser Web-parity upgrades', () {
    test('auto-linkifies bare HTTP/HTTPS URLs while preserving balanced parens',
        () {
      const text =
          '参考 https://en.wikipedia.org/wiki/UESTC_(Chengdu)，以及 http://example.com/a?x=1。';
      final doc = BbCodeParser.parse(text);
      final links = doc.blocks
          .whereType<BbParagraphNode>()
          .expand((p) => p.children)
          .whereType<BbLinkNode>()
          .toList();

      expect(links.length, 2);
      expect(links[0].url, 'https://en.wikipedia.org/wiki/UESTC_(Chengdu)');
      expect(links[1].url, 'http://example.com/a?x=1');
    });

    test('parses BBCode [table] and GFM Markdown pipe tables', () {
      const raw = '''
[table=98%]
[tr][th]岗位[/th][th]薪资[/th][/tr]
[tr][td]后端[/td][td][b]35k[/b][/td][/tr]
[/table]

| 校区 | 食堂 | 推荐度 |
| :--- | :---: | ---: |
| 清水河 | 银桦 | 9.5 |
| 沙河 | 阳光 | 9.0 |
''';
      final doc = BbCodeParser.parse(raw);
      final tables = doc.blocks.whereType<BbTableNode>().toList();
      expect(tables.length, 2);

      // BBCode table
      expect(tables[0].headers.length, 2);
      expect(tables[0].rows.length, 1);
      expect(tables[0].rows[0][1].map((n) => n.toPlainText()).join(), '35k');

      // GFM table
      expect(tables[1].headers.length, 3);
      expect(tables[1].alignments, <BbTableAlign>[
        BbTableAlign.left,
        BbTableAlign.center,
        BbTableAlign.right,
      ]);
      expect(tables[1].rows.length, 2);
      expect(tables[1].rows[0][1].map((n) => n.toPlainText()).join(), '银桦');
    });

    test('parses [spoiler], [collapse], [hide] and [audio]/[video]/[media]', () {
      const raw = '''
[spoiler=结局预警]真正凶手是[b]管家[/b][/spoiler]

[collapse]折叠段落[/collapse]

[hide=回复可见]隐藏干货内容[/hide]

[audio=校歌]https://cdn.example.com/song.mp3[/audio]

[video]https://cdn.example.com/demo.mp4[/video]

[media=x,500,375]https://cdn.example.com/clip.webm[/media]

[video]javascript:alert(1)[/video]
''';
      final doc = BbCodeParser.parse(raw);
      final spoilers = doc.blocks.whereType<BbSpoilerNode>().toList();
      expect(spoilers.length, 3);
      expect(spoilers[0].title, '结局预警');
      expect(spoilers[0].kind, 'spoiler');
      expect(spoilers[1].kind, 'collapse');
      expect(spoilers[2].kind, 'hide');
      expect(spoilers[2].title, '回复可见');

      final media = doc.blocks.whereType<BbMediaNode>().toList();
      expect(media.length, 3);
      expect(media[0].kind, BbMediaKind.audio);
      expect(media[0].title, '校歌');
      expect(media[1].kind, BbMediaKind.video);
      expect(media[2].kind, BbMediaKind.media);
      // Discuz dimension attribute should not become the title.
      expect(media[2].title, isNull);
    });

    test('extracts quote jump metadata and intercepts Hepan internal URLs', () {
      const raw = '''
[quote][size=2][url=forum.php?mod=redirect&goto=findpost&pid=41912155&ptid=2513226][color=#999999]bob 发表于 2026-12-29 12:00[/color][/url][/size]
原楼层引用正文[/quote]

欢迎 @cheems 讨论，但邮箱 foo@uestc.edu.cn 不应被识别为 mention。
''';
      final doc = BbCodeParser.parse(raw);
      final quote = doc.blocks.whereType<BbQuoteNode>().single;
      expect(quote.hasJumpTarget, isTrue);
      expect(quote.targetThreadId, 2513226);
      expect(quote.targetPid, '41912155');
      expect(quote.author, 'bob');

      final mentions = doc.blocks
          .whereType<BbParagraphNode>()
          .expand((p) => p.children)
          .whereType<BbMentionNode>()
          .toList();
      expect(mentions.length, 1);
      expect(mentions.single.username, 'cheems');

      // Internal route interception (never escapes to bbs.uestc.edu.cn)
      expect(
        parseInternalHepanRoute(
          'https://bbs.uestc.edu.cn/forum.php?mod=viewthread&tid=2513226&floor=8',
        )?.route,
        '/thread/2513226?floor=8',
      );
      expect(
        parseInternalHepanRoute(
          'https://bbs.uestc.edu.cn/home.php?mod=space&uid=6688',
        )?.route,
        '/author/6688',
      );
      expect(
        parseInternalHepanRoute(
          'https://bbs.uestc.edu.cn/space-uid-9527.html',
        )?.route,
        '/author/9527',
      );
      expect(
        parseInternalHepanRoute(
          'https://bbs.uestc.edu.cn/forum-174-1.html',
        )?.route,
        '/forums?fid=174',
      );
      expect(
        parseInternalHepanRoute('https://github.com/flutter/flutter'),
        isNull,
      );
    });

    test('parses Markdown /goto/ quote header into structured BbQuoteNode', () {
      const raw = '''
> 某同学 发表于 [2026-01-19 21:20](/goto/41644468)
> 这是原楼被引用的内容

这是回复正文
''';
      final doc = BbCodeParser.parse(raw);
      final quote = doc.blocks.whereType<BbQuoteNode>().single;
      expect(quote.header, '某同学 发表于 2026-01-19 21:20');
      expect(quote.author, '某同学');
      expect(quote.targetPid, '41644468');
      expect(quote.hasJumpTarget, isTrue);
      final quoteBody = quote.children
          .whereType<BbParagraphNode>()
          .expand((p) => p.children)
          .map((n) => n.toPlainText())
          .join();
      expect(quoteBody, '这是原楼被引用的内容');
      expect(quoteBody, isNot(contains('/goto/')));

      final replyBody = doc.blocks
          .whereType<BbParagraphNode>()
          .single
          .children
          .map((n) => n.toPlainText())
          .join();
      expect(replyBody, '这是回复正文');
    });
  });

  group('Combinable ThreadFilterState, B3 locate, B4 export & BUG-5 download',
      () {
    test('builds combinable filter query parameters cleanly', () {
      const combined = ThreadFilterState(
        order: ThreadSortOrder.hot,
        onlyOp: true,
        hasImages: true,
        summary: true,
      );
      expect(
        combined.toQueryParameters(page: 2, pageSize: 20),
        <String, dynamic>{
          'page': 2,
          'page_size': 20,
          'order': 'hot',
          'only_op': 1,
          'has_images': 1,
          'summary': 1,
        },
      );

      // author_id takes precedence over only_op
      final byAuthor = combined.copyWith(authorId: 42, authorName: 'alice');
      final q = byAuthor.toQueryParameters();
      expect(q['author_id'], 42);
      expect(q.containsKey('only_op'), isFalse);
      expect(q['order'], 'hot');
      expect(q['has_images'], 1);
      expect(q['summary'], 1);
    });

    test('calls B3 locate, B4 export, BUG-5 attachment download, B6 emojis & B5 parse',
        () async {
      RequestOptions? lastLocateReq;
      RequestOptions? lastExportReq;
      RequestOptions? lastAttachReq;

      final client = await _buildMockClient((opts) async {
        if (opts.path == '/api/thread/2513226/locate') {
          lastLocateReq = opts;
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'page': 4,
            'floor': 68,
            'source_post_id': '41918888',
          });
        }
        if (opts.path == '/api/threads/2513226/export') {
          lastExportReq = opts;
          return ResponseBody.fromBytes(
            utf8.encode('# 导出标题\n\n第1楼正文'),
            200,
            headers: <String, List<String>>{
              Headers.contentTypeHeader: <String>['text/markdown; charset=utf-8'],
            },
          );
        }
        if (opts.path == '/attachment/777') {
          lastAttachReq = opts;
          return ResponseBody.fromBytes(
            <int>[0x25, 0x50, 0x44, 0x46],
            200,
            headers: <String, List<String>>{
              Headers.contentTypeHeader: <String>['application/pdf'],
            },
          );
        }
        if (opts.path == '/api/emojis') {
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'total': 1,
            'items': <Map<String, dynamic>>[
              <String, dynamic>{
                'key': 'a-12',
                'prefix': 'a',
                'code': '12',
                'token': '[a:12]',
                'category': 'alu',
                'category_label': '阿鲁经典',
                'url': '/emoji/a-12',
              },
            ],
          });
        }
        if (opts.path == '/api/threads/2513226') {
          return _jsonResp(<String, dynamic>{
            'thread': <String, dynamic>{
              'thread_id': 2513226,
              'forum_id': 174,
              'forum_name': '就业创业',
              'subject': '测试主帖',
              'author': 'op_user',
              'reply_count': 12,
            },
            'page': 1,
            'total_posts': 13,
            'total_pages': 1,
            'topic_map': <String, dynamic>{
              'total_posts': 13,
              'participant_count': 6,
              'image_count': 3,
              'hot_floors': <int>[2, 9],
              'participants': <Map<String, dynamic>>[
                <String, dynamic>{
                  'author_id': 101,
                  'author': 'op_user',
                  'post_count': 4,
                  'first_seq': 1,
                },
              ],
            },
            'timeline_meta': <String, dynamic>{
              'first_posted_at': 1766900000,
              'last_posted_at': 1766999000,
              'date_anchors': <List<int>>[
                <int>[1, 1766900000],
                <int>[10, 1766990000],
              ],
            },
            'posts': <Map<String, dynamic>>[
              <String, dynamic>{
                'source_post_id': '41912102',
                'sequence_no': 1,
                'author': 'op_user',
                'content': '主楼',
                'cross_reply_count': 5,
                'is_author_muted': false,
                'essence_reason': '高赞',
              },
            ],
          });
        }
        return _jsonResp(<String, dynamic>{'ok': true});
      });

      const filter = ThreadFilterState(
        order: ThreadSortOrder.hot,
        hasImages: true,
      );
      final loc = await client.locateThreadFloor(
        2513226,
        floor: 68,
        filter: filter,
      );
      expect(loc.found, isTrue);
      expect(loc.page, 4);
      expect(loc.floor, 68);
      expect(loc.sourcePostId, '41918888');
      expect(lastLocateReq?.queryParameters['order'], 'hot');
      expect(lastLocateReq?.queryParameters['has_images'], 1);

      final md = await client.exportThreadMarkdown(2513226, filter: filter);
      expect(md, contains('# 导出标题'));
      expect(lastExportReq?.queryParameters['format'], 'markdown');
      expect(lastExportReq?.queryParameters['order'], 'hot');

      final pdfBytes = await client.downloadAttachmentBytes(
        777,
        originalUrl: 'https://bbs.fuckuestc.com/attachment/777',
      );
      expect(pdfBytes, <int>[0x25, 0x50, 0x44, 0x46]);
      expect(
        lastAttachReq?.headers['Authorization'],
        'Bearer test_bearer_token',
      );

      final emojis = await client.fetchEmojis();
      expect(emojis.length, 1);
      expect(emojis.single.code, '[a:12]');

      final detail = await client.fetchThreadDetailFiltered(
        2513226,
        filter: filter,
      );
      expect(detail.topicMap?.participantCount, 6);
      expect(detail.topicMap?.hotFloors, <int>[2, 9]);
      expect(detail.timelineMeta?.dateAnchors.length, 2);
      expect(detail.posts.single.crossReplyCount, 5);
      expect(detail.posts.single.essenceReason, '高赞');
      // Round-trip serialization equality
      expect(ThreadDetailResponse.fromJson(detail.toJson()), detail);
    });
  });

  group('XShareSheet multi-floor collage, QR matrix & pixelRatio cap', () {
    test('computeShareCardPixelRatio guards GPU OOM <= 12000px height', () {
      expect(computeShareCardPixelRatio(800), 3.0);
      expect(computeShareCardPixelRatio(5000), closeTo(2.4, 0.01));
      expect(5000 * computeShareCardPixelRatio(5000), lessThanOrEqualTo(12000));
      final tallRatio = computeShareCardPixelRatio(9000);
      expect(9000 * tallRatio, lessThanOrEqualTo(12000.5));
      expect(tallRatio, greaterThanOrEqualTo(1.0));
    });

    test('QrMatrix encodes URL into valid square matrix with finder pattern',
        () {
      final qr = QrMatrix.encode('https://bbs.fuckuestc.com/thread/2513226');
      expect(qr.size, greaterThanOrEqualTo(21));
      expect(qr.modules.length, qr.size);
      // Top-left 7x7 finder outer border is dark
      expect(qr.modules[0][0], isTrue);
      expect(qr.modules[0][6], isTrue);
      expect(qr.modules[6][0], isTrue);
      expect(qr.modules[3][3], isTrue);
    });

    testWidgets(
        'renders multi-floor collage, switches all 8 themes, toggles 宽版/窄版, opaque poster backdrop & exports PNG',
        (tester) async {
      tester.view.physicalSize = const Size(520, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeShare = _FakeNativeShareService();
      const thread = ThreadMeta(
        threadId: 2513226,
        forumId: 174,
        forumName: '就业创业',
        subject: '秋招全记录与薪资对比',
        author: 'alice',
        replyCount: 18,
      );
      final payload = XSharePayload.multi(
        thread: thread,
        selectedPosts: const <PostItem>[
          PostItem(
            sourcePostId: '1001',
            sequenceNo: 1,
            author: 'alice',
            content: '主楼总结：[code=py]\nprint("offer")\n[/code]',
            isOp: true,
            supportCount: 22,
          ),
          PostItem(
            sourcePostId: '1002',
            sequenceNo: 2,
            author: 'bob',
            content: '二楼补充：强烈建议看 https://example.com/guide',
            supportCount: 9,
          ),
        ],
      );

      await tester.pumpWidget(
        _wrapTestApp(
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () => showXShareSheet(context, payload: payload),
                child: const Text('打开拼图分享'),
              ),
            ),
          ),
          extraOverrides: <Override>[
            nativeShareServiceProvider.overrideWithValue(fakeShare),
          ],
        ),
      );

      await tester.tap(find.text('打开拼图分享'));
      await tester.pumpAndSettle();

      expect(XShareLayout.values, hasLength(8));
      expect(find.text('多楼拼图分享（2 楼）'), findsOneWidget);
      expect(find.byKey(const Key('x_share_card_thread')), findsOneWidget);
      expect(find.byKey(const Key('x_share_qr_widget')), findsOneWidget);
      expect(find.text('bbs.fuckuestc.com/thread/2513226'), findsOneWidget);

      // Verify 宽版 / 窄版 toggle (`Key('x_share_width_toggle')`)
      expect(find.byKey(const Key('x_share_width_toggle')), findsOneWidget);
      expect(find.text('窄版 · 手机'), findsOneWidget);
      await tester.tap(find.byKey(const Key('x_share_width_toggle')));
      await tester.pumpAndSettle();
      expect(find.text('宽版 · 桌面'), findsOneWidget);
      await tester.tap(find.byKey(const Key('x_share_width_toggle')));
      await tester.pumpAndSettle();
      expect(find.text('窄版 · 手机'), findsOneWidget);

      // Switch through ALL 8 unified themes (4 App + 4 Web)
      for (final style in XShareLayout.values) {
        final chipFinder = find.byKey(Key('x_share_layout_${style.name}'));
        await tester.ensureVisible(chipFinder);
        await tester.pumpAndSettle();
        await tester.tap(chipFinder);
        await tester.pumpAndSettle();
        expect(
          find.byKey(Key('x_share_card_${style.name}')),
          findsOneWidget,
          reason: 'Theme ${style.name} (${style.label}) must render',
        );
      }

      // Verify floating left/right preview arrows cycle seamlessly across all 8 styles (wrapping)
      expect(find.byKey(const Key('x_share_style_prev_btn')), findsOneWidget);
      expect(find.byKey(const Key('x_share_style_next_btn')), findsOneWidget);
      // Currently on last style (`webEditorial`); tapping next wraps back to `thread`
      await tester.tap(find.byKey(const Key('x_share_style_next_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('x_share_card_thread')), findsOneWidget);
      // Tapping prev wraps back to `webEditorial`
      await tester.tap(find.byKey(const Key('x_share_style_prev_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('x_share_card_webEditorial')), findsOneWidget);
      // Tapping next twice lands on `chat`
      await tester.tap(find.byKey(const Key('x_share_style_next_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('x_share_style_next_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('x_share_card_chat')), findsOneWidget);

      // Switch to poster theme and verify 100% opaque backdrop & gradient colors (WYSIWYG)
      final posterChip = find.byKey(const Key('x_share_layout_poster'));
      await tester.ensureVisible(posterChip);
      await tester.pumpAndSettle();
      await tester.tap(posterChip);
      await tester.pumpAndSettle();

      final posterCardFinder = find.byKey(const Key('x_share_card_poster'));
      expect(posterCardFinder, findsOneWidget);
      final posterContainer = tester.widget<Container>(posterCardFinder);
      final posterDeco = posterContainer.decoration! as BoxDecoration;
      final gradient = posterDeco.gradient! as LinearGradient;
      for (final stopColor in gradient.colors) {
        expect((stopColor.a * 255).round(), 255);
      }
      final backdropBox = tester.widget<ColoredBox>(
        find
            .ancestor(
              of: posterCardFinder,
              matching: find.byType(ColoredBox),
            )
            .first,
      );
      expect((backdropBox.color.a * 255).round(), 255);

      // Toggle Hide Mirror -> footer switches to bbs.uestc.edu.cn
      final hideMirrorFinder =
          find.byKey(const Key('x_share_hide_mirror_toggle'));
      await tester.ensureVisible(hideMirrorFinder);
      await tester.pumpAndSettle();
      await tester.tap(hideMirrorFinder);
      await tester.pumpAndSettle();
      expect(find.text('bbs.uestc.edu.cn/thread/2513226'), findsOneWidget);

      // Toggle QR off
      final qrToggleFinder = find.byKey(const Key('x_share_qr_toggle'));
      await tester.ensureVisible(qrToggleFinder);
      await tester.pumpAndSettle();
      await tester.tap(qrToggleFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('x_share_qr_widget')), findsNothing);

      // Save PNG invokes NativeShareService with real opaque PNG bytes (\x89PNG)
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('x_share_save_png_btn')));
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pumpAndSettle();

      expect(fakeShare.lastSavedBytes, isNotNull);
      expect(fakeShare.lastSavedBytes!.length, greaterThan(32));
      expect(
        fakeShare.lastSavedBytes!.sublist(0, 4),
        <int>[0x89, 0x50, 0x4E, 0x47],
      );
      expect(fakeShare.lastSavedFileName, contains('qingshuihepan_t2513226_m2'));

      // Decode captured poster PNG and verify corner pixel alpha is 255 (opaque)
      await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(fakeShare.lastSavedBytes!);
        final frame = await codec.getNextFrame();
        final rgba = await frame.image.toByteData();
        frame.image.dispose();
        codec.dispose();
        expect(rgba, isNotNull);
        final bytes = rgba!.buffer.asUint8List();
        // Top-left pixel alpha byte (index 3) and bottom-right pixel alpha byte
        expect(bytes[3], 255);
        expect(bytes[bytes.length - 1], 255);
      });
      expect(tester.takeException(), isNull);
    });
  });

  group('ThreadScreen parity UI: BUG-5 reply attachment, muted floor, collage & composer',
      () {
    testWidgets(
        'renders reply attachments, muted floor collapse, topic map, multi-select collage & emoji panel',
        (tester) async {
      tester.view.physicalSize = const Size(640, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeShare = _FakeNativeShareService();
      const detail = ThreadDetailResponse(
        thread: ThreadMeta(
          threadId: 2513226,
          opPostId: '41912102',
          forumId: 174,
          forumName: '就业创业',
          subject: '带附件与屏蔽楼层的测试贴',
          author: 'alice',
          authorId: 101,
          replyCount: 2,
          supportCount: 10,
        ),
        totalPosts: 3,
        topicMap: ThreadTopicMap(
          totalPosts: 3,
          participantCount: 3,
          hotFloors: <int>[2],
          participants: <TopicMapParticipant>[
            TopicMapParticipant(authorId: 101, author: 'alice', postCount: 1),
            TopicMapParticipant(authorId: 102, author: 'bob', postCount: 1),
          ],
        ),
        posts: <PostItem>[
          PostItem(
            sourcePostId: '41912102',
            sequenceNo: 1,
            author: 'alice',
            authorId: 101,
            content: '主楼含剧透：\n[spoiler=展开看答案]答案是 42[/spoiler]',
            isOp: true,
            supportCount: 10,
          ),
          PostItem(
            sourcePostId: '41912155',
            sequenceNo: 2,
            author: 'bob',
            authorId: 102,
            content: '这是二楼带非图片 PDF 附件的回复',
            attachments: <AttachmentItem>[
              AttachmentItem(
                attachmentId: 8801,
                filename: 'interview_guide.pdf',
                size: 204800,
              ),
            ],
          ),
          PostItem(
            sourcePostId: '41912201',
            sequenceNo: 3,
            author: 'spam_user',
            authorId: 103,
            content: '被屏蔽作者的回复正文',
            isAuthorMuted: true,
          ),
        ],
      );

      await tester.pumpWidget(
        _wrapTestApp(
          const ThreadScreen(
            threadId: 2513226,
            initialDetail: detail,
          ),
          extraOverrides: <Override>[
            nativeShareServiceProvider.overrideWithValue(fakeShare),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Topic map present
      expect(find.byKey(const Key('x_thread_topic_map')), findsOneWidget);

      // Spoiler collapsed initially, expands on tap
      expect(find.text('答案是 42'), findsNothing);
      await tester.tap(find.text('展开看答案 · 点击展开'));
      await tester.pumpAndSettle();
      expect(find.text('答案是 42'), findsOneWidget);

      // BUG-5: Reply floor non-image attachment card rendered!
      expect(find.byKey(const Key('x_attachment_file_8801')), findsOneWidget);
      expect(find.text('interview_guide.pdf'), findsOneWidget);

      // B5: Muted floor collapsed initially, expands on tap
      expect(find.byKey(const Key('x_muted_floor_41912201')), findsOneWidget);
      expect(find.text('被屏蔽作者的回复正文'), findsNothing);
      await tester.tap(find.byKey(const Key('x_muted_floor_41912201')));
      await tester.pumpAndSettle();
      expect(find.text('被屏蔽作者的回复正文'), findsOneWidget);

      // Reply composer starts collapsed with channel badge; tapping pill expands
      // borderless editor & emoji panel cleanly.
      expect(find.byKey(const Key('x_reply_channel_badge')), findsOneWidget);
      expect(find.byKey(const Key('x_reply_collapsed_trigger')), findsOneWidget);
      await tester.tap(find.byKey(const Key('x_reply_collapsed_trigger')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('x_reply_emoji_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('x_reply_emoji_panel')), findsOneWidget);

      // Multi-select collage mode
      await tester.tap(find.byKey(const Key('x_thread_collage_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('x_thread_collage_dock')), findsOneWidget);
      await tester.tapAt(
        tester.getCenter(find.byKey(const Key('x_collage_check_41912155'))),
      );
      await tester.pumpAndSettle();
      expect(find.text('已选 1 楼'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'BUG-6: ThreadScreen with targetFloor calls B3 locate and loads resolved page',
        (tester) async {
      tester.view.physicalSize = const Size(640, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var locatedCalled = false;
      int? requestedLocatePageSize;
      int? requestedThreadPage;
      int? requestedThreadPageSize;
      final client = await _buildMockClient((opts) async {
        if (opts.path == '/api/thread/2513226/locate') {
          locatedCalled = true;
          requestedLocatePageSize =
              int.tryParse('${opts.queryParameters['page_size'] ?? ''}');
          return _jsonResp(<String, dynamic>{
            'ok': true,
            'thread_id': 2513226,
            'page': 3,
            'page_size': 30,
            'floor': 45,
            'source_post_id': '41990045',
            'fell_back': false,
          });
        }
        if (opts.path == '/api/threads/2513226') {
          requestedThreadPage =
              int.tryParse('${opts.queryParameters['page'] ?? 1}');
          requestedThreadPageSize =
              int.tryParse('${opts.queryParameters['page_size'] ?? ''}');
          return _jsonResp(<String, dynamic>{
            'thread': <String, dynamic>{
              'thread_id': 2513226,
              'forum_id': 174,
              'forum_name': '就业创业',
              'subject': '跨页跳楼测试贴',
              'author': 'op',
              'reply_count': 60,
            },
            'page': requestedThreadPage ?? 3,
            'page_size': 30,
            'total_posts': 61,
            'total_pages': 3,
            'essence_meta': <String, dynamic>{'selected_count': 12},
            'posts': <Map<String, dynamic>>[
              <String, dynamic>{
                'source_post_id': '41990045',
                'sequence_no': 45,
                'author': 'floor45_user',
                'content': '成功跨页定位到第 45 楼！',
              },
            ],
          });
        }
        return _jsonResp(<String, dynamic>{'ok': true});
      });

      final readingStore = MemoryReadingPreferencesStore();
      await readingStore.write(const ReadingPreferences(postsPerPage: 30));

      await tester.pumpWidget(
        _wrapTestApp(
          const ThreadScreen(
            threadId: 2513226,
            targetFloor: 45,
          ),
          extraOverrides: <Override>[
            fuckUestcClientProvider.overrideWithValue(client),
            readingPreferencesStoreProvider.overrideWithValue(readingStore),
          ],
        ),
      );
      await tester.pumpAndSettle(const Duration(milliseconds: 1400));

      expect(locatedCalled, isTrue);
      expect(requestedLocatePageSize, 30);
      expect(requestedThreadPage, 3);
      expect(requestedThreadPageSize, 30);
      expect(find.text('成功跨页定位到第 45 楼！'), findsOneWidget);
      expect(find.text('#45楼'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('B3 ThreadLocateResult parses thread_id, page_size, and fell_back & B5 essence_meta',
        () {
      final loc = ThreadLocateResult.fromJson(const <String, dynamic>{
        'ok': true,
        'thread_id': 2513226,
        'page': 4,
        'page_size': 20,
        'floor': 68,
        'source_post_id': '41990068',
        'fell_back': true,
      });
      expect(loc.ok, isTrue);
      expect(loc.threadId, 2513226);
      expect(loc.page, 4);
      expect(loc.pageSize, 20);
      expect(loc.floor, 68);
      expect(loc.sourcePostId, '41990068');
      expect(loc.fellBack, isTrue);

      final detail = ThreadDetailResponse.fromJson(const <String, dynamic>{
        'thread': <String, dynamic>{
          'thread_id': 2513226,
          'forum_id': 174,
          'forum_name': '就业创业',
          'subject': '测试',
          'author': 'op',
        },
        'page': 1,
        'page_size': 20,
        'total_posts': 1,
        'total_pages': 1,
        'essence_meta': <String, dynamic>{'mode': 'summary', 'count': 5},
        'posts': <dynamic>[],
      });
      expect(detail.essenceMeta?['mode'], 'summary');
      expect(detail.essenceMeta?['count'], 5);
    });

    testWidgets(
        'Page 2 thread detail does NOT hijack #25 OP reply as #1楼',
        (tester) async {
      tester.view.physicalSize = const Size(640, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const page2Detail = ThreadDetailResponse(
        thread: ThreadMeta(
          threadId: 2513226,
          opPostId: '41912102',
          forumId: 174,
          forumName: '就业创业',
          subject: '第二页楼主回复楼号校验贴',
          author: 'alice',
          authorId: 101,
          replyCount: 40,
        ),
        page: 2,
        totalPosts: 41,
        totalPages: 3,
        posts: <PostItem>[
          PostItem(
            sourcePostId: '41912424',
            sequenceNo: 24,
            author: 'bob',
            authorId: 102,
            content: '第24楼普通回复',
          ),
          PostItem(
            sourcePostId: '41912425',
            sequenceNo: 25,
            author: 'alice',
            authorId: 101,
            content: '楼主在第25楼的补充回复',
            isOp: true,
          ),
        ],
      );

      await tester.pumpWidget(
        _wrapTestApp(
          const ThreadScreen(
            threadId: 2513226,
            initialDetail: page2Detail,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Page 2 without floor #1 MUST render compact header, NOT _OpPostBlock
      expect(find.byKey(const Key('x_thread_compact_header')), findsOneWidget);
      expect(
        find.byKey(const Key('x_thread_op_unified_action_bar')),
        findsNothing,
      );
      expect(find.text('#1楼'), findsNothing);
      expect(find.text('#24楼'), findsOneWidget);
      expect(find.text('#25楼'), findsOneWidget);
      expect(find.text('楼主在第25楼的补充回复'), findsOneWidget);
      expect(find.text('楼主'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'multi-select collage toggles selection when tapping OP or reply post card body',
        (tester) async {
      tester.view.physicalSize = const Size(640, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const detail = ThreadDetailResponse(
        thread: ThreadMeta(
          threadId: 2513226,
          opPostId: '41912102',
          forumId: 174,
          forumName: '就业创业',
          subject: '整卡点击多选拼图测试',
          author: 'alice',
          authorId: 101,
          replyCount: 1,
        ),
        totalPosts: 2,
        posts: <PostItem>[
          PostItem(
            sourcePostId: '41912102',
            sequenceNo: 1,
            author: 'alice',
            authorId: 101,
            content: '点击主楼正文区域也能选中',
            isOp: true,
          ),
          PostItem(
            sourcePostId: '41912155',
            sequenceNo: 2,
            author: 'bob',
            authorId: 102,
            content: '点击二楼正文区域也能选中',
          ),
        ],
      );

      await tester.pumpWidget(
        _wrapTestApp(
          const ThreadScreen(
            threadId: 2513226,
            initialDetail: detail,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('x_thread_collage_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('x_collage_card_41912102')), findsOneWidget);
      expect(find.byKey(const Key('x_collage_card_41912155')), findsOneWidget);

      // Tap OP body text directly (not the checkbox!)
      await tester.tapAt(tester.getCenter(find.text('点击主楼正文区域也能选中')));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 楼'), findsOneWidget);
      expect(
        tester
            .widget<Checkbox>(find.byKey(const Key('x_collage_check_41912102')))
            .value,
        isTrue,
      );

      // Tap reply body text directly (not the checkbox!)
      await tester.tapAt(tester.getCenter(find.text('点击二楼正文区域也能选中')));
      await tester.pumpAndSettle();
      expect(find.text('已选 2 楼'), findsOneWidget);
      expect(
        tester
            .widget<Checkbox>(find.byKey(const Key('x_collage_check_41912155')))
            .value,
        isTrue,
      );

      // Tap OP body text again to deselect
      await tester.tapAt(tester.getCenter(find.text('点击主楼正文区域也能选中')));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 楼'), findsOneWidget);
      expect(
        tester
            .widget<Checkbox>(find.byKey(const Key('x_collage_check_41912102')))
            .value,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('XBbCodeView widget rendering', () {
    testWidgets('renders table, media card, and triggers quote jump callback',
        (tester) async {
      int? jumpedTid;
      String? jumpedPid;

      await tester.pumpWidget(
        _wrapTestApp(
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: XBbCodeView.fromRaw(
              '[quote][url=forum.php?mod=redirect&goto=findpost&pid=5555&ptid=2513226]张三 发表于 2026-12-29[/url]\n'
              '引用正文[/quote]\n\n'
              '| 项 | 值 |\n| --- | --- |\n| CPU | 8核 |\n\n'
              '[audio=录音]https://example.com/rec.mp3[/audio]',
              onQuoteJump: ({threadId, floor, pid}) {
                jumpedTid = threadId;
                jumpedPid = pid;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('CPU'), findsOneWidget);
      expect(find.text('8核'), findsOneWidget);
      expect(find.text('录音'), findsOneWidget);
      expect(find.text('查看原楼'), findsOneWidget);

      await tester.tap(find.text('查看原楼'));
      await tester.pumpAndSettle();
      expect(jumpedTid, 2513226);
      expect(jumpedPid, '5555');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'renders Markdown /goto/ quote header cleanly and triggers jump with pid',
        (tester) async {
      String? jumpedPid;
      await tester.pumpWidget(
        _wrapTestApp(
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: XBbCodeView.fromRaw(
              '> 清水同学 发表于 [2026-01-19 21:20](/goto/41644468)\n'
              '> 原楼核心观点\n\n'
              '完全赞同',
              onQuoteJump: ({threadId, floor, pid}) {
                jumpedPid = pid;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('清水同学 发表于 2026-01-19 21:20'), findsOneWidget);
      expect(find.text('原楼核心观点'), findsOneWidget);
      expect(find.text('完全赞同'), findsOneWidget);
      expect(find.textContaining('/goto/41644468'), findsNothing);
      expect(find.text('查看原楼'), findsOneWidget);

      await tester.tap(find.text('查看原楼'));
      await tester.pumpAndSettle();
      expect(jumpedPid, '41644468');
      expect(tester.takeException(), isNull);
    });
  });
}
