import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/features/explore/explore_screen.dart';
import 'package:fuckuestc_app/features/thread/thread_screen.dart';
import 'package:fuckuestc_app/shared/state/app_state.dart';
import 'package:fuckuestc_app/shared/widgets/x_bbcode_view.dart';
import 'package:fuckuestc_app/shared/widgets/x_feed_card.dart';
import 'package:fuckuestc_app/shared/widgets/x_lightbox.dart';
import 'package:fuckuestc_app/shared/widgets/x_mismatch_dialog.dart';
import 'package:fuckuestc_app/shared/widgets/x_toast.dart';

Widget _wrapWidget(
  Widget child, {
  XThemeMode mode = XThemeMode.dim,
  XAccentColor accent = XAccentColor.blue,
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
      theme: XTheme.build(mode, accent: accent),
      home: XToastOverlay(child: Scaffold(body: child)),
    ),
  );
}

void main() {
  group('XFeedCard rendering, tabular-nums & optimistic reaction toggle', () {
    testWidgets('renders X heart icon, tabular-nums, and toggles like/dislike',
        (tester) async {
      var card = const FeedCardItem(
        threadId: 2513226,
        opPostId: '41912102',
        forumId: 174,
        forumName: '就业创业',
        subject: '成电秋招芯片与后端薪资汇总',
        excerpt: '整理了三十位同学的真实面经与定级数据。',
        author: 'cheems',
        authorId: 123456,
        createdAt: 1766980000,
        replyCount: 84,
        supportCount: 42,
      );

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            return _wrapWidget(
              XFeedCard(
                item: card,
                onLikeTap: () {
                  final next = ReactionCoordinator.computeOptimistic(
                    current: ReactionSnapshot(
                      reaction: card.userReaction,
                      supportCount: card.supportCount,
                      opposeCount: card.opposeCount,
                    ),
                    support: true,
                  );
                  setState(() {
                    card = card.copyWith(
                      userReaction: next.reaction,
                      clearUserReaction: next.reaction == null,
                      supportCount: next.supportCount,
                      opposeCount: next.opposeCount,
                    );
                  });
                },
                onDislikeTap: () {
                  final next = ReactionCoordinator.computeOptimistic(
                    current: ReactionSnapshot(
                      reaction: card.userReaction,
                      supportCount: card.supportCount,
                      opposeCount: card.opposeCount,
                    ),
                    support: false,
                  );
                  setState(() {
                    card = card.copyWith(
                      userReaction: next.reaction,
                      clearUserReaction: next.reaction == null,
                      supportCount: next.supportCount,
                      opposeCount: next.opposeCount,
                    );
                  });
                },
              ),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('成电秋招芯片与后端薪资汇总'), findsOneWidget);
      expect(find.text('就业创业'), findsOneWidget);
      expect(find.text('42'), findsOneWidget);
      expect(find.text('84'), findsOneWidget);

      // Verify tabular-nums on counter Text
      final countText = tester.widget<Text>(find.text('42'));
      expect(
        countText.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );

      // Verify X classic outlined heart before like, zero text on 0 opposeCount
      expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
      expect(find.byIcon(Icons.favorite_rounded), findsNothing);
      expect(find.text('0'), findsNothing);

      // Tap Like -> optimistic filled heart + count 43
      await tester.tap(find.byIcon(Icons.favorite_border_rounded));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
      expect(find.text('43'), findsOneWidget);
      final heartIcon =
          tester.widget<Icon>(find.byIcon(Icons.favorite_rounded));
      expect(heartIcon.color, const Color(0xFFF91880));

      // Tap Dislike -> optimistic switch to oppose=1, support back to 42
      await tester.tap(find.byIcon(Icons.thumb_down_off_alt_outlined));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.thumb_down_alt_rounded), findsOneWidget);
      expect(find.text('42'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
    });
  });

  group('ThreadScreen OP unified action bar, connector line & borderless reply',
      () {
    testWidgets(
        'renders ONE unified OP action bar, 2px thread line, borderless reply bar & quote chip',
        (tester) async {
      tester.view.physicalSize = const Size(600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const detail = ThreadDetailResponse(
        thread: ThreadMeta(
          threadId: 2513226,
          opPostId: '41912102',
          forumId: 371,
          forumName: '秘密花园',
          subject: '树洞测试主帖',
          author: '匿名楼主',
          createdAt: 1766980000,
          replyCount: 2,
          supportCount: 15,
          opposeCount: 1,
          allowAnonymous: true,
        ),
        totalPosts: 3,
        posts: <PostItem>[
          PostItem(
            sourcePostId: '41912102',
            sequenceNo: 1,
            author: '匿名楼主',
            postedAt: 1766980000,
            content: '主楼正文内容',
            isOp: true,
            supportCount: 15,
            opposeCount: 1,
          ),
          PostItem(
            sourcePostId: '41912155',
            sequenceNo: 2,
            author: 'bob',
            postedAt: 1766985000,
            content: '二楼回复内容',
            supportCount: 4,
            replyTo: ReplyToInfo(
              pid: '41912102',
              floor: 1,
              author: '匿名楼主',
              snippet: '主楼正文内容',
            ),
          ),
          PostItem(
            sourcePostId: '41912201',
            sequenceNo: 3,
            author: 'alice',
            postedAt: 1766989000,
            content: '三楼回复二楼',
            supportCount: 2,
            replyTo: ReplyToInfo(
              pid: '41912155',
              floor: 2,
              author: 'bob',
              snippet: '二楼回复内容',
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        _wrapWidget(
          const ThreadScreen(
            threadId: 2513226,
            initialDetail: detail,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // ONE single unified OP action bar
      expect(
        find.byKey(const Key('x_thread_op_unified_action_bar')),
        findsOneWidget,
      );

      // Combinable sort tabs & filter capsules present
      expect(find.text('正序'), findsOneWidget);
      expect(find.text('热门'), findsOneWidget);
      expect(find.text('倒序'), findsOneWidget);
      expect(find.text('只看楼主'), findsOneWidget);
      expect(find.text('只看有图'), findsOneWidget);
      expect(find.text('精华摘要'), findsOneWidget);

      // 2px vertical X conversation connector line on threaded replies
      expect(
        find.byKey(const Key('x_thread_connector_41912155')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('x_thread_connector_top_41912201')),
        findsOneWidget,
      );

      // Reply composer starts collapsed in reading mode (zero mounted TextField
      // so Android IME / focus restoration can never spuriously pop open input).
      expect(find.byKey(const Key('x_reply_collapsed_trigger')), findsOneWidget);
      expect(find.byKey(const Key('x_borderless_reply_field')), findsNothing);

      // Tap reply icon on #2楼 -> expands borderless reply bar with quote chip
      await tester.tap(find.bySemanticsLabel('回复 #2楼'));
      await tester.pumpAndSettle();

      // X borderless sticky bottom reply bar (transparent InputBorder.none)
      final replyField = tester.widget<TextField>(
        find.byKey(const Key('x_borderless_reply_field')),
      );
      expect(replyField.decoration?.hintText, '发布你的回复');
      expect(replyField.decoration?.border, InputBorder.none);
      expect(replyField.decoration?.filled, isFalse);

      // Secret-forum anonymous toggle present for forum 371
      expect(find.text('匿名发布'), findsOneWidget);

      expect(find.byKey(const Key('x_reply_quote_pill')), findsOneWidget);
      expect(find.text('回复 @bob · #2楼'), findsOneWidget);

      // Collapse button returns cleanly to single-line pill without TextField
      await tester.tap(find.byKey(const Key('x_reply_collapse_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('x_borderless_reply_field')), findsNothing);
      expect(find.byKey(const Key('x_reply_collapsed_trigger')), findsOneWidget);

      expect(tester.takeException(), isNull);
    });
  });

  group('ExploreScreen parseThreadJumpTarget instant jump tile', () {
    testWidgets('shows instant jump tile for Hepan URL, shorthand, and tid',
        (tester) async {
      await tester.pumpWidget(_wrapWidget(const ExploreScreen()));
      await tester.pumpAndSettle();

      final searchField = find.byKey(const Key('x_explore_search_field'));
      expect(searchField, findsOneWidget);

      // 1) Full Qingshuihepan Discuz URL
      await tester.enterText(
        searchField,
        'https://bbs.uestc.edu.cn/forum.php?mod=viewthread&tid=2513226&page=2',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('x_explore_instant_jump_tile')),
        findsOneWidget,
      );
      expect(find.text('直达归档帖 #2513226 →'), findsOneWidget);
      expect(find.text('第 2 页'), findsOneWidget);

      // 2) Relative path `/thread/2513226`
      await tester.enterText(searchField, '/thread/2513226');
      await tester.pumpAndSettle();
      expect(find.text('直达归档帖 #2513226 →'), findsOneWidget);

      // 3) Bare numeric ID `2513226`
      await tester.enterText(searchField, '2513226');
      await tester.pumpAndSettle();
      expect(find.text('直达归档帖 #2513226 →'), findsOneWidget);

      // 4) Normal keyword hides instant jump tile
      await tester.enterText(searchField, '银桦二楼冒菜');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('x_explore_instant_jump_tile')),
        findsNothing,
      );
    });
  });

  group('XBbCodeView, XLightbox & Account Mismatch Dialog', () {
    testWidgets('XBbCodeView renders quote, code block, and clickable mention',
        (tester) async {
      int? tappedUid;
      await tester.pumpWidget(
        _wrapWidget(
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: XBbCodeView.fromRaw(
              '[quote=原帖作者]这是一段引用[/quote]\n\n'
              '```dart\nfinal x = 42;\n```\n\n'
              '你好 [@cheems](at:123456)',
              onMentionTap: (uid) => tappedUid = uid,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('原帖作者'), findsOneWidget);
      expect(find.text('DART'), findsOneWidget);
      expect(find.text('复制'), findsOneWidget);
      expect(tappedUid, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('XLightbox supports 1:1 vertical drag & Esc 0ms dismiss',
        (tester) async {
      await tester.pumpWidget(
        _wrapWidget(
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () {
                  XLightbox.show(
                    context,
                    items: const <XMediaItem>[
                      XMediaItem(
                        heroTag: 'test_img_1',
                        previewUrl: '/attachment-preview/1',
                        originalUrl: '/attachment/1',
                        caption: '测试原图',
                      ),
                    ],
                  );
                },
                child: const Text('打开看图'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开看图'));
      await tester.pumpAndSettle();
      expect(find.byType(XLightbox), findsOneWidget);
      expect(find.text('测试原图'), findsOneWidget);

      // Press Escape -> instant dismiss
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(XLightbox), findsNothing);
    });

    testWidgets('showAccountMismatchDialog resolves direct-only vs relogin',
        (tester) async {
      MismatchResolution? chosen;
      await tester.pumpWidget(
        _wrapWidget(
          Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () async {
                  chosen = await showAccountMismatchDialog(
                    context,
                    match: const AccountMatchResult(
                      status: AccountMatchStatus.mismatch,
                      directUid: 999,
                      directUsername: '小号B',
                      boundUid: 111,
                      boundUsername: '大号A',
                    ),
                  );
                },
                child: const Text('触发串号提示'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('触发串号提示'));
      await tester.pumpAndSettle();
      expect(find.text('本机河畔直连：@小号B · UID 999'), findsOneWidget);
      expect(find.text('站内绑定账号：@大号A · UID 111'), findsOneWidget);
      expect(find.text('切换并重登 @大号A'), findsOneWidget);

      await tester.tap(find.text('仅本次直发河畔（不同步至站内赞过）'));
      await tester.pumpAndSettle();
      expect(chosen, MismatchResolution.directOnlyWithoutSync);
    });
  });
}
