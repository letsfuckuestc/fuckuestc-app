import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/app_config.dart';
import '../models/json_helpers.dart';
import '../network/proxy_router.dart';
import 'update_installer.dart';
import 'update_models.dart';

/// Raised when a release download fails cryptographic integrity or origin checks.
class UpdateSecurityException implements Exception {
  const UpdateSecurityException(this.message);

  final String message;

  @override
  String toString() => 'UpdateSecurityException: $message';
}

/// Cross-platform in-app updater service (Android / Windows / Linux).
///
/// Features:
/// - Fetches `latest.json` (configurable via `AppConfig.updateManifestUrl`) and
///   falls back cleanly to GitHub Releases API + `SHA256SUMS.txt`.
/// - Routes manifest checks and downloads through Client 1 proxy configuration
///   (`dualProxyConfigProvider.fuckuestc`, supporting HTTP/SOCKS5/System/Direct).
/// - Strictly validates HTTPS download origins & enforces streaming SHA-256
///   verification before handing off to [UpdateInstaller].
class AppUpdateService {
  AppUpdateService({
    required AppConfig config,
    required UpdateInstaller installer,
    ProxyEndpointConfig proxyConfig = ProxyEndpointConfig.system,
    Dio? dio,
    Future<Directory> Function()? updatesDirectoryProvider,
    this.allowLoopbackHttpForTest = false,
  })  : _config = config,
        _installer = installer,
        _updatesDirectoryProvider =
            updatesDirectoryProvider ?? _defaultUpdatesDirectory,
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(minutes: 5),
                headers: <String, String>{
                  'Accept': 'application/json',
                  'User-Agent': config.userAgent,
                },
                followRedirects: true,
                maxRedirects: 5,
              ),
            ) {
    if (dio == null) {
      ProxyRouter.applyToDio(_dio, proxyConfig);
    }
  }

  final AppConfig _config;
  final UpdateInstaller _installer;
  final Future<Directory> Function() _updatesDirectoryProvider;
  final Dio _dio;
  final bool allowLoopbackHttpForTest;

  void updateProxyConfig(ProxyEndpointConfig next) {
    ProxyRouter.applyToDio(_dio, next);
  }

  /// Fetches the latest release manifest and compares it against [AppConfig.appVersion].
  Future<UpdateCheckResult> checkForUpdate({
    CancelToken? cancelToken,
  }) async {
    final manifest = await fetchManifest(cancelToken: cancelToken);
    final platformInfo = await _installer.detectPlatform();
    return evaluateManifest(
      currentVersion: _config.appVersion,
      manifest: manifest,
      platform: platformInfo,
    );
  }

  /// Pure version comparison & platform asset selection logic.
  static UpdateCheckResult evaluateManifest({
    required String currentVersion,
    required UpdateManifest manifest,
    required UpdatePlatformInfo platform,
  }) {
    final currentSem = AppSemVer.tryParse(currentVersion);
    final remoteSem = manifest.semVer;
    final hasUpdate =
        currentSem != null && remoteSem != null && remoteSem > currentSem;
    final minSem = manifest.minSupportedSemVer;
    final isMandatory =
        hasUpdate && minSem != null && currentSem < minSem;

    return UpdateCheckResult(
      currentVersion: currentVersion,
      manifest: manifest,
      hasUpdate: hasUpdate,
      isMandatory: isMandatory,
      recommendedAsset: selectAssetForPlatform(manifest, platform),
    );
  }

  /// Chooses the optimal downloadable artifact for the current OS / ABI / package format.
  static ReleaseAsset? selectAssetForPlatform(
    UpdateManifest manifest,
    UpdatePlatformInfo platform,
  ) {
    final assets = manifest.assets;
    if (assets.isEmpty) return null;

    if (platform.isAndroid) {
      if (platform.prefersAndroidArm64 &&
          assets.containsKey(UpdateAssetKind.androidArm64)) {
        return assets[UpdateAssetKind.androidArm64];
      }
      return assets[UpdateAssetKind.androidUniversal] ??
          assets[UpdateAssetKind.androidArm64];
    }

    if (platform.isWindows) {
      return assets[UpdateAssetKind.windowsZip] ??
          assets[UpdateAssetKind.windowsMsix];
    }

    if (platform.isLinux) {
      if ((platform.linuxAppImagePath ?? '').isNotEmpty &&
          assets.containsKey(UpdateAssetKind.linuxAppImage)) {
        return assets[UpdateAssetKind.linuxAppImage];
      }
      if (platform.isLinuxDebInstall &&
          assets.containsKey(UpdateAssetKind.linuxDeb)) {
        return assets[UpdateAssetKind.linuxDeb];
      }
      if (platform.isInstallDirWritable &&
          assets.containsKey(UpdateAssetKind.linuxTarGz)) {
        return assets[UpdateAssetKind.linuxTarGz];
      }
      return assets[UpdateAssetKind.linuxAppImage] ??
          assets[UpdateAssetKind.linuxDeb] ??
          assets[UpdateAssetKind.linuxTarGz];
    }

    return null;
  }

  /// Fetches `latest.json` first; if unavailable (e.g. 404 before first manifest
  /// release), falls back to GitHub Releases API + `SHA256SUMS.txt`.
  Future<UpdateManifest> fetchManifest({CancelToken? cancelToken}) async {
    Object? primaryError;
    final primaryUrl = _config.updateManifestUrl.trim();
    if (primaryUrl.isNotEmpty) {
      try {
        final resp = await _dio.get<dynamic>(
          primaryUrl,
          cancelToken: cancelToken,
          options: Options(responseType: ResponseType.plain),
        );
        final decoded = _decodeJsonMap(resp.data);
        if (decoded != null &&
            (decoded.containsKey('version') || decoded.containsKey('tag'))) {
          return UpdateManifest.fromManifestJson(decoded);
        }
      } catch (err) {
        primaryError = err;
      }
    }

    // Fallback to GitHub Releases API (+ SHA256SUMS.txt if published).
    try {
      final apiResp = await _dio.get<dynamic>(
        _config.githubLatestReleaseApiUrl,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.plain,
          headers: const <String, String>{
            'Accept': 'application/vnd.github+json',
          },
        ),
      );
      final ghJson = _decodeJsonMap(apiResp.data);
      if (ghJson == null || jsonStringOr(ghJson['tag_name']).isEmpty) {
        throw const FormatException('无法解析版本发布元数据。');
      }

      var shaMap = const <String, String>{};
      for (final rawAsset in jsonList(ghJson['assets'])) {
        final assetMap = jsonMap(rawAsset);
        if (assetMap == null) continue;
        if (jsonStringOr(assetMap['name']) == 'SHA256SUMS.txt') {
          final sumsUrl = jsonStringOr(assetMap['browser_download_url']);
          if (isAllowedDownloadUrl(sumsUrl)) {
            try {
              final sumsResp = await _dio.get<String>(
                sumsUrl,
                cancelToken: cancelToken,
                options: Options(responseType: ResponseType.plain),
              );
              if (sumsResp.data != null) {
                shaMap = UpdateManifest.parseSha256Sums(sumsResp.data!);
              }
            } catch (_) {
              // Keep empty map; integrity gate will require sha256 before auto-install.
            }
          }
          break;
        }
      }
      return UpdateManifest.fromGithubReleaseJson(
        ghJson,
        sha256ByFilename: shaMap,
      );
    } catch (fallbackErr) {
      throw Exception(
        _friendlyError(fallbackErr, primaryError: primaryError),
      );
    }
  }

  /// Validates that [rawUrl] uses HTTPS and points to a trusted release host.
  bool isAllowedDownloadUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.host.trim().isEmpty) return false;
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();

    if (allowLoopbackHttpForTest &&
        scheme == 'http' &&
        (host == '127.0.0.1' || host == 'localhost')) {
      return true;
    }
    if (scheme != 'https') return false;

    if (host == 'github.com' ||
        host == 'api.github.com' ||
        host == 'githubusercontent.com' ||
        host.endsWith('.githubusercontent.com') ||
        host == 'fuckuestc.com' ||
        host.endsWith('.fuckuestc.com')) {
      return true;
    }

    final customManifestHost =
        Uri.tryParse(_config.updateManifestUrl)?.host.toLowerCase();
    if (customManifestHost != null &&
        customManifestHost.isNotEmpty &&
        host == customManifestHost) {
      return true;
    }
    final bbsHost = Uri.tryParse(_config.bbsOrigin)?.host.toLowerCase();
    if (bbsHost != null && bbsHost.isNotEmpty && host == bbsHost) {
      return true;
    }
    return false;
  }

  /// Downloads [asset] to the app's private `updates/` directory and enforces
  /// streaming SHA-256 verification before returning the verified [File].
  Future<File> downloadAndVerify({
    required ReleaseAsset asset,
    required void Function(int received, int total) onProgress,
    void Function()? onVerifying,
    CancelToken? cancelToken,
  }) async {
    if (!isAllowedDownloadUrl(asset.url)) {
      throw UpdateSecurityException('拒绝从非受信任来源下载更新包：${asset.url}');
    }
    if (!asset.hasSha256) {
      throw const UpdateSecurityException(
        '该发布包缺少 SHA-256 校验值，为保证安全请前往 GitHub Releases 手动核验下载。',
      );
    }

    final dir = await _updatesDirectoryProvider();
    await dir.create(recursive: true);

    final safeFilename = _sanitizeFilename(asset.filename);
    final finalFile = File(p.join(dir.path, safeFilename));
    final partFile = File('${finalFile.path}.part');

    // Reuse an already-downloaded file if its SHA-256 already matches.
    if (await finalFile.exists()) {
      final existingHash = await computeFileSha256(finalFile);
      if (existingHash == asset.sha256!.toLowerCase()) {
        final len = await finalFile.length();
        onProgress(len, len);
        return finalFile;
      }
      try {
        await finalFile.delete();
      } catch (_) {}
    }

    try {
      await _dio.download(
        asset.url,
        partFile.path,
        cancelToken: cancelToken,
        options: Options(
          headers: <String, String>{
            'Accept': 'application/octet-stream',
            'User-Agent': _config.userAgent,
          },
        ),
        onReceiveProgress: (received, total) {
          final effectiveTotal = total > 0 ? total : asset.sizeBytes;
          onProgress(received, effectiveTotal);
        },
      );
    } catch (_) {
      try {
        if (await partFile.exists()) await partFile.delete();
      } catch (_) {}
      rethrow;
    }

    onVerifying?.call();
    final actualSha = await computeFileSha256(partFile);
    final expectedSha = asset.sha256!.toLowerCase();
    if (actualSha != expectedSha) {
      try {
        await partFile.delete();
      } catch (_) {}
      throw const UpdateSecurityException(
        '安装包 SHA-256 校验不匹配，已自动删除损坏或异常文件。请重试或从官方 Release 页面手动下载。',
      );
    }

    if (await finalFile.exists()) {
      await finalFile.delete();
    }
    return partFile.rename(finalFile.path);
  }

  /// Hands off an already-verified file to the platform native installer.
  Future<InstallOutcome> installVerifiedPackage({
    required ReleaseAsset asset,
    required File verifiedFile,
  }) {
    return _installer.installVerifiedPackage(
      asset: asset,
      verifiedFile: verifiedFile,
    );
  }

  Future<void> openAndroidInstallPermissionSettings() =>
      _installer.openAndroidInstallPermissionSettings();

  /// Computes lowercase hex SHA-256 of [file] using streaming chunks (O(1) RAM).
  static Future<String> computeFileSha256(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString().toLowerCase();
  }

  static Future<Directory> _defaultUpdatesDirectory() async {
    final base = await getTemporaryDirectory();
    return Directory(p.join(base.path, 'updates'));
  }

  static String _sanitizeFilename(String raw) {
    final base = p.basename(raw.trim());
    final cleaned = base.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    return cleaned.isEmpty ? 'fuckuestc_update.bin' : cleaned;
  }

  static Map<String, dynamic>? _decodeJsonMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is String && raw.trim().isNotEmpty) {
      return jsonMap(jsonDecode(raw));
    }
    return null;
  }

  static String _friendlyError(Object err, {Object? primaryError}) {
    if (err is DioException) {
      final code = err.response?.statusCode;
      if (code == 404) {
        return '仓库尚未发布正式 Release 版本。';
      }
      if (code == 403 || code == 429) {
        return 'GitHub 接口请求受限，请稍后重试或检查代理设置。';
      }
      return '无法连接更新源，请检查网络或 Client 1 代理设置。';
    }
    if (primaryError is DioException &&
        primaryError.response?.statusCode == 404) {
      return '仓库尚未发布正式 Release 版本。';
    }
    return '检查更新失败，请稍后重试。';
  }
}
