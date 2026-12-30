import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/features/thread/thread_screen.dart';
import 'package:fuckuestc_app/shared/state/app_state.dart';
import 'package:fuckuestc_app/shared/widgets/x_bbcode_view.dart';
import 'package:fuckuestc_app/shared/widgets/x_feed_card.dart';
import 'package:fuckuestc_app/shared/widgets/x_lightbox.dart';
import 'package:fuckuestc_app/shared/widgets/x_media_grid.dart';
import 'package:fuckuestc_app/shared/widgets/x_motion_widgets.dart';

Widget _wrap(Widget child, {Size size = const Size(390, 844)}) {
  return ProviderScope(
    overrides: <Override>[
      xNetworkImagesEnabledProvider.overrideWithValue(false),
    ],
    child: MaterialApp(
      theme: XTheme.build(XThemeMode.light),
      home: MediaQuery(
        data: MediaQueryData(size: size),
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  group('XFeedCard compact X density & excerpt dedup', () {
    testWidgets('author header aligns near top of avatar and dedups identical excerpt',
        (tester) async {
      const item = FeedCardItem(
        threadId: 2514001,
        forumId: 25,
        forumName: '学术交流',
        subject: '求微波工程开卷资料 有偿',
        excerpt: '求微波工程开卷资料 有偿',
        author: '也也也',
        authorId: 1001,
        replyCount: 16,
      );

      await tester.pumpWidget(_wrap(const XFeedCard(item: item)));
      await tester.pumpAndSettle();

      // Identical excerpt must be suppressed (subject shown exactly once).
      expect(find.text('求微波工程开卷资料 有偿'), findsOneWidget);

      // Author text top aligns cleanly with avatar top (zero 48dp header bloat).
      final authorTop = tester.getTopLeft(find.text('也也也')).dy;
      final subjectTop = tester.getTopLeft(find.text('求微波工程开卷资料 有偿')).dy;
      expect(subjectTop - authorTop, lessThan(28.0));
    });

    testWidgets(
        'pure-text cards alternate naturally in height and show 显示更多 when truncated',
        (tester) async {
      const shortItem = FeedCardItem(
        threadId: 2514002,
        forumId: 25,
        forumName: '水手之家',
        subject: '人工智能挑战课投多少',
        excerpt: '投了62依旧system我真瘫坐眩晕了',
        author: 'alice',
        authorId: 1002,
        replyCount: 14,
      );
      const longItem = FeedCardItem(
        threadId: 2514003,
        forumId: 312,
        forumName: '就业创业',
        subject: 'offer帮选，华为or海光？',
        excerpt: '博主目前有两个offer在犹豫，基本情况如下：\n\n'
            '1. 华为：base 30w，成都高新，周末双休，组内氛围还行，技术栈偏向通信与底层驱动。\n\n'
            '2. 海光：base 34w，天府软件园，工作强度差不多，年终看部门绩效与评级…',
        excerptTruncated: true,
        author: '知南',
        authorId: 1003,
        replyCount: 28,
      );

      await tester.pumpWidget(
        _wrap(
          const SingleChildScrollView(
            child: Column(
              children: <Widget>[
                XFeedCard(key: Key('short_card'), item: shortItem),
                XFeedCard(key: Key('long_card'), item: longItem),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final shortH = tester.getSize(find.byKey(const Key('short_card'))).height;
      final longH = tester.getSize(find.byKey(const Key('long_card'))).height;
      // Long multi-paragraph post expands significantly taller than short 1-liner.
      expect(longH - shortH, greaterThan(90.0));
      expect(find.text('显示更多'), findsOneWidget);
    });
  });

  group('XMediaGrid wide single image & horizontal multi-image carousel', () {
    testWidgets('single tall portrait image spans 100% width with top crop & 长图 badge',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const portraitItem = XMediaItem(
        heroTag: 'test:single:portrait',
        previewUrl: '/attachment-preview/1',
        originalUrl: '/attachment/1',
        aspectMode: 'portrait',
        width: 600,
        height: 1400,
      );

      await tester.pumpWidget(
        _wrap(
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: XMediaGrid(items: <XMediaItem>[portraitItem]),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final box = tester.getSize(
        find.byKey(const Key('x_media_single_container')),
      );
      // Width fills the full 366px container (never shrunk narrow!) and is wider than tall.
      expect(box.width, closeTo(366.0, 2.0));
      expect(box.width, greaterThan(box.height));
      expect(box.height, lessThanOrEqualTo(275.5));
      expect(find.text('长图'), findsOneWidget);
    });

    testWidgets(
        'two portrait screenshots render X-style 2-up split while unknown-dim portra stays carousel',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const twoPortraits = <XMediaItem>[
        XMediaItem(
          heroTag: 'test:2p:0',
          previewUrl: '/attachment-preview/201',
          originalUrl: '/attachment/201',
          width: 720,
          height: 1500,
        ),
        XMediaItem(
          heroTag: 'test:2p:1',
          previewUrl: '/attachment-preview/202',
          originalUrl: '/attachment/202',
          width: 720,
          height: 1500,
        ),
      ];

      await tester.pumpWidget(
        _wrap(
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: XMediaGrid(items: twoPortraits),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('x_media_two_up_portrait')), findsOneWidget);
      expect(find.byKey(const Key('x_media_carousel')), findsNothing);
      final leftBox = tester.getRect(find.byKey(const Key('x_media_tile_0')));
      final rightBox = tester.getRect(find.byKey(const Key('x_media_tile_1')));
      expect(leftBox.width, closeTo(rightBox.width, 2.0));
      expect(rightBox.left - leftBox.right, closeTo(4.0, 1.0));

      // Backend legacy default aspectMode='portra' with null dims must NOT mis-split.
      const unknownDimPair = <XMediaItem>[
        XMediaItem(
          heroTag: 'test:2u:0',
          previewUrl: '/attachment-preview/203',
          originalUrl: '/attachment/203',
          aspectMode: 'portra',
        ),
        XMediaItem(
          heroTag: 'test:2u:1',
          previewUrl: '/attachment-preview/204',
          originalUrl: '/attachment/204',
          aspectMode: 'portra',
        ),
      ];
      await tester.pumpWidget(
        _wrap(
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: XMediaGrid(items: unknownDimPair),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('x_media_carousel')), findsOneWidget);
      expect(find.byKey(const Key('x_media_two_up_portrait')), findsNothing);
      // Counter badge is anchored to left of active card, not peeking right card.
      final carouselLeft =
          tester.getTopLeft(find.byKey(const Key('x_media_carousel'))).dx;
      final counterLeft = tester
          .getTopLeft(find.byKey(const Key('x_media_carousel_counter')))
          .dx;
      expect(counterLeft - carouselLeft, lessThan(20.0));
    });

    testWidgets(
        'multi-image carousel swipes horizontally inside XAnimatedTabView without switching tabs',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final items = List<XMediaItem>.generate(
        3,
        (i) => XMediaItem(
          heroTag: 'test:multi:$i',
          previewUrl: '/attachment-preview/${100 + i}',
          originalUrl: '/attachment/${100 + i}',
        ),
      );

      late TabController tabController;
      await tester.pumpWidget(
        _wrap(
          _CarouselInTabHost(
            items: items,
            onReady: (ctrl) => tabController = ctrl,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('x_media_carousel')), findsOneWidget);
      expect(find.text('1 / 3'), findsOneWidget);
      expect(tabController.index, 0);

      // Drag left on the multi-image carousel -> advances photo to 2 / 3 while
      // keeping the outer Home tab pinned on index 0.
      await tester.drag(
        find.byKey(const Key('x_media_carousel_pageview')),
        const Offset(-280, 0),
      );
      await tester.pumpAndSettle();

      expect(find.text('2 / 3'), findsOneWidget);
      expect(tabController.index, 0);
    });
  });

  group('XBbCodeView multi-image carousel + XLightbox gallery swipe', () {
    testWidgets('consecutive inline attach images open unified swipeable lightbox',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const raw =
          '看看这三张照片\n[attach]501[/attach]\n[attach]502[/attach]\n[attach]503[/attach]';
      final atts = <AttachmentItem>[
        const AttachmentItem(attachmentId: 501, filename: 'a.jpg', isImage: true),
        const AttachmentItem(attachmentId: 502, filename: 'b.jpg', isImage: true),
        const AttachmentItem(attachmentId: 503, filename: 'c.jpg', isImage: true),
      ];

      await tester.pumpWidget(
        _wrap(
          SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: XBbCodeView.fromRaw(
              raw,
              scopeTag: 'post:500',
              attachments: atts,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('x_media_carousel')), findsOneWidget);
      expect(find.text('1 / 3'), findsOneWidget);

      // Tap first image -> opens XLightbox with full 3-image gallery
      await tester.tap(find.byKey(const Key('x_media_tile_0')));
      await tester.pumpAndSettle();
      expect(find.byType(XLightbox), findsOneWidget);
      expect(find.text('1 / 3'), findsWidgets);

      // Horizontal swipe inside XLightbox advances from image 1 to image 2
      await tester.drag(
        find.byKey(const Key('x_lightbox_pageview')),
        const Offset(-320, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
    });
  });

  group('ThreadScreen reply composer focus guard', () {
    testWidgets(
        'closing in-thread search or scrolling never spuriously opens reply composer',
        (tester) async {
      const detail = ThreadDetailResponse(
        thread: ThreadMeta(
          threadId: 2515000,
          forumId: 25,
          forumName: '水手之家',
          subject: '防误弹测试帖',
          author: 'alice',
          authorId: 101,
          replyCount: 2,
        ),
        totalPosts: 3,
        posts: <PostItem>[
          PostItem(
            sourcePostId: '9001',
            sequenceNo: 1,
            author: 'alice',
            authorId: 101,
            content: '主贴内容包含一些测试文字',
            isOp: true,
          ),
          PostItem(
            sourcePostId: '9002',
            sequenceNo: 2,
            author: 'bob',
            authorId: 102,
            content: '二楼测试回复\n[attach]601[/attach]\n[attach]602[/attach]',
            attachments: <AttachmentItem>[
              AttachmentItem(attachmentId: 601, filename: 'r1.jpg', isImage: true),
              AttachmentItem(attachmentId: 602, filename: 'r2.jpg', isImage: true),
            ],
          ),
          PostItem(
            sourcePostId: '9003',
            sequenceNo: 3,
            author: 'charlie',
            authorId: 103,
            content: '三楼测试回复',
          ),
        ],
      );

      await tester.pumpWidget(
        _wrap(const ThreadScreen(threadId: 2515000, initialDetail: detail)),
      );
      await tester.pumpAndSettle();

      // Default reading state: reply bar collapsed, zero mounted TextField.
      expect(find.byKey(const Key('x_reply_collapsed_trigger')), findsOneWidget);
      expect(find.byKey(const Key('x_borderless_reply_field')), findsNothing);

      // Open in-thread search -> type -> close search: MUST NOT expand reply bar!
      await tester.tap(find.byKey(const Key('x_thread_search_toggle_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('x_thread_search_field')),
        '测试',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('x_thread_search_toggle_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('x_borderless_reply_field')), findsNothing);
      expect(find.byKey(const Key('x_reply_collapsed_trigger')), findsOneWidget);

      // Explicit tap on pill expands composer, draft survives collapse.
      await tester.tap(find.byKey(const Key('x_reply_collapsed_trigger')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('x_borderless_reply_field')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('x_borderless_reply_field')),
        '我的草稿',
      );
      await tester.pumpAndSettle();

      // Dragging the thread collapses the composer while keeping the draft text visible in pill.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('x_borderless_reply_field')), findsNothing);
      expect(find.text('草稿：我的草稿'), findsOneWidget);
    });
  });
}

class _CarouselInTabHost extends StatefulWidget {
  const _CarouselInTabHost({
    required this.items,
    required this.onReady,
  });

  final List<XMediaItem> items;
  final ValueChanged<TabController> onReady;

  @override
  State<_CarouselInTabHost> createState() => _CarouselInTabHostState();
}

class _CarouselInTabHostState extends State<_CarouselInTabHost>
    with SingleTickerProviderStateMixin {
  late final TabController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TabController(length: 2, vsync: this);
    widget.onReady(_controller);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return XAnimatedTabView(
      controller: _controller,
      forceTouchSwipeForTesting: true,
      children: <Widget>[
        ListView(
          padding: const EdgeInsets.all(12),
          children: <Widget>[
            XMediaGrid(items: widget.items),
          ],
        ),
        const Center(child: Text('Tab 2')),
      ],
    );
  }
}
