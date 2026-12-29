import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/features/settings/settings_screen.dart';

class _FakeInstaller implements UpdateInstaller {
  _FakeInstaller({
    required this.platform,
  });

  final UpdatePlatformInfo platform;
  ReleaseAsset? lastAsset;
  File? lastFile;
  int openPermissionSettingsCount = 0;

  @override
  Future<UpdatePlatformInfo> detectPlatform() async => platform;

  @override
  Future<InstallOutcome> installVerifiedPackage({
    required ReleaseAsset asset,
    required File verifiedFile,
  }) async {
    lastAsset = asset;
    lastFile = verifiedFile;
    return const InstallOutcome(
      kind: InstallOutcomeKind.launched,
      message: '已启动系统安装器',
    );
  }

  @override
  Future<void> openAndroidInstallPermissionSettings() async {
    openPermissionSettingsCount += 1;
  }
}

void main() {
  group('AppSemVer comparison', () {
    test('compares major, minor, patch, and prerelease accurately', () {
      final v010 = AppSemVer.tryParse('0.1.0')!;
      final v020Beta1 = AppSemVer.tryParse('v0.2.0-beta.1+7')!;
      final v020Beta2 = AppSemVer.tryParse('0.2.0-beta.2')!;
      final v020 = AppSemVer.tryParse('v0.2.0')!;
      final v0100 = AppSemVer.tryParse('0.10.0')!;

      expect(v020 > v010, isTrue);
      expect(v0100 > v020, isTrue);
      expect(v020 > v020Beta2, isTrue);
      expect(v020Beta2 > v020Beta1, isTrue);
      expect(v020Beta1 > v010, isTrue);
      expect(AppSemVer.tryParse('not-a-version'), isNull);
    });
  });

  group('UpdateManifest parsing & platform asset selection', () {
    final validSha = 'a' * 64;
    final manifestJson = <String, dynamic>{
      'version': '0.2.0',
      'tag': 'v0.2.0',
      'min_supported_version': '0.1.5',
      'published_at': '2026-12-29T12:00:00Z',
      'release_url':
          'https://github.com/letsfuckuestc/fuckuestc-app/releases/tag/v0.2.0',
      'notes': '- 新增三端应用内更新\n- 修复发帖排版',
      'assets': <String, dynamic>{
        'android_arm64': <String, dynamic>{
          'filename': 'fuckuestc-app-v0.2.0-android-arm64-v8a.apk',
          'url':
              'https://github.com/letsfuckuestc/fuckuestc-app/releases/download/v0.2.0/fuckuestc-app-v0.2.0-android-arm64-v8a.apk',
          'sha256': validSha,
          'size': 24000000,
        },
        'android_universal': <String, dynamic>{
          'filename': 'fuckuestc-app-v0.2.0-android-universal.apk',
          'url':
              'https://github.com/letsfuckuestc/fuckuestc-app/releases/download/v0.2.0/fuckuestc-app-v0.2.0-android-universal.apk',
          'sha256': validSha,
          'size': 42000000,
        },
        'windows_zip': <String, dynamic>{
          'filename': 'fuckuestc-app-v0.2.0-windows-x64.zip',
          'url':
              'https://github.com/letsfuckuestc/fuckuestc-app/releases/download/v0.2.0/fuckuestc-app-v0.2.0-windows-x64.zip',
          'sha256': validSha,
          'size': 18000000,
        },
        'linux_appimage': <String, dynamic>{
          'filename': 'fuckuestc-app-v0.2.0-linux-x86_64.AppImage',
          'url':
              'https://github.com/letsfuckuestc/fuckuestc-app/releases/download/v0.2.0/fuckuestc-app-v0.2.0-linux-x86_64.AppImage',
          'sha256': validSha,
          'size': 28000000,
        },
        'linux_deb': <String, dynamic>{
          'filename': 'fuckuestc-app-v0.2.0-linux-amd64.deb',
          'url':
              'https://github.com/letsfuckuestc/fuckuestc-app/releases/download/v0.2.0/fuckuestc-app-v0.2.0-linux-amd64.deb',
          'sha256': validSha,
          'size': 25000000,
        },
        'linux_tar_gz': <String, dynamic>{
          'filename': 'fuckuestc-app-v0.2.0-linux-x64.tar.gz',
          'url':
              'https://github.com/letsfuckuestc/fuckuestc-app/releases/download/v0.2.0/fuckuestc-app-v0.2.0-linux-x64.tar.gz',
          'sha256': validSha,
          'size': 21000000,
        },
      },
    };

    test('picks arm64 vs universal on Android and respects mandatory version',
        () {
      final manifest = UpdateManifest.fromManifestJson(manifestJson);

      final arm64Result = AppUpdateService.evaluateManifest(
        currentVersion: '0.1.0',
        manifest: manifest,
        platform: const UpdatePlatformInfo(
          isAndroid: true,
          isWindows: false,
          isLinux: false,
          androidAbis: <String>['arm64-v8a', 'armeabi-v7a'],
        ),
      );
      expect(arm64Result.hasUpdate, isTrue);
      expect(arm64Result.isMandatory, isTrue);
      expect(
        arm64Result.recommendedAsset?.kind,
        UpdateAssetKind.androidArm64,
      );

      final x86Result = AppUpdateService.evaluateManifest(
        currentVersion: '0.1.8',
        manifest: manifest,
        platform: const UpdatePlatformInfo(
          isAndroid: true,
          isWindows: false,
          isLinux: false,
          androidAbis: <String>['x86_64'],
        ),
      );
      expect(x86Result.hasUpdate, isTrue);
      expect(x86Result.isMandatory, isFalse);
      expect(
        x86Result.recommendedAsset?.kind,
        UpdateAssetKind.androidUniversal,
      );
    });

    test('picks AppImage vs deb vs tar.gz on Linux and zip on Windows', () {
      final manifest = UpdateManifest.fromManifestJson(manifestJson);

      expect(
        AppUpdateService.selectAssetForPlatform(
          manifest,
          const UpdatePlatformInfo(
            isAndroid: false,
            isWindows: false,
            isLinux: true,
            linuxAppImagePath: '/home/user/FuckUESTC.AppImage',
            isInstallDirWritable: true,
          ),
        )?.kind,
        UpdateAssetKind.linuxAppImage,
      );

      expect(
        AppUpdateService.selectAssetForPlatform(
          manifest,
          const UpdatePlatformInfo(
            isAndroid: false,
            isWindows: false,
            isLinux: true,
            isLinuxDebInstall: true,
          ),
        )?.kind,
        UpdateAssetKind.linuxDeb,
      );

      expect(
        AppUpdateService.selectAssetForPlatform(
          manifest,
          const UpdatePlatformInfo(
            isAndroid: false,
            isWindows: false,
            isLinux: true,
            isInstallDirWritable: true,
          ),
        )?.kind,
        UpdateAssetKind.linuxTarGz,
      );

      expect(
        AppUpdateService.selectAssetForPlatform(
          manifest,
          const UpdatePlatformInfo(
            isAndroid: false,
            isWindows: true,
            isLinux: false,
            isInstallDirWritable: true,
          ),
        )?.kind,
        UpdateAssetKind.windowsZip,
      );
    });

    test('parses GitHub Releases API JSON + SHA256SUMS.txt fallback', () {
      final sums = UpdateManifest.parseSha256Sums(
        '$validSha  fuckuestc-app-v0.2.0-android-arm64-v8a.apk\n'
        '${'b' * 64} *fuckuestc-app-v0.2.0-windows-x64.zip\n',
      );
      expect(sums['fuckuestc-app-v0.2.0-android-arm64-v8a.apk'], validSha);
      expect(sums['fuckuestc-app-v0.2.0-windows-x64.zip'], 'b' * 64);

      final manifest = UpdateManifest.fromGithubReleaseJson(
        <String, dynamic>{
          'tag_name': 'v0.2.0',
          'html_url':
              'https://github.com/letsfuckuestc/fuckuestc-app/releases/tag/v0.2.0',
          'published_at': '2026-12-29T12:00:00Z',
          'body': 'Release body',
          'assets': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'fuckuestc-app-v0.2.0-android-arm64-v8a.apk',
              'browser_download_url':
                  'https://github.com/letsfuckuestc/fuckuestc-app/releases/download/v0.2.0/fuckuestc-app-v0.2.0-android-arm64-v8a.apk',
              'size': 12345,
            },
          ],
        },
        sha256ByFilename: sums,
      );
      expect(manifest.version, '0.2.0');
      expect(
        manifest.assets[UpdateAssetKind.androidArm64]?.sha256,
        validSha,
      );
    });
  });

  group('Security origin validation & loopback SHA-256 verification', () {
    test('rejects insecure HTTP or untrusted third-party download hosts', () {
      final service = AppUpdateService(
        config: const AppConfig(),
        installer: _FakeInstaller(
          platform: const UpdatePlatformInfo(
            isAndroid: true,
            isWindows: false,
            isLinux: false,
          ),
        ),
      );

      expect(
        service.isAllowedDownloadUrl(
          'https://github.com/letsfuckuestc/fuckuestc-app/releases/download/v0.2.0/app.apk',
        ),
        isTrue,
      );
      expect(
        service.isAllowedDownloadUrl(
          'https://release-assets.githubusercontent.com/some/app.apk',
        ),
        isTrue,
      );
      expect(
        service.isAllowedDownloadUrl('https://bbs.fuckuestc.com/app/app.apk'),
        isTrue,
      );
      expect(
        service.isAllowedDownloadUrl('http://github.com/insecure.apk'),
        isFalse,
      );
      expect(
        service.isAllowedDownloadUrl('https://evil.example.com/fake.apk'),
        isFalse,
      );
      expect(service.isAllowedDownloadUrl('file:///etc/passwd'), isFalse);
    });

    test('downloads, verifies SHA-256, and deletes tampered binaries',
        () async {
      final payload = utf8.encode('fuckuestc-verified-release-binary-bytes');
      final goodSha = sha256.convert(payload).toString();
      final badSha = '0' * 64;

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final baseUrl = 'http://127.0.0.1:${server.port}';

      server.listen((req) async {
        if (req.uri.path == '/latest.json') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'version': '0.2.0',
              'tag': 'v0.2.0',
              'release_url': 'https://github.com/letsfuckuestc/fuckuestc-app/releases/tag/v0.2.0',
              'notes': '测试版本 0.2.0',
              'assets': <String, dynamic>{
                'linux_appimage': <String, dynamic>{
                  'filename': 'fuckuestc-app-v0.2.0-linux-x86_64.AppImage',
                  'url': '$baseUrl/pkg.AppImage',
                  'sha256': goodSha,
                  'size': payload.length,
                },
              },
            }),
          );
          await req.response.close();
          return;
        }
        if (req.uri.path == '/pkg.AppImage') {
          req.response.headers.contentLength = payload.length;
          req.response.add(payload);
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final tempDir = await Directory.systemTemp.createTemp('fu_updater_test_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final fakeInstaller = _FakeInstaller(
        platform: const UpdatePlatformInfo(
          isAndroid: false,
          isWindows: false,
          isLinux: true,
          linuxAppImagePath: '/tmp/FuckUESTC.AppImage',
          isInstallDirWritable: true,
        ),
      );
      final service = AppUpdateService(
        config: AppConfig(
          updateManifestUrl: '$baseUrl/latest.json',
        ),
        installer: fakeInstaller,
        proxyConfig: ProxyEndpointConfig.direct,
        updatesDirectoryProvider: () async => tempDir,
        allowLoopbackHttpForTest: true,
      );

      final check = await service.checkForUpdate();
      expect(check.hasUpdate, isTrue);
      expect(check.recommendedAsset?.kind, UpdateAssetKind.linuxAppImage);

      var sawVerifying = false;
      final downloaded = await service.downloadAndVerify(
        asset: check.recommendedAsset!,
        onProgress: (_, __) {},
        onVerifying: () => sawVerifying = true,
      );
      expect(sawVerifying, isTrue);
      expect(await downloaded.exists(), isTrue);
      expect(await AppUpdateService.computeFileSha256(downloaded), goodSha);

      // Tampered hash must throw UpdateSecurityException and clean up temp part file.
      final tamperedAsset = ReleaseAsset(
        kind: UpdateAssetKind.linuxAppImage,
        filename: 'tampered.AppImage',
        url: '$baseUrl/pkg.AppImage',
        sha256: badSha,
        sizeBytes: payload.length,
      );
      await expectLater(
        () => service.downloadAndVerify(
          asset: tamperedAsset,
          onProgress: (_, __) {},
        ),
        throwsA(isA<UpdateSecurityException>()),
      );
      expect(
        await File('${tempDir.path}/tampered.AppImage').exists(),
        isFalse,
      );
      expect(
        await File('${tempDir.path}/tampered.AppImage.part').exists(),
        isFalse,
      );
    });
  });

  group('AppUpdateNotifier & XUpdateDialog widget flow', () {
    testWidgets('Settings check-update opens XUpdateDialog and skips version',
        (tester) async {
      final payload = utf8.encode('apk-bytes');
      final goodSha = sha256.convert(payload).toString();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final baseUrl = 'http://127.0.0.1:${server.port}';

      server.listen((req) async {
        if (req.uri.path == '/latest.json') {
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'version': '0.3.0',
              'tag': 'v0.3.0',
              'release_url':
                  'https://github.com/letsfuckuestc/fuckuestc-app/releases/tag/v0.3.0',
              'notes': '支持应用内 SHA-256 校验自动更新',
              'assets': <String, dynamic>{
                'android_arm64': <String, dynamic>{
                  'filename': 'fuckuestc-app-v0.3.0-android-arm64-v8a.apk',
                  'url': '$baseUrl/app.apk',
                  'sha256': goodSha,
                  'size': payload.length,
                },
              },
            }),
          );
          await req.response.close();
          return;
        }
        req.response.statusCode = 404;
        await req.response.close();
      });

      final store = MemoryLocalStore();
      final fakeInstaller = _FakeInstaller(
        platform: const UpdatePlatformInfo(
          isAndroid: true,
          isWindows: false,
          isLinux: false,
          androidAbis: <String>['arm64-v8a'],
        ),
      );
      final updateService = AppUpdateService(
        config: AppConfig(
          updateManifestUrl: '$baseUrl/latest.json',
        ),
        installer: fakeInstaller,
        proxyConfig: ProxyEndpointConfig.direct,
        allowLoopbackHttpForTest: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(store),
            appConfigProvider.overrideWithValue(
              AppConfig(
                updateManifestUrl: '$baseUrl/latest.json',
              ),
            ),
            updateInstallerProvider.overrideWithValue(fakeInstaller),
            appUpdateServiceProvider.overrideWithValue(updateService),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.dim),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final checkBtn = find.byKey(const Key('settings_check_update_btn'));
      await tester.scrollUntilVisible(checkBtn, 300);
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
  });
}
