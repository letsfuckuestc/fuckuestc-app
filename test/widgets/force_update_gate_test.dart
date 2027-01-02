import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/shared/widgets/force_update_gate.dart';

class _RoutingStubAdapter implements HttpClientAdapter {
  _RoutingStubAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _RecordingInstaller implements UpdateInstaller {
  int installCalls = 0;
  ReleaseAsset? lastAsset;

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
    installCalls += 1;
    lastAsset = asset;
    return const InstallOutcome(
      kind: InstallOutcomeKind.launched,
      message: '已调起系统安装器',
    );
  }

  @override
  Future<void> openAndroidInstallPermissionSettings() async {}
}

/// Deterministic in-memory [AppUpdateService] subclass for widget tests
/// (avoids real `dart:io` file streams inside FakeAsync).
class _StubUpdateService extends AppUpdateService {
  _StubUpdateService({
    required super.config,
    required super.installer,
    required super.dio,
  });

  int downloadCalls = 0;

  @override
  Future<File> downloadAndVerify({
    required ReleaseAsset asset,
    required void Function(int received, int total) onProgress,
    void Function()? onVerifying,
    void Function(String sourceLabel)? onSourceChanged,
    CancelToken? cancelToken,
  }) async {
    downloadCalls += 1;
    onSourceChanged?.call('本机加速源');
    onProgress(asset.sizeBytes, asset.sizeBytes);
    onVerifying?.call();
    return File('/tmp/${asset.filename}');
  }
}

ResponseBody _jsonBody(int status, Map<String, dynamic> data) {
  return ResponseBody.fromBytes(
    utf8.encode(jsonEncode(data)),
    status,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
    },
  );
}

Future<void> _pumpSteps(WidgetTester tester, {int count = 6}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets(
      'blocks outdated build on startup and downloads/installs on CTA tap',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final apkBytes = utf8.encode('verified-apk-binary-payload');
    final apkSha = sha256.convert(apkBytes).toString();
    const apkUrl =
        'https://download.fuckuestc.com/app/releases/download/v0.2.18/fuckuestc-app-v0.2.18-android-arm64-v8a.apk';

    final apiAdapter = _RoutingStubAdapter((options) {
      if (options.path == '/api/app/update-policy') {
        return _jsonBody(200, <String, dynamic>{
          'ok': true,
          'policy': <String, dynamic>{
            'enabled': true,
            'min_release_date': '2027-01-02',
            'min_version': '',
            'message': '本次升级修复了关键同步缺陷，请立即更新',
            'updated_at': '2027-01-02T03:00:00Z',
          },
          'latest_version': '0.2.18',
          'latest_tag': 'v0.2.18',
          'latest_published_at': '2027-01-02T03:00:00Z',
          'download_url': 'https://bbs.fuckuestc.com/download',
          'assets': <String, dynamic>{
            'android_arm64': <String, dynamic>{
              'filename': 'fuckuestc-app-v0.2.18-android-arm64-v8a.apk',
              'url': apkUrl,
              'sha256': apkSha,
              'size': apkBytes.length,
            },
          },
        });
      }
      return _jsonBody(404, const <String, dynamic>{'error': 'not_found'});
    });

    const cfg = AppConfig(appVersion: '0.2.17');
    final vault = SecureVault(backing: MemoryKeyValueVault());
    final oauth = OAuthService(config: cfg, vault: vault);
    final apiDio = Dio(
      BaseOptions(
        baseUrl: cfg.normalizedBbsOrigin,
        validateStatus: (s) => s != null && s < 600,
      ),
    )..httpClientAdapter = apiAdapter;
    final client = FuckUestcClient(
      config: cfg,
      oauthService: oauth,
      dio: apiDio,
      appBuildDate: '2027-01-01',
    );

    final installer = _RecordingInstaller();
    final updateDio = Dio()..httpClientAdapter = apiAdapter;
    final updateService = _StubUpdateService(
      config: cfg,
      installer: installer,
      dio: updateDio,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          appConfigProvider.overrideWithValue(cfg),
          fuckUestcClientProvider.overrideWithValue(client),
          updateInstallerProvider.overrideWithValue(installer),
          appUpdateServiceProvider.overrideWithValue(updateService),
        ],
        child: MaterialApp(
          theme: XTheme.build(XThemeMode.dim),
          home: const ForceUpdateGate(
            child: Scaffold(
              body: Center(child: Text('NORMAL_APP_HOME')),
            ),
          ),
        ),
      ),
    );
    await _pumpSteps(tester);

    expect(find.byKey(const Key('force_update_gate_screen')), findsOneWidget);
    expect(
      find.textContaining('不允许早于 2027年1月2日 发布的版本继续使用'),
      findsOneWidget,
    );
    expect(find.textContaining('本次升级修复了关键同步缺陷，请立即更新'), findsOneWidget);
    expect(find.text('NORMAL_APP_HOME'), findsNothing);

    // Verify PopScope prevents back dismissal
    final popScope = tester.widget<PopScope>(find.byType(PopScope).first);
    expect(popScope.canPop, isFalse);

    // Tap "立即下载并更新" and verify download + installer invocation
    final dlBtn = find.byKey(const Key('force_update_download_btn'));
    await tester.ensureVisible(dlBtn);
    await tester.tap(dlBtn);
    await _pumpSteps(tester);

    expect(updateService.downloadCalls, 1);
    expect(installer.installCalls, 1);
    expect(
      installer.lastAsset?.filename,
      'fuckuestc-app-v0.2.18-android-arm64-v8a.apk',
    );
    expect(find.textContaining('已调起系统安装器'), findsOneWidget);
  });

  testWidgets(
      'activates immediately on mid-session HTTP 426 and unblocks on re-check',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    var policyEnabled = true;
    final apiAdapter = _RoutingStubAdapter((options) {
      if (options.path == '/api/app/update-policy') {
        return _jsonBody(200, <String, dynamic>{
          'ok': true,
          'policy': <String, dynamic>{
            'enabled': policyEnabled,
            'min_release_date': '2027-01-02',
            'min_version': '',
            'message': '服务端紧急强制更新',
          },
          'latest_version': '0.2.18',
          'download_url': 'https://bbs.fuckuestc.com/download',
        });
      }
      return _jsonBody(426, <String, dynamic>{
        'ok': false,
        'error': 'APP_UPDATE_REQUIRED',
        'message': '服务端紧急强制更新',
        'policy': <String, dynamic>{
          'enabled': true,
          'min_release_date': '2027-01-02',
          'min_version': '',
          'message': '服务端紧急强制更新',
        },
        'latest_version': '0.2.18',
        'download_url': 'https://bbs.fuckuestc.com/download',
      });
    });

    const cfg = AppConfig(appVersion: '0.2.17');
    final vault = SecureVault(backing: MemoryKeyValueVault());
    final oauth = OAuthService(config: cfg, vault: vault);
    final apiDio = Dio(
      BaseOptions(
        baseUrl: cfg.normalizedBbsOrigin,
        validateStatus: (s) => s != null && s < 600,
      ),
    )..httpClientAdapter = apiAdapter;
    final client = FuckUestcClient(
      config: cfg,
      oauthService: oauth,
      dio: apiDio,
      appBuildDate: '2027-01-01',
    );
    final installer = _RecordingInstaller();
    final updateService = _StubUpdateService(
      config: cfg,
      installer: installer,
      dio: apiDio,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          appConfigProvider.overrideWithValue(cfg),
          fuckUestcClientProvider.overrideWithValue(client),
          updateInstallerProvider.overrideWithValue(installer),
          appUpdateServiceProvider.overrideWithValue(updateService),
        ],
        child: MaterialApp(
          theme: XTheme.build(XThemeMode.light),
          home: const ForceUpdateGate(
            enableLifecycleChecks: false,
            child: Scaffold(
              body: Center(child: Text('NORMAL_APP_HOME')),
            ),
          ),
        ),
      ),
    );
    await _pumpSteps(tester);

    // Initially unblocked because lifecycle checks are off
    expect(find.text('NORMAL_APP_HOME'), findsOneWidget);
    expect(find.byKey(const Key('force_update_gate_screen')), findsNothing);

    // Mid-session API call receives HTTP 426 -> gate activates immediately!
    Object? caughtErr;
    final pendingReq = client.fetchBootstrap().catchError((Object err) {
      caughtErr = err;
      return const AppBootstrap(
        user: AppUser(id: 0, username: ''),
        replyEnabled: false,
      );
    });
    await _pumpSteps(tester);
    await pendingReq;
    expect(
      caughtErr,
      isA<FuckUestcApiException>()
          .having((e) => e.statusCode, 'statusCode', 426)
          .having((e) => e.isUpgradeRequired, 'isUpgradeRequired', isTrue),
    );

    expect(find.byKey(const Key('force_update_gate_screen')), findsOneWidget);
    expect(find.textContaining('服务端紧急强制更新'), findsOneWidget);
    expect(find.text('NORMAL_APP_HOME'), findsNothing);

    // Admin disables force-update -> tapping "重新检查" restores normal app!
    policyEnabled = false;
    final recheckBtn = find.byKey(const Key('force_update_recheck_btn'));
    await tester.ensureVisible(recheckBtn);
    await tester.tap(recheckBtn);
    await _pumpSteps(tester);

    expect(find.byKey(const Key('force_update_gate_screen')), findsNothing);
    expect(find.text('NORMAL_APP_HOME'), findsOneWidget);
  });
}
