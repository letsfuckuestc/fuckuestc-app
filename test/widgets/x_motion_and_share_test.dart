import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/shared/state/app_state.dart';
import 'package:fuckuestc_app/shared/widgets/x_avatar.dart';
import 'package:fuckuestc_app/shared/widgets/x_dialog_helpers.dart';
import 'package:fuckuestc_app/shared/widgets/x_lightbox.dart';
import 'package:fuckuestc_app/shared/widgets/x_motion_widgets.dart';
import 'package:fuckuestc_app/shared/widgets/x_pressable.dart';
import 'package:fuckuestc_app/shared/widgets/x_toast.dart';

class _MockNativeShareService implements NativeShareService {
  Uint8List? lastSavedBytes;
  String? lastSavedFileName;
  Uint8List? lastSharedBytes;
  Uint8List? lastCopiedBytes;
  String? lastRevealedPath;
  PickedImageFile? nextPickedFile;

  @override
  bool get supportsSystemShareSheet => true;

  @override
  bool get supportsImageClipboard => true;

  @override
  bool get supportsImagePicker => true;

  @override
  Future<ShareSaveResult> saveImageToGallery({
    required Uint8List pngBytes,
    required String fileName,
  }) async {
    lastSavedBytes = pngBytes;
    lastSavedFileName = fileName;
    return ShareSaveResult(
      savedPath: 'Pictures/Qingshuihepan/$fileName',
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
    return true;
  }

  @override
  Future<void> revealSavedFile(String filePath) async {
    lastRevealedPath = filePath;
  }

  @override
  Future<PickedImageFile?> pickImageFile() async => nextPickedFile;
}

Widget _wrapTestApp(
  Widget child, {
  bool reducedMotion = false,
  bool enableNetworkImages = false,
  List<Override> extraOverrides = const <Override>[],
}) {
  return ProviderScope(
    overrides: <Override>[
      localStoreProvider.overrideWithValue(MemoryLocalStore()),
      secureVaultProvider.overrideWithValue(
        SecureVault(backing: MemoryKeyValueVault()),
      ),
      xNetworkImagesEnabledProvider.overrideWithValue(enableNetworkImages),
      ...extraOverrides,
    ],
    child: MaterialApp(
      theme: XTheme.build(XThemeMode.dim),
      builder: (context, appChild) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(disableAnimations: reducedMotion),
          child: appChild!,
        );
      },
      home: XToastOverlay(child: Scaffold(body: child)),
    ),
  );
}

void main() {
  group('XLightbox zoom guard & double-tap focal zoom', () {
    testWidgets(
      '2.5x zoomed state blocks vertical drag dismissal; double-tap back to 1x allows fling dismiss',
      (tester) async {
        await tester.pumpWidget(
          _wrapTestApp(
            Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () {
                    XLightbox.show(
                      context,
                      items: const <XMediaItem>[
                        XMediaItem(
                          heroTag: 'zoom_test_img',
                          previewUrl: '/attachment-preview/10',
                          originalUrl: '/attachment/10',
                          caption: '缩放保护测试',
                        ),
                      ],
                    );
                  },
                  child: const Text('打开灯箱'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开灯箱'));
        await tester.pumpAndSettle();
        expect(find.byType(XLightbox), findsOneWidget);

        // Double-tap center to zoom in to 2.5x.
        final viewerFinder = find.byType(InteractiveViewer);
        final center = tester.getCenter(viewerFinder);
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(center);
        await tester.pumpAndSettle();

        final zoomedViewer = tester.widget<InteractiveViewer>(viewerFinder);
        expect(
          zoomedViewer.transformationController!.value.getMaxScaleOnAxis(),
          greaterThan(2.0),
        );

        // Strong downward fling while zoomed MUST NOT close XLightbox!
        await tester.fling(
          find.byType(PageView),
          const Offset(0, 300),
          1400,
        );
        await tester.pumpAndSettle();
        expect(find.byType(XLightbox), findsOneWidget);

        // Double-tap again to reset back to 1.0x.
        await tester.tapAt(center);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(center);
        await tester.pumpAndSettle();

        final resetViewer = tester.widget<InteractiveViewer>(viewerFinder);
        expect(
          resetViewer.transformationController!.value.getMaxScaleOnAxis(),
          closeTo(1.0, 0.05),
        );

        // Now vertical fling at 1x smoothly dismisses the lightbox.
        await tester.fling(
          find.byType(PageView),
          const Offset(0, 280),
          1400,
        );
        await tester.pumpAndSettle();
        expect(find.byType(XLightbox), findsNothing);
      },
    );
  });

  group('XActionIconButton 44x44 hit target & interruptible spring', () {
    testWidgets('enforces >= 44x44 hit target and handles rapid active flips',
        (tester) async {
      var active = false;
      var count = 10;

      await tester.pumpWidget(
        _wrapTestApp(
          StatefulBuilder(
            builder: (context, setState) => Center(
              child: XActionIconButton(
                key: const Key('like_btn'),
                icon: Icons.favorite_border_rounded,
                activeIcon: Icons.favorite_rounded,
                activeColor: const Color(0xFFF91880),
                active: active,
                count: count,
                onTap: () => setState(() {
                  active = !active;
                  count += active ? 1 : -1;
                }),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final size = tester.getSize(find.byKey(const Key('like_btn')));
      expect(size.width, greaterThanOrEqualTo(44.0));
      expect(size.height, greaterThanOrEqualTo(44.0));

      // Rapidly toggle mid-spring without throwing or stalling.
      await tester.tap(find.byKey(const Key('like_btn')));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tap(find.byKey(const Key('like_btn')));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tap(find.byKey(const Key('like_btn')));
      await tester.pumpAndSettle();

      expect(active, isTrue);
      expect(find.text('11'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('XStaggerReveal PageStorage persistence & Skeletons reduced motion', () {
    testWidgets(
      'XStaggerReveal plays once per PageStorage key and does not replay on remount',
      (tester) async {
        final bucket = PageStorageBucket();
        var showChild = true;

        await tester.pumpWidget(
          _wrapTestApp(
            PageStorage(
              bucket: bucket,
              child: StatefulBuilder(
                builder: (context, setState) => Column(
                  children: <Widget>[
                    TextButton(
                      onPressed: () => setState(() => showChild = !showChild),
                      child: const Text('toggle'),
                    ),
                    if (showChild)
                      const XStaggerReveal(
                        index: 1,
                        storageKey: 'card_1',
                        child: Text('卡片内容'),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('卡片内容'), findsOneWidget);

        // Unmount then remount (simulating ListView scroll-away and return).
        await tester.tap(find.text('toggle'));
        await tester.pump();
        expect(find.text('卡片内容'), findsNothing);

        await tester.tap(find.text('toggle'));
        await tester.pump();

        // Immediately visible at full opacity without wrapping in an Opacity(0) transition.
        expect(find.text('卡片内容'), findsOneWidget);
        expect(
          find.ancestor(
            of: find.text('卡片内容'),
            matching: find.byType(Opacity),
          ),
          findsNothing,
        );
      },
    );

    testWidgets(
      'XFeedSkeletonList and XThreadSkeleton use zero-ShaderMask pulse and disable under kReducedMotionGate',
      (tester) async {
        // Normal motion -> lightweight FadeTransition pulse active, ZERO ShaderMask!
        await tester.pumpWidget(
          _wrapTestApp(const XFeedSkeletonList(itemCount: 3)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(ShaderMask), findsNothing);
        expect(find.byKey(const Key('x_shimmer_pulse')), findsOneWidget);

        // Reduced motion -> static bones, zero pulse animation.
        await tester.pumpWidget(
          _wrapTestApp(
            const XThreadSkeleton(replyCount: 2),
            reducedMotion: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ShaderMask), findsNothing);
        expect(find.byKey(const Key('x_shimmer_pulse')), findsNothing);
      },
    );
  });

  group('XAnimatedTabView 1:1 track drag & TabController.offset linkage', () {
    testWidgets('tracks finger 1:1, rubber-bands at edge, and switches tab on swipe',
        (tester) async {
      late TabController tabController;

      await tester.pumpWidget(
        _wrapTestApp(
          DefaultTabController(
            length: 3,
            child: Builder(
              builder: (context) {
                tabController = DefaultTabController.of(context);
                return Column(
                  children: <Widget>[
                    const TabBar(
                      tabs: <Widget>[
                        Tab(text: '精选'),
                        Tab(text: '最新'),
                        Tab(text: '关注'),
                      ],
                    ),
                    Expanded(
                      child: XAnimatedTabView(
                        controller: tabController,
                        forceTouchSwipeForTesting: true,
                        children: const <Widget>[
                          Center(child: Text('Tab0')),
                          Center(child: Text('Tab1')),
                          Center(child: Text('Tab2')),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tabController.index, 0);

      // Drag left across > 40% of screen -> switches from Tab 0 to Tab 1.
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(XAnimatedTabView)),
      );
      await gesture.moveBy(const Offset(-140, 0));
      await tester.pump();
      // Live TabController.offset moves positively while dragging left toward tab 1.
      expect(tabController.offset, greaterThan(0.1));

      await gesture.moveBy(const Offset(-240, 0));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(tabController.index, 1);
      expect(find.text('Tab1'), findsOneWidget);

      // Edge-zone multi-step drag starting inside kSystemEdgeBackGuardWidth (<28px
      // from bezel) MUST be ignored even after crossing touch slop!
      final tabRect = tester.getRect(find.byType(XAnimatedTabView));
      final edgeGesture = await tester.startGesture(
        Offset(10, tabRect.center.dy),
      );
      await edgeGesture.moveBy(const Offset(25, 0));
      await tester.pump();
      await edgeGesture.moveBy(const Offset(200, 0));
      await tester.pump();
      expect(tabController.offset, 0.0);
      await edgeGesture.up();
      await tester.pumpAndSettle();
      expect(tabController.index, 1);
    });
  });

  group('showXDialog, showXBottomSheet & XToastOverlay gestures', () {
    testWidgets(
      'showXDialog uses scale(0.95) entry, showXBottomSheet dismisses on drag & Esc',
      (tester) async {
        await tester.pumpWidget(
          _wrapTestApp(
            Builder(
              builder: (context) => Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  FilledButton(
                    onPressed: () => showXDialog<void>(
                      context: context,
                      builder: (_) => const AlertDialog(
                        title: Text('弹窗测试'),
                      ),
                    ),
                    child: const Text('开弹窗'),
                  ),
                  FilledButton(
                    onPressed: () => showXBottomSheet<void>(
                      context: context,
                      builder: (_) => const SizedBox(
                        height: 280,
                        child: Center(child: Text('抽屉内容')),
                      ),
                    ),
                    child: const Text('开抽屉'),
                  ),
                ],
              ),
            ),
          ),
        );

        // 1) showXDialog
        await tester.tap(find.text('开弹窗'));
        await tester.pump();
        final dialogScaleFinder = find.ancestor(
          of: find.byType(AlertDialog),
          matching: find.byType(ScaleTransition),
        );
        expect(dialogScaleFinder, findsOneWidget);
        final dialogScale = tester.widget<ScaleTransition>(dialogScaleFinder);
        expect(dialogScale.scale.value, closeTo(kModalEntryScale, 0.01));
        await tester.pumpAndSettle();
        expect(find.text('弹窗测试'), findsOneWidget);
        Navigator.of(tester.element(find.text('弹窗测试'))).pop();
        await tester.pumpAndSettle();
        expect(find.text('弹窗测试'), findsNothing);

        // 2) showXBottomSheet -> Esc 0ms dismiss
        await tester.tap(find.text('开抽屉'));
        await tester.pumpAndSettle();
        expect(find.text('抽屉内容'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('抽屉内容'), findsNothing);

        // 3) showXBottomSheet -> fast downward fling dismiss
        await tester.tap(find.text('开抽屉'));
        await tester.pumpAndSettle();
        await tester.fling(
          find.text('抽屉内容'),
          const Offset(0, 200),
          1200,
        );
        await tester.pumpAndSettle();
        expect(find.text('抽屉内容'), findsNothing);
      },
    );

    testWidgets('XToastOverlay dismisses via 1:1 vertical drag down',
        (tester) async {
      await tester.pumpWidget(
        _wrapTestApp(
          Consumer(
            builder: (context, ref, _) => Center(
              child: FilledButton(
                onPressed: () => ref.read(xToastProvider.notifier).show(
                      '拖拽关闭提示',
                      duration: const Duration(seconds: 30),
                    ),
                child: const Text('发提示'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('发提示'));
      await tester.pumpAndSettle();
      expect(find.text('拖拽关闭提示'), findsOneWidget);

      await tester.drag(find.text('拖拽关闭提示'), const Offset(0, 70));
      await tester.pumpAndSettle();

      // Toast dismissed (opacity 0 and message cleared).
      expect(find.text('拖拽关闭提示'), findsNothing);
    });
  });

  group('XAvatar negative cache routing & NativeShareService PNG contract', () {
    testWidgets(
      'XAvatar bypasses network tiers for source404 UID and renders bundled new Hepan mascot offline',
      (tester) async {
        final negCache = AvatarNegativeCache();
        try {
          negCache.recordSource404(4242);

          await tester.pumpWidget(
            _wrapTestApp(
              const Center(
                child: XAvatar(
                  name: '无头像同学',
                  authorId: 4242,
                ),
              ),
              enableNetworkImages: true,
              extraOverrides: <Override>[
                avatarNegativeCacheProvider.overrideWithValue(negCache),
              ],
            ),
          );
          await tester.pump();

          // Zero network image requests for source404 UID — renders bundled
          // official new Qingshuihepan mascot asset instantaneously offline!
          expect(find.byType(CachedNetworkImage), findsNothing);
          expect(
            find.byKey(const Key('x_avatar_default_asset')),
            findsOneWidget,
          );
        } finally {
          negCache.dispose();
        }
      },
    );

    testWidgets(
      'RepaintBoundary renders real PNG header bytes and passes them to mock NativeShareService',
      (tester) async {
        final mockShare = _MockNativeShareService()
          ..nextPickedFile = PickedImageFile(
            bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
            filename: 'picked.png',
          );
        final cardKey = GlobalKey();
        ShareSaveResult? saveResult;

        await tester.pumpWidget(
          _wrapTestApp(
            Consumer(
              builder: (context, ref, _) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    RepaintBoundary(
                      key: cardKey,
                      child: Container(
                        width: 240,
                        padding: const EdgeInsets.all(16),
                        color: const Color(0xFF15202B),
                        child: const Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              '清水河畔分享卡',
                              style: TextStyle(color: Colors.white),
                            ),
                            SizedBox(height: 8),
                            SizedBox(
                              width: 120,
                              height: 60,
                              child: ColoredBox(color: Color(0xFF1D9BF0)),
                            ),
                          ],
                        ),
                      ),
                    ),
                    FilledButton(
                      onPressed: () async {
                        final boundary = cardKey.currentContext!
                            .findRenderObject()! as RenderRepaintBoundary;
                        final img = await boundary.toImage(pixelRatio: 2.0);
                        final data =
                            await img.toByteData(format: ui.ImageByteFormat.png);
                        img.dispose();
                        final bytes = data!.buffer.asUint8List();
                        final share = ref.read(nativeShareServiceProvider);
                        saveResult = await share.saveImageToGallery(
                          pngBytes: bytes,
                          fileName: 'card_test.png',
                        );
                        await share.shareImage(
                          pngBytes: bytes,
                          fileName: 'card_test.png',
                          subject: '分享测试',
                        );
                        await share.copyImageToClipboard(
                          pngBytes: bytes,
                          fileName: 'card_test.png',
                        );
                        await share.revealSavedFile(saveResult!.savedPath);
                      },
                      child: const Text('导出分享图'),
                    ),
                  ],
                ),
              ),
            ),
            extraOverrides: <Override>[
              nativeShareServiceProvider.overrideWithValue(mockShare),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await tester.tap(find.text('导出分享图'));
          await Future<void>.delayed(const Duration(milliseconds: 120));
        });
        await tester.pumpAndSettle();

        expect(saveResult, isNotNull);
        expect(saveResult!.savedToGallery, isTrue);
        expect(mockShare.lastSavedBytes, isNotNull);
        expect(mockShare.lastSavedBytes!.length, greaterThan(32));
        // Validate magic PNG header bytes: \x89PNG\r\n\x1a\n
        expect(
          mockShare.lastSavedBytes!.sublist(0, 8),
          const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
        );
        expect(mockShare.lastSharedBytes, mockShare.lastSavedBytes);
        expect(mockShare.lastCopiedBytes, mockShare.lastSavedBytes);
        expect(mockShare.lastRevealedPath, 'Pictures/Qingshuihepan/card_test.png');

        final picked = await mockShare.pickImageFile();
        expect(picked?.filename, 'picked.png');
        expect(picked?.bytes, hasLength(4));
      },
    );
  });
}
