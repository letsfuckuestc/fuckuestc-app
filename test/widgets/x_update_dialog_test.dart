import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/features/settings/settings_screen.dart';

class _InMemoryManifestAdapter implements HttpClientAdapter {
  _InMemoryManifestAdapter(this.manifestPayload);

  final Map<String, dynamic> manifestPayload;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final encoded = utf8.encode(jsonEncode(manifestPayload));
    return ResponseBody.fromBytes(
      encoded,
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _StubInstaller implements UpdateInstaller {
  @override
  Future<UpdatePlatformInfo> detectPlatform() async {
    return const UpdatePlatformInfo(
      isAndroid: true,
      isWindows: false,
      isLinux: false,
      androidAbis: <String>['arm64-v8a'],
    );
  }

  @override
  Future<InstallOutcome> installVerifiedPackage({
    required ReleaseAsset asset,
    required File verifiedFile,
  }) async {
    return const InstallOutcome(
      kind: InstallOutcomeKind.launched,
      message: '已调起安装器',
    );
  }

  @override
  Future<void> openAndroidInstallPermissionSettings() async {}
}

void main() {
  testWidgets('Settings check-update opens XUpdateDialog and skips version',
      (tester) async {
    final payload = utf8.encode('apk-bytes');
    final goodSha = sha256.convert(payload).toString();
    final dio = Dio()
      ..httpClientAdapter = _InMemoryManifestAdapter(<String, dynamic>{
        'version': '0.3.0',
        'tag': 'v0.3.0',
        'release_url':
            'https://github.com/letsfuckuestc/fuckuestc-app/releases/tag/v0.3.0',
        'notes': '支持应用内 SHA-256 校验自动更新',
        'assets': <String, dynamic>{
          'android_arm64': <String, dynamic>{
            'filename': 'fuckuestc-app-v0.3.0-android-arm64-v8a.apk',
            'url':
                'https://github.com/letsfuckuestc/fuckuestc-app/releases/download/v0.3.0/fuckuestc-app-v0.3.0-android-arm64-v8a.apk',
            'sha256': goodSha,
            'size': payload.length,
          },
        },
      });

    final store = MemoryLocalStore();
    final installer = _StubInstaller();
    final updateService = AppUpdateService(
      config: const AppConfig(),
      installer: installer,
      dio: dio,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          localStoreProvider.overrideWithValue(store),
          updateInstallerProvider.overrideWithValue(installer),
          appUpdateServiceProvider.overrideWithValue(updateService),
        ],
        child: MaterialApp(
          theme: XTheme.build(XThemeMode.dim),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('关于与更新'));
    await tester.pumpAndSettle();

    final checkBtn = find.byKey(const Key('settings_check_update_btn'));
    await tester.ensureVisible(checkBtn);
    await tester.pumpAndSettle();
    await tester.tap(checkBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('x_update_dialog')), findsOneWidget);
    expect(find.textContaining('v0.3.0'), findsWidgets);
    expect(find.textContaining('支持应用内 SHA-256 校验自动更新'), findsOneWidget);

    await tester.tap(find.text('跳过此版本'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('x_update_dialog')), findsNothing);
    expect(await store.readSkippedUpdateVersion(), '0.3.0');
  });
}
