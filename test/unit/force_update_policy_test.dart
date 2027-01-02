import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/shared/state/force_update_provider.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final FutureOr<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return await handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _FakeInstaller implements UpdateInstaller {
  final List<ReleaseAsset> installedAssets = <ReleaseAsset>[];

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
    installedAssets.add(asset);
    return const InstallOutcome(
      kind: InstallOutcomeKind.launched,
      message: '已调起安装器',
    );
  }

  @override
  Future<void> openAndroidInstallPermissionSettings() async {}
}

class _StubUpdateService extends AppUpdateService {
  _StubUpdateService({
    required super.config,
    required super.installer,
    required super.dio,
  });

  int fetchManifestCalls = 0;
  final List<ReleaseAsset> downloadedAssets = <ReleaseAsset>[];

  @override
  Future<UpdateManifest> fetchManifest({CancelToken? cancelToken}) {
    fetchManifestCalls += 1;
    return super.fetchManifest(cancelToken: cancelToken);
  }

  @override
  Future<File> downloadAndVerify({
    required ReleaseAsset asset,
    required void Function(int received, int total) onProgress,
    void Function()? onVerifying,
    void Function(String sourceLabel)? onSourceChanged,
    CancelToken? cancelToken,
  }) async {
    downloadedAssets.add(asset);
    onProgress(asset.sizeBytes, asset.sizeBytes);
    onVerifying?.call();
    return File('/tmp/${asset.filename}');
  }
}

ResponseBody _jsonResponse(int statusCode, Map<String, dynamic> body) {
  return ResponseBody.fromBytes(
    utf8.encode(jsonEncode(body)),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
    },
  );
}

void main() {
  group('AppBuildInfo & AppUpdatePolicy evaluation', () {
    test('kAppReleaseDate is valid ISO date and date/SemVer helpers work', () {
      expect(isValidIsoDate(kAppReleaseDate), isTrue);
      expect(isValidIsoDate('2026-02-30'), isFalse);
      expect(isValidIsoDate('2027/01/02'), isFalse);
      expect(extractIsoDate('2027-01-02T03:00:00Z'), '2027-01-02');
      expect(formatIsoDateZh('2027-01-02'), '2027年1月2日');

      expect(compareSemVer('0.2.17', '0.2.18'), -1);
      expect(compareSemVer('0.2.17', '0.2.17.1'), -1);
      expect(compareSemVer('0.2.18-beta.1', '0.2.18'), -1);
      expect(compareSemVer('v0.2.18+19', '0.2.18'), 0);
      expect(compareSemVer('0.10.0', '0.2.99'), 1);
      expect(compareSemVer('not-a-ver', '0.2.18'), isNull);
    });

    test('parses nested API envelope and flat latest.json policy', () {
      final envelope = AppUpdatePolicy.fromJson(<String, dynamic>{
        'ok': true,
        'policy': <String, dynamic>{
          'enabled': true,
          'min_release_date': '2027-01-02',
          'min_version': '0.2.18',
          'message': '关键安全更新',
          'updated_at': '2027-01-02T03:00:00Z',
        },
        'latest_version': '0.2.18',
        'latest_published_at': '2027-01-02T03:00:00Z',
        'download_url': 'https://bbs.fuckuestc.com/download',
        'release_notes': '修复多项问题',
        'assets': <String, dynamic>{
          'android_arm64': <String, dynamic>{
            'filename': 'app.apk',
            'url': 'https://download.fuckuestc.com/app/releases/download/v0.2.18/app.apk',
            'sha256': 'a' * 64,
            'size': 1024,
          },
        },
      });
      expect(envelope.enabled, isTrue);
      expect(envelope.minReleaseDate, '2027-01-02');
      expect(envelope.minVersion, '0.2.18');
      expect(envelope.message, '关键安全更新');
      expect(envelope.latestVersion, '0.2.18');
      expect(envelope.formattedCutoffDateZh, '2027年1月2日');
      expect(envelope.rawAssets.containsKey('android_arm64'), isTrue);

      final manifest = UpdateManifest.fromUpdatePolicy(envelope);
      expect(manifest, isNotNull);
      expect(manifest!.version, '0.2.18');
      expect(manifest.assets[UpdateAssetKind.androidArm64]?.filename, 'app.apk');

      final flat = AppUpdatePolicy.fromJson(const <String, dynamic>{
        'enabled': true,
        'min_release_date': '2027-01-05',
      });
      expect(flat.enabled, isTrue);
      expect(flat.minReleaseDate, '2027-01-05');
      expect(flat.effectiveReasonMessage, contains('2027年1月5日'));
    });

    test('isClientBlockedByUpdatePolicy enforces date and SemVer rules accurately', () {
      const disabled = AppUpdatePolicy(
        minReleaseDate: '2027-01-05',
        minVersion: '9.9.9',
      );
      expect(
        isClientBlockedByUpdatePolicy(
          policy: disabled,
          currentVersion: '0.1.0',
          currentBuildDate: '2025-01-01',
        ),
        isFalse,
      );

      const datePolicy = AppUpdatePolicy(
        enabled: true,
        minReleaseDate: '2027-01-05',
      );
      expect(
        isBlockedByForceUpdatePolicy(
          policy: datePolicy,
          currentVersion: '0.2.17',
          currentBuildDate: '2027-01-04',
        ),
        isTrue,
      );
      expect(
        isBlockedByForceUpdatePolicy(
          policy: datePolicy,
          currentVersion: '0.2.18',
          currentBuildDate: '2027-01-05',
        ),
        isFalse,
      );
      expect(
        isBlockedByForceUpdatePolicy(
          policy: datePolicy,
          currentVersion: '0.2.19',
          currentBuildDate: '2027-01-10',
        ),
        isFalse,
      );

      const verPolicy = AppUpdatePolicy(
        enabled: true,
        minReleaseDate: '2027-01-05',
        minVersion: '0.2.18',
      );
      expect(
        isClientBlockedByUpdatePolicy(
          policy: verPolicy,
          currentVersion: '0.2.17',
          currentBuildDate: '2027-01-09',
        ),
        isTrue,
      );
      expect(
        isClientBlockedByUpdatePolicy(
          policy: verPolicy,
          currentVersion: '0.2.18',
          currentBuildDate: '2027-01-05',
        ),
        isFalse,
      );
    });
  });

  group('FuckUestcClient headers, fetchAppUpdatePolicy, and HTTP 426 callback', () {
    test('attaches app version/build-date headers and triggers 426 callback immediately', () async {
      final adapter = _StubAdapter((options) {
        if (options.path == '/api/app/update-policy') {
          return _jsonResponse(200, <String, dynamic>{
            'ok': true,
            'policy': <String, dynamic>{
              'enabled': false,
              'min_release_date': '',
              'min_version': '',
              'message': '',
              'updated_at': '',
            },
            'latest_version': '0.2.18',
            'download_url': 'https://bbs.fuckuestc.com/download',
          });
        }
        return _jsonResponse(426, <String, dynamic>{
          'ok': false,
          'error': 'APP_UPDATE_REQUIRED',
          'message': '请升级到最新版本',
          'policy': <String, dynamic>{
            'enabled': true,
            'min_release_date': '2027-01-02',
            'min_version': '',
            'message': '请升级到最新版本',
          },
          'latest_version': '0.2.18',
          'download_url': 'https://bbs.fuckuestc.com/download',
        });
      });

      const cfg = AppConfig(appVersion: '0.2.17');
      final vault = SecureVault(backing: MemoryKeyValueVault());
      final oauth = OAuthService(config: cfg, vault: vault);
      final dio = Dio(
        BaseOptions(
          baseUrl: cfg.normalizedBbsOrigin,
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = adapter;

      AppUpdatePolicy? triggeredPolicy;
      final client = FuckUestcClient(
        config: cfg,
        oauthService: oauth,
        dio: dio,
        appBuildDate: '2027-01-01',
        onForceUpdateRequired: (p) => triggeredPolicy = p,
      );

      final pubPolicy = await client.fetchAppUpdatePolicy();
      expect(pubPolicy.enabled, isFalse);
      expect(pubPolicy.latestVersion, '0.2.18');
      expect(adapter.requests.first.headers['X-Fuckuestc-App-Version'], '0.2.17');
      expect(
        adapter.requests.first.headers['X-Fuckuestc-App-Build-Date'],
        '2027-01-01',
      );
      expect(adapter.requests.first.headers.containsKey('Authorization'), isFalse);

      await expectLater(
        client.fetchBootstrap,
        throwsA(
          isA<FuckUestcApiException>()
              .having((e) => e.statusCode, 'statusCode', 426)
              .having((e) => e.isUpgradeRequired, 'isUpgradeRequired', isTrue)
              .having((e) => e.code, 'code', 'APP_UPDATE_REQUIRED'),
        ),
      );
      expect(triggeredPolicy, isNotNull);
      expect(triggeredPolicy!.enabled, isTrue);
      expect(triggeredPolicy!.minReleaseDate, '2027-01-02');
      expect(triggeredPolicy!.message, '请升级到最新版本');
    });

    test('ForceUpdateNotifier throttles non-forced checks and unblocks when disabled', () async {
      var policyEnabled = true;
      var fetchCount = 0;
      final adapter = _StubAdapter((options) {
        fetchCount += 1;
        return _jsonResponse(200, <String, dynamic>{
          'ok': true,
          'policy': <String, dynamic>{
            'enabled': policyEnabled,
            'min_release_date': '2027-01-02',
            'min_version': '',
            'message': '维护升级',
          },
        });
      });

      const cfg = AppConfig(appVersion: '0.2.17');
      final vault = SecureVault(backing: MemoryKeyValueVault());
      final oauth = OAuthService(config: cfg, vault: vault);
      final dio = Dio(
        BaseOptions(
          baseUrl: cfg.normalizedBbsOrigin,
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = adapter;

      var now = DateTime.utc(2027, 1, 2, 10);
      final client = FuckUestcClient(
        config: cfg,
        oauthService: oauth,
        dio: dio,
        appBuildDate: '2027-01-01',
      );
      final notifier = ForceUpdateNotifier(
        client: client,
        config: cfg,
        buildDate: '2027-01-01',
        clock: () => now,
      );

      expect(await notifier.checkPolicy(), isTrue);
      expect(notifier.state.isBlocked, isTrue);
      expect(fetchCount, 1);

      // Within 5-minute throttle window: non-forced check returns cached state
      now = now.add(const Duration(minutes: 2));
      expect(await notifier.checkPolicy(), isTrue);
      expect(fetchCount, 1);

      // Admin turns off force-update; forced re-check unblocks immediately
      policyEnabled = false;
      expect(await notifier.checkPolicy(force: true), isFalse);
      expect(notifier.state.isBlocked, isFalse);
      expect(fetchCount, 2);
    });

    test(
      'in-flight older policy check returning non-blocking never clears newer 426 block',
      () async {
        final slowFirstCheck = Completer<ResponseBody>();
        var requestCount = 0;
        final adapter = _StubAdapter((options) async {
          requestCount += 1;
          if (requestCount == 1) {
            return slowFirstCheck.future;
          }
          return _jsonResponse(200, <String, dynamic>{
            'ok': true,
            'policy': <String, dynamic>{
              'enabled': false,
              'min_release_date': '',
              'min_version': '',
              'message': '',
            },
          });
        });

        const cfg = AppConfig(appVersion: '0.2.17');
        final vault = SecureVault(backing: MemoryKeyValueVault());
        final oauth = OAuthService(config: cfg, vault: vault);
        final dio = Dio(
          BaseOptions(
            baseUrl: cfg.normalizedBbsOrigin,
            validateStatus: (s) => s != null && s < 600,
          ),
        )..httpClientAdapter = adapter;
        final client = FuckUestcClient(
          config: cfg,
          oauthService: oauth,
          dio: dio,
          appBuildDate: '2027-01-01',
        );
        final notifier = ForceUpdateNotifier(
          client: client,
          config: cfg,
          buildDate: '2027-01-01',
        );

        // Start startup check (gen=0) while response is in flight
        final staleCheckFuture = notifier.checkPolicy();
        await Future<void>.delayed(Duration.zero);
        expect(notifier.state.isChecking, isTrue);

        // Mid-flight HTTP 426 arrives synchronously (bumps gen to 1)
        const server426Policy = AppUpdatePolicy(
          enabled: true,
          minReleaseDate: '2027-01-05',
          message: '紧急强制更新',
          serverRequiresUpdate: true,
        );
        notifier.notifyServer426(server426Policy);
        expect(notifier.state.isBlocked, isTrue);
        expect(notifier.state.triggeredBy426, isTrue);
        expect(notifier.state.policy?.minReleaseDate, '2027-01-05');

        // Stale gen=0 check finally resolves as non-blocking -> MUST be discarded!
        slowFirstCheck.complete(
          _jsonResponse(200, <String, dynamic>{
            'ok': true,
            'policy': <String, dynamic>{
              'enabled': false,
              'min_release_date': '',
              'min_version': '',
            },
          }),
        );
        expect(await staleCheckFuture, isTrue);
        expect(notifier.state.isBlocked, isTrue);
        expect(notifier.state.triggeredBy426, isTrue);
        expect(notifier.state.policy?.minReleaseDate, '2027-01-05');

        // A NEW check initiated AFTER the 426 is allowed to lift the block
        expect(await notifier.checkPolicy(force: true), isFalse);
        expect(notifier.state.isBlocked, isFalse);
        expect(notifier.state.triggeredBy426, isFalse);
        expect(requestCount, 2);
      },
    );

    test(
      'downloadAndInstallForForceUpdate rejects stale cached asset and installs policy-compliant release',
      () async {
        var manifestVersion = '0.2.18';
        var manifestPublishedAt = '2027-01-02T03:00:00Z';
        var manifestFilename = 'fuckuestc-app-v0.2.18-android-arm64-v8a.apk';

        final adapter = _StubAdapter((options) {
          return _jsonResponse(200, <String, dynamic>{
            'version': manifestVersion,
            'tag': 'v$manifestVersion',
            'published_at': manifestPublishedAt,
            'release_url': 'https://bbs.fuckuestc.com/download',
            'assets': <String, dynamic>{
              'android_arm64': <String, dynamic>{
                'filename': manifestFilename,
                'url':
                    'https://download.fuckuestc.com/app/releases/download/v$manifestVersion/$manifestFilename',
                'sha256': 'b' * 64,
                'size': 2048,
              },
            },
          });
        });

        const cfg = AppConfig(appVersion: '0.2.17');
        final dio = Dio()..httpClientAdapter = adapter;
        final installer = _FakeInstaller();
        final service = _StubUpdateService(
          config: cfg,
          installer: installer,
          dio: dio,
        );
        final notifier = AppUpdateNotifier(
          service: service,
          store: MemoryLocalStore(),
        );

        // 1. Earlier silent check caches v0.2.18 (2027-01-02)
        expect(await notifier.checkForUpdate(silent: true), isTrue);
        expect(
          notifier.state.result?.recommendedAsset?.filename,
          'fuckuestc-app-v0.2.18-android-arm64-v8a.apk',
        );

        // 2. Newer 426 policy requires >= 2027-01-05 / v0.2.19 with embedded asset
        final policyWithAssets = AppUpdatePolicy.fromJson(<String, dynamic>{
          'policy': <String, dynamic>{
            'enabled': true,
            'min_release_date': '2027-01-05',
            'min_version': '0.2.19',
          },
          'latest_version': '0.2.19',
          'latest_tag': 'v0.2.19',
          'latest_published_at': '2027-01-05T03:00:00Z',
          'assets': <String, dynamic>{
            'android_arm64': <String, dynamic>{
              'filename': 'fuckuestc-app-v0.2.19-android-arm64-v8a.apk',
              'url':
                  'https://download.fuckuestc.com/app/releases/download/v0.2.19/fuckuestc-app-v0.2.19-android-arm64-v8a.apk',
              'sha256': 'c' * 64,
              'size': 4096,
            },
          },
        });
        expect(
          AppUpdateNotifier.isResultValidForForceUpdatePolicy(
            notifier.state.result,
            policyWithAssets,
          ),
          isFalse,
        );

        await notifier.downloadAndInstallForForceUpdate(
          policy: policyWithAssets,
        );
        expect(
          installer.installedAssets.last.filename,
          'fuckuestc-app-v0.2.19-android-arm64-v8a.apk',
        );

        // 3. Even newer 426 policy WITHOUT embedded assets forces a fresh manifest fetch
        manifestVersion = '0.2.20';
        manifestPublishedAt = '2027-01-10T03:00:00Z';
        manifestFilename = 'fuckuestc-app-v0.2.20-android-arm64-v8a.apk';
        const policyNoAssets = AppUpdatePolicy(
          enabled: true,
          minReleaseDate: '2027-01-10',
          minVersion: '0.2.20',
          latestVersion: '0.2.20',
          latestPublishedAt: '2027-01-10T03:00:00Z',
        );
        final fetchesBefore = service.fetchManifestCalls;
        await notifier.downloadAndInstallForForceUpdate(policy: policyNoAssets);
        expect(service.fetchManifestCalls, greaterThan(fetchesBefore));
        expect(
          installer.installedAssets.last.filename,
          'fuckuestc-app-v0.2.20-android-arm64-v8a.apk',
        );

        // 4. If fresh manifest STILL serves stale release, refuse to install stale asset
        const stricterUnpublishedPolicy = AppUpdatePolicy(
          enabled: true,
          minReleaseDate: '2027-02-01',
          minVersion: '0.2.25',
          latestVersion: '0.2.25',
          latestPublishedAt: '2027-02-01T03:00:00Z',
        );
        final installsBefore = installer.installedAssets.length;
        await notifier.downloadAndInstallForForceUpdate(
          policy: stricterUnpublishedPolicy,
        );
        expect(installer.installedAssets.length, installsBefore);
        expect(notifier.state.status, AppUpdateStatus.error);
      },
    );
  });
}
