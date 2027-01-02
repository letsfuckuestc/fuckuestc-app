import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/shared/state/app_state.dart';
import 'package:fuckuestc_app/shared/widgets/x_lightbox.dart';
import 'package:fuckuestc_app/shared/widgets/x_media_grid.dart';

List<XMediaItem> _makeFourItems(String postTag) {
  return List<XMediaItem>.generate(
    4,
    (i) => XMediaItem(
      heroTag: '$postTag:img:$i',
      previewUrl: '/attachment-preview/$postTag/$i',
      originalUrl: '/attachment/$postTag/$i',
      width: 1200,
      height: 800,
    ),
  );
}

void main() {
  group('XMediaGrid PageStorage & recycled-card regression', () {
    testWidgets(
      'XMediaGrid inside PageStorage + CustomScrollView(feed_tab_for_you) after scrolling 1500px starts at 1 / 4 and preserves outer scroll offset',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final bucket = PageStorageBucket();
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);
        final items = _makeFourItems('post_2519001');

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              xNetworkImagesEnabledProvider.overrideWithValue(false),
            ],
            child: MaterialApp(
              theme: XTheme.build(XThemeMode.light),
              home: Scaffold(
                body: PageStorage(
                  bucket: bucket,
                  child: CustomScrollView(
                    key: const PageStorageKey<String>('feed_tab_for_you'),
                    controller: scrollController,
                    cacheExtent: 0,
                    slivers: <Widget>[
                      SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            if (index == 11) {
                              return Padding(
                                padding: const EdgeInsets.all(16),
                                child: XMediaGrid(
                                  key: const ValueKey<String>(
                                    'feed_media_2519001',
                                  ),
                                  items: items,
                                ),
                              );
                            }
                            return SizedBox(
                              height: 150,
                              child: Center(child: Text('Feed Card #$index')),
                            );
                          },
                          childCount: 20,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Initially at scroll offset 0, item #11 (y = 1650px) is not yet mounted.
        expect(find.byKey(const Key('x_media_carousel')), findsNothing);

        // Scroll down 1500px so PageStorage stores 1500.0 under 'feed_tab_for_you'
        // and item #11's XMediaGrid mounts inside that exact PageStorage scope.
        scrollController.jumpTo(1500.0);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('x_media_carousel')), findsOneWidget);
        expect(find.text('1 / 4'), findsOneWidget);
        expect(find.text('4 / 4'), findsNothing);

        final pageView = tester.widget<PageView>(
          find.byKey(const Key('x_media_carousel_pageview')),
        );
        expect(pageView.controller?.keepPage, isFalse);
        expect(pageView.controller?.page, closeTo(0.0, 0.01));

        // Outer vertical scroll position & PageStorage state must remain intact (~1500px).
        expect(scrollController.offset, closeTo(1500.0, 1.0));
        final outerScrollableElement = tester.element(
          find
              .descendant(
                of: find.byKey(const PageStorageKey<String>('feed_tab_for_you')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        final savedOuter = bucket.readState(outerScrollableElement);
        expect(savedOuter, isA<double>());
        expect(savedOuter as double, closeTo(1500.0, 1.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'updating XMediaGrid with a new post items sequence resets from page 3 (4 / 4) back to page 0 (1 / 4)',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final postAItems = _makeFourItems('post_A');
        final postBItems = _makeFourItems('post_B');

        Widget buildHost(List<XMediaItem> items) {
          return ProviderScope(
            overrides: <Override>[
              xNetworkImagesEnabledProvider.overrideWithValue(false),
            ],
            child: MaterialApp(
              theme: XTheme.build(XThemeMode.light),
              home: Scaffold(
                body: Padding(
                  padding: const EdgeInsets.all(12),
                  child: XMediaGrid(
                    key: const ValueKey<String>('recycled_media_slot'),
                    items: items,
                  ),
                ),
              ),
            ),
          );
        }

        await tester.pumpWidget(buildHost(postAItems));
        await tester.pumpAndSettle();
        expect(find.text('1 / 4'), findsOneWidget);

        // Swipe all the way to the last image (page 3 -> '4 / 4').
        for (var step = 0; step < 3; step++) {
          await tester.drag(
            find.byKey(const Key('x_media_carousel_pageview')),
            const Offset(-310, 0),
          );
          await tester.pumpAndSettle();
        }
        expect(find.text('4 / 4'), findsOneWidget);

        // Rebind the same slot to a different post's 4-image sequence.
        await tester.pumpWidget(buildHost(postBItems));
        await tester.pumpAndSettle();

        expect(find.text('1 / 4'), findsOneWidget);
        expect(find.text('4 / 4'), findsNothing);
        final pageView = tester.widget<PageView>(
          find.byKey(const Key('x_media_carousel_pageview')),
        );
        expect(pageView.controller?.page, closeTo(0.0, 0.01));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'XLightbox uses keepPage: false so opening at index 0 inside PageStorage stays at 1 / 4',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final bucket = PageStorageBucket();
        final items = _makeFourItems('lightbox_post');

        await tester.pumpWidget(
          ProviderScope(
            overrides: <Override>[
              xNetworkImagesEnabledProvider.overrideWithValue(false),
            ],
            child: MaterialApp(
              theme: XTheme.build(XThemeMode.light),
              home: PageStorage(
                bucket: bucket,
                child: XLightbox(items: items),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('1 / 4'), findsOneWidget);
        final pageView = tester.widget<PageView>(
          find.byKey(const Key('x_lightbox_pageview')),
        );
        expect(pageView.controller?.keepPage, isFalse);
        expect(pageView.controller?.page, closeTo(0.0, 0.01));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
