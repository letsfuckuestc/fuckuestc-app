import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';

void main() {
  group('AppConfig', () {
    test('defaults and URL helpers match M0 contract', () {
      const cfg = AppConfig();
      expect(cfg.bbsOrigin, 'https://bbs.fuckuestc.com');
      expect(cfg.accountOrigin, 'https://account.fuckuestc.com');
      expect(cfg.hepanOrigin, 'https://bbs.uestc.edu.cn');
      expect(cfg.oauthClientId, 'fuckuestc-app');
      expect(cfg.oauthRedirectUri, 'com.fuckuestc.app://oauth/callback');
      expect(cfg.oauthScopes, 'read write');
      expect(cfg.avatarUrl(12345), 'https://bbs.fuckuestc.com/avatar/12345');
      expect(cfg.avatarUrl(0), 'https://bbs.fuckuestc.com/avatar/default');
      expect(
        cfg.attachmentPreviewUrl(99, verify: true),
        'https://bbs.fuckuestc.com/attachment-preview/99?verify=1',
      );
      expect(
        cfg.resolveBbsUrl('/attachment/88'),
        'https://bbs.fuckuestc.com/attachment/88',
      );
    });
  });

  group('Core models JSON round-trip & safety', () {
    test('AppBootstrap, AppUser, BbsBindingInfo, AuthorProfile', () {
      final raw = <String, dynamic>{
        'ok': true,
        'user': <String, dynamic>{
          'id': 42,
          'username': 'cheems',
          'avatar_url': '/avatar/123456',
          'roles': <String>['member'],
        },
        'bbs_binding': <String, dynamic>{
          'bbs_uid': 123456,
          'bbs_username': '河畔测试号',
          'show_bbs_account': true,
          'verified_at': 1766995200,
          'cred_status': 'valid',
        },
        'reply_enabled': true,
        'liked_count': 17,
        'following_count': 8,
        'bookmark_count': 24,
      };
      final boot = AppBootstrap.fromJson(raw);
      expect(boot.user.id, 42);
      expect(boot.user.username, 'cheems');
      expect(boot.bbsBinding?.bbsUid, 123456);
      expect(boot.likedCount, 17);
      expect(AppBootstrap.fromJson(boot.toJson()), boot);

      final updated = boot.copyWith(likedCount: 18, clearBbsBinding: true);
      expect(updated.likedCount, 18);
      expect(updated.bbsBinding, isNull);

      final author = AuthorProfile.fromJson(
        <String, dynamic>{
          'uid': 123456,
          'username': 'cheems',
          'group_title': '水手',
          'water_drops': 999,
          'is_following': true,
        },
        stats: <String, dynamic>{
          'thread_count': 12,
          'post_count': 345,
          'frequent_forums': <Map<String, dynamic>>[
            <String, dynamic>{
              'forum_id': 25,
              'forum_name': '水手之家',
              'count': 200,
            },
          ],
        },
      );
      expect(author.threads, 12);
      expect(author.posts, 345);
      expect(author.waterDrops, 999);
      expect(author.frequentForums.single.forumName, '水手之家');
      expect(AuthorProfile.fromJson(author.toJson()), author);
    });

    test('HepanDirectSession & OAuthTokens redact secrets in toString()', () {
      final session = HepanDirectSession(
        bbsUid: 777,
        bbsUsername: 'alice',
        authorization: 'newbbs_secret_auth_token_999',
        cookie: 'v3hW_2132_auth=topsecret; newbbs_a0th=supersecret',
        refreshedAt: DateTime.utc(2026, 12, 29),
      );
      expect(session.toString(), isNot(contains('newbbs_secret_auth_token')));
      expect(session.toString(), isNot(contains('topsecret')));
      expect(HepanDirectSession.fromJson(session.toJson()), session);

      final now = DateTime.utc(2026, 12, 29, 10);
      final tokens = OAuthTokens.fromTokenEndpoint(
        <String, dynamic>{
          'access_token': 'mcp_oauth_secret_abc',
          'refresh_token': 'mcp_refresh_secret_xyz',
          'expires_in': 50,
          'scope': 'read write',
        },
        clientId: 'fuckuestc-app',
        now: now,
      );
      expect(tokens.toString(), isNot(contains('mcp_oauth_secret_abc')));
      expect(tokens.toString(), isNot(contains('mcp_refresh_secret_xyz')));
      expect(tokens.isExpiredOrExpiringSoon(now: now), isTrue);
      expect(
        tokens.isExpiredOrExpiringSoon(
          now: now,
          leeway: const Duration(seconds: 30),
        ),
        isFalse,
      );
      expect(OAuthTokens.fromJson(tokens.toJson()), tokens);
    });

    test('FeedCardItem, HotThreadItem, ForumItem, SearchResponse', () {
      final cardJson = <String, dynamic>{
        'thread_id': 2512345,
        'op_post_id': '41234567',
        'forum_id': 25,
        'forum_name': '水手之家',
        'subject': '秋招汇总',
        'excerpt': '今年整体比去年……',
        'author': 'cheems',
        'author_id': 123456,
        'avatar_url': '/avatar/123456',
        'created_at': 1766995200,
        'latest_post_at': 1766998800,
        'reply_count': 84,
        'support_count': 42,
        'oppose_count': 2,
        'topic': 'career_job',
        'topic_label': '求职就业',
        'images': <Map<String, dynamic>>[
          <String, dynamic>{
            'attachment_id': 987654,
            'preview_url': '/attachment-preview/987654',
            'original_url': '/attachment/987654',
            'aspect_mode': 'portrait',
            'width': 800,
            'height': 1200,
          },
        ],
        'bookmarked': true,
        'user_reaction': 'support',
        'read_progress': <String, dynamic>{
          'last_floor': 12,
          'unread_replies': 72,
        },
        'why_shown': '关注版面',
      };
      final card = FeedCardItem.fromJson(cardJson);
      expect(card.images.single.attachmentId, 987654);
      expect(card.readProgress?.unreadReplies, 72);
      expect(FeedCardItem.fromJson(card.toJson()), card);

      final hot = HotThreadItem.fromJson(<String, dynamic>{
        'thread_id': 99,
        'forum_id': 25,
        'forum_name': '水手之家',
        'subject': '热帖',
        'reply_count': 500,
      });
      expect(HotThreadItem.fromJson(hot.toJson()), hot);

      final forum = ForumItem.fromJson(<String, dynamic>{
        'forum_id': 371,
        'forum_name': '秘密花园',
        'thread_count': 1000,
      });
      expect(ForumItem.fromJson(forum.toJson()), forum);

      final search = SearchResponse.fromJson(<String, dynamic>{
        'query': '成电',
        'scope': 'all',
        'sort': 'newest',
        'total_estimate': 120,
        'has_more': true,
        'results': <Map<String, dynamic>>[
          <String, dynamic>{
            'thread_id': 1001,
            'source_post_id': '2002',
            'sequence_no': 3,
            'subject': '成电食堂',
            'snippet': '银桦二楼',
            'has_images': true,
          },
        ],
      });
      expect(search.hits.single.threadId, 1001);
      expect(SearchResponse.fromJson(search.toJson()), search);
    });

    test('ThreadDetailResponse, ReviewOutcome, BookmarkItem, HistoryItem, LikedPostItem', () {
      final detail = ThreadDetailResponse.fromJson(<String, dynamic>{
        'thread': <String, dynamic>{
          'thread_id': 2513226,
          'op_post_id': '41912102',
          'forum_id': 371,
          'forum_name': '秘密花园',
          'subject': '测试主帖',
          'author': '匿名',
          'allow_anonymous': true,
          'bookmarked': false,
        },
        'page': 1,
        'page_size': 20,
        'total_posts': 2,
        'total_pages': 1,
        'posts': <Map<String, dynamic>>[
          <String, dynamic>{
            'source_post_id': '41912102',
            'sequence_no': 1,
            'author': '匿名',
            'content': '一楼内容',
            'is_anonymous': true,
            'is_op': true,
            'support_count': 5,
            'oppose_count': 1,
            'attachments': <Map<String, dynamic>>[
              <String, dynamic>{
                'attachment_id': 11,
                'filename': 'a.jpg',
                'is_image': true,
              },
            ],
          },
          <String, dynamic>{
            'source_post_id': '41912155',
            'sequence_no': 2,
            'author': 'bob',
            'content': '回复一楼',
            'reply_to': <String, dynamic>{
              'pid': '41912102',
              'floor': 1,
              'author': '匿名',
              'snippet': '一楼内容',
            },
          },
        ],
      });
      expect(detail.thread.allowAnonymous, isTrue);
      expect(detail.posts[1].replyTo?.floor, 1);
      expect(ThreadDetailResponse.fromJson(detail.toJson()), detail);

      const lockedOutcome = ReviewOutcome(
        ok: true,
        threadId: 1,
        postId: 2,
        support: true,
        status: ReviewStatus.locked,
      );
      expect(lockedOutcome.resolveReaction(), isNull);
      expect(
        lockedOutcome.resolveReaction(previousReaction: 'against'),
        'against',
      );

      final bm = BookmarkItem.fromJson(<String, dynamic>{
        'id': 7,
        'thread_id': 100,
        'subject': '收藏帖',
        'tags': <String>['求职', '经验'],
        'pinned': true,
        'note': '必看',
      });
      expect(BookmarkItem.fromJson(bm.toJson()), bm);

      final hist = HistoryItem.fromJson(<String, dynamic>{
        'thread_id': 100,
        'subject': '历史帖',
        'last_floor': 15,
        'unread_replies': 4,
        'has_new_replies': true,
      });
      expect(hist.hasUpdates, isTrue);
      expect(HistoryItem.fromJson(hist.toJson()), hist);

      final liked = LikedPostItem.fromJson(<String, dynamic>{
        'thread_id': 100,
        'source_post_id': '200',
        'sequence_no': 2,
        'subject': '赞过的帖',
        'support_count': 9,
      });
      expect(LikedPostItem.fromJson(liked.toJson()), liked);
    });
  });

  group('XTheme, XPalette & motion tokens', () {
    test('builds Light, Dim, and Lights Out themes across all 6 accents', () {
      final light = XPalette.of(XThemeMode.light);
      final dim = XPalette.of(XThemeMode.dim);
      final black = XPalette.of(XThemeMode.lightsOut);

      expect(light.surface, const Color(0xFFFFFFFF));
      expect(dim.surface, const Color(0xFF15202B));
      expect(black.surface, const Color(0xFF000000));
      expect(light.actionLike, const Color(0xFFF91880));

      for (final mode in XThemeMode.values) {
        for (final accent in XAccentColor.values) {
          final theme = XTheme.build(mode, accent: accent);
          final ext = theme.extension<XPalette>();
          expect(ext, isNotNull);
          expect(ext!.accent, accent.color);
          expect(theme.brightness, mode.brightness);
        }
      }

      // Yellow accent uses dark foreground text for WCAG contrast.
      expect(XAccentColor.yellow.onColor, const Color(0xFF0F1419));
      // Lerp returns valid interpolated palette.
      expect(light.lerp(black, 0.5).themeMode, XThemeMode.lightsOut);
    });

    test('default icon (boatInk), theme (system -> light/lightsOut), rec reason & tag hide mask (127)',
        () async {
      // 1) Default site icon: 水墨纸船 (boatInk)
      expect(XSiteIcon.defaultIcon, XSiteIcon.boatInk);
      expect(XSiteIcon.defaultIcon.slug, 'boat-ink');
      expect(XSiteIcon.fromSlug(null), XSiteIcon.boatInk);
      expect(XSiteIcon.fromSlug('unknown-slug'), XSiteIcon.boatInk);
      const defaultPrefs = ReadingPreferences();
      expect(defaultPrefs.siteIconStyle, 'boat-ink');
      expect(defaultPrefs.showRecommendationReason, isFalse);

      // 2) Default theme: Follow System (Light #FFFFFF / Pure Black #000000)
      expect(XThemeMode.fromStorageKey(null), XThemeMode.system);
      expect(XThemeMode.fromStorageKey('unknown'), XThemeMode.system);
      expect(await MemoryLocalStore().readThemeMode(), XThemeMode.system);
      expect(
        XThemeMode.system.resolveForBrightness(Brightness.light),
        XThemeMode.light,
      );
      expect(
        XThemeMode.system.resolveForBrightness(Brightness.dark),
        XThemeMode.lightsOut,
      );
      expect(
        XPalette.of(XThemeMode.system.resolveForBrightness(Brightness.light))
            .surface,
        const Color(0xFFFFFFFF),
      );
      expect(
        XPalette.of(XThemeMode.system.resolveForBrightness(Brightness.dark))
            .surface,
        const Color(0xFF000000),
      );

      // 3) Default tag hide mask: all 7 tags hidden (0x7F == 127)
      expect(FeedTaxonomy.kDefaultHideMask, 127);
      expect(FeedTaxonomy.kDefaultHideMask, FeedTaxonomy.kAllHideMask);
      expect(FeedTaxonomy.defaults.tags, hasLength(7));
      expect(
        FeedTaxonomy.defaults.tags.every((t) => t.defaultHidden),
        isTrue,
      );
      final combinedMask = FeedTaxonomy.defaults.tags
          .where((t) => t.defaultHidden)
          .fold<int>(0, (acc, t) => acc | t.bit);
      expect(combinedMask, 127);
    });

    testWidgets('motion tokens and kReducedMotionGate respect MediaQuery',
        (tester) async {
      expect(kPressDuration, const Duration(milliseconds: 120));
      expect(kFastDuration, const Duration(milliseconds: 160));
      expect(kStandardDuration, const Duration(milliseconds: 220));
      expect(kDrawerDuration, const Duration(milliseconds: 280));
      expect(kModalEntryScale, 0.95);
      expect(applyRubberBand(100), closeTo(20.0, 0.001));
      expect(
        shouldDismissGesture(progress: 0.45, velocityPxPerSec: 10),
        isTrue,
      );
      expect(
        shouldDismissGesture(progress: 0.1, velocityPxPerSec: 900),
        isTrue,
      );
      expect(
        shouldDismissGesture(progress: 0.2, velocityPxPerSec: 100),
        isFalse,
      );

      late bool reducedWhenTrue;
      late Duration resolvedWhenTrue;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Builder(
            builder: (context) {
              reducedWhenTrue = kReducedMotionGate(context);
              resolvedWhenTrue = xMotionDuration(context, kStandardDuration);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(reducedWhenTrue, isTrue);
      expect(resolvedWhenTrue, Duration.zero);
    });
  });
}
