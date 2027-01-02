import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/app_build_info.dart';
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
/// - Prefers our direct-TCP self-hosted release origin
///   (`download.fuckuestc.com/app/releases/latest.json`), falling back cleanly
///   to `bbs.fuckuestc.com/app/releases/latest.json`, GitHub Releases
///   `latest.json`, and GitHub Releases API + `SHA256SUMS.txt`.
/// - Accelerates large package downloads with 4-way parallel HTTP `Range` slices
///   when supported by the server, plus HTTP `Range` + `If-Range` resumable
///   downloads (preserving `.part` across transient drops) and automatic mirror ->
///   GitHub fallback.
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
    this.parallelChunkThresholdBytes = 4 * 1024 * 1024,
    this.parallelChunkCount = 4,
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
                  'X-Fuckuestc-App-Version': config.appVersion,
                  'X-Fuckuestc-App-Build-Date': kAppReleaseDate,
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

  /// Minimum file size required before engaging parallel `Range` chunk downloads.
  final int parallelChunkThresholdBytes;

  /// Number of concurrent HTTP `Range` streams used for accelerated downloads.
  final int parallelChunkCount;

  void updateProxyConfig(ProxyEndpointConfig next) {
    ProxyRouter.applyToDio(_dio, next);
  }

  /// Human-readable source label shown in the download progress UI.
  String describeDownloadSource(String rawUrl) {
    final host = Uri.tryParse(rawUrl.trim())?.host.toLowerCase() ?? '';
    final bbsHost = Uri.tryParse(_config.bbsOrigin)?.host.toLowerCase() ?? '';
    if (host == 'fuckuestc.com' ||
        host.endsWith('.fuckuestc.com') ||
        (bbsHost.isNotEmpty && host == bbsHost)) {
      return '本机加速源';
    }
    if (allowLoopbackHttpForTest &&
        (host == '127.0.0.1' || host == 'localhost')) {
      final primaryHost =
          Uri.tryParse(_config.updateManifestUrl)?.host.toLowerCase() ?? '';
      if (host == primaryHost) return '本机加速源';
    }
    return 'GitHub 备用源';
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
    String currentBuildDate = kAppReleaseDate,
  }) {
    final currentSem = AppSemVer.tryParse(currentVersion);
    final remoteSem = manifest.semVer;
    final hasUpdate =
        currentSem != null && remoteSem != null && remoteSem > currentSem;
    final minSem = manifest.minSupportedSemVer;
    final blockedByPolicy = manifest.updatePolicy != null &&
        isClientBlockedByUpdatePolicy(
          policy: manifest.updatePolicy!,
          currentVersion: currentVersion,
          currentBuildDate: currentBuildDate,
        );
    final isMandatory =
        (hasUpdate && minSem != null && currentSem < minSem) || blockedByPolicy;

    return UpdateCheckResult(
      currentVersion: currentVersion,
      manifest: manifest,
      hasUpdate: hasUpdate,
      isMandatory: isMandatory,
      recommendedAsset: selectAssetForPlatform(manifest, platform),
    );
  }

  /// Resolves an [UpdateCheckResult] directly from an already-fetched [manifest]
  /// (for example, release metadata attached to `GET /api/app/update-policy` or
  /// an HTTP `426 APP_UPDATE_REQUIRED` payload).
  Future<UpdateCheckResult> buildResultFromManifest(
    UpdateManifest manifest, {
    String currentBuildDate = kAppReleaseDate,
  }) async {
    final platformInfo = await _installer.detectPlatform();
    return evaluateManifest(
      currentVersion: _config.appVersion,
      manifest: manifest,
      platform: platformInfo,
      currentBuildDate: currentBuildDate,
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

  /// Fetches `latest.json` from the direct-TCP release origin first, then the
  /// BBS mirror, then GitHub `latest.json`, then GitHub Releases API + `SHA256SUMS.txt`.
  Future<UpdateManifest> fetchManifest({CancelToken? cancelToken}) async {
    Object? primaryError;
    final manifestUrls = <String>[];
    final primaryUrl = _config.updateManifestUrl.trim();
    if (primaryUrl.isNotEmpty) {
      manifestUrls.add(primaryUrl);
    }
    if (!allowLoopbackHttpForTest) {
      final bbsMirrorUrl = _config.bbsFallbackManifestUrl.trim();
      if (bbsMirrorUrl.isNotEmpty && !manifestUrls.contains(bbsMirrorUrl)) {
        manifestUrls.add(bbsMirrorUrl);
      }
      final ghManifestUrl = _config.githubLatestManifestUrl.trim();
      if (ghManifestUrl.isNotEmpty && !manifestUrls.contains(ghManifestUrl)) {
        manifestUrls.add(ghManifestUrl);
      }
    }

    for (final url in manifestUrls) {
      try {
        final resp = await _dio.get<dynamic>(
          url,
          cancelToken: cancelToken,
          options: Options(responseType: ResponseType.plain),
        );
        final decoded = _decodeJsonMap(resp.data);
        if (decoded != null &&
            (decoded.containsKey('version') || decoded.containsKey('tag'))) {
          return UpdateManifest.fromManifestJson(decoded);
        }
      } catch (err) {
        if (err is DioException && CancelToken.isCancel(err)) rethrow;
        primaryError ??= err;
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

  /// Downloads [asset] to the app's private `updates/` directory using:
  /// 1. 4-way parallel HTTP `Range` chunks for large fresh downloads,
  /// 2. HTTP `Range` + `If-Range` resumable streaming across transient drops,
  /// 3. Automatic fallback from self-hosted mirror to `asset.fallbackUrl`, and
  /// 4. Mandatory streaming SHA-256 integrity verification.
  Future<File> downloadAndVerify({
    required ReleaseAsset asset,
    required void Function(int received, int total) onProgress,
    void Function()? onVerifying,
    void Function(String sourceLabel)? onSourceChanged,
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

    final expectedSha = asset.sha256!.toLowerCase();
    final dir = await _updatesDirectoryProvider();
    await dir.create(recursive: true);

    final safeFilename = _sanitizeFilename(asset.filename);
    final finalFile = File(p.join(dir.path, safeFilename));
    final partFile = File('${finalFile.path}.part');
    final partShaFile = File('${partFile.path}.sha256');

    // Reuse an already-downloaded file if its SHA-256 already matches.
    if (await finalFile.exists()) {
      final existingHash = await computeFileSha256(finalFile);
      if (cancelToken?.isCancelled ?? false) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: asset.url),
          reason: 'cancelled',
        );
      }
      if (existingHash == expectedSha) {
        final len = await finalFile.length();
        onProgress(len, len);
        return finalFile;
      }
      await _safeDelete(finalFile);
    }

    // Invalidate stale .part file from a different release version/hash.
    if (await partFile.exists()) {
      String? recordedSha;
      if (await partShaFile.exists()) {
        try {
          recordedSha = (await partShaFile.readAsString()).trim().toLowerCase();
        } catch (_) {}
      }
      if (recordedSha != expectedSha) {
        await _safeDelete(partFile);
        await _safeDelete(partShaFile);
      }
    }

    final candidateUrls = <String>[asset.url];
    final fb = asset.fallbackUrl?.trim();
    if (fb != null &&
        fb.isNotEmpty &&
        fb != asset.url &&
        isAllowedDownloadUrl(fb)) {
      candidateUrls.add(fb);
    }

    Object? lastError;
    StackTrace? lastTrace;
    var downloaded = false;

    for (var i = 0; i < candidateUrls.length; i++) {
      final url = candidateUrls[i];
      onSourceChanged?.call(describeDownloadSource(url));
      try {
        await partShaFile.writeAsString('$expectedSha\n', flush: true);
        final usedParallel = await _tryParallelRangeDownload(
          url: url,
          expectedSha: expectedSha,
          expectedSize: asset.sizeBytes,
          partFile: partFile,
          onProgress: onProgress,
          cancelToken: cancelToken,
        );
        if (!usedParallel) {
          await _downloadResumableSingleStream(
            url: url,
            expectedSha: expectedSha,
            expectedSize: asset.sizeBytes,
            partFile: partFile,
            onProgress: onProgress,
            cancelToken: cancelToken,
          );
        }
        downloaded = true;
        break;
      } catch (err, st) {
        if (err is DioException && CancelToken.isCancel(err)) {
          rethrow;
        }
        if (err is UpdateSecurityException) {
          await _safeDelete(partFile);
          await _safeDelete(partShaFile);
          rethrow;
        }
        lastError = err;
        lastTrace = st;
        // Try next candidate URL (e.g. GitHub fallback) if available.
      }
    }

    if (!downloaded) {
      Error.throwWithStackTrace(
        lastError ?? Exception('下载更新包失败'),
        lastTrace ?? StackTrace.current,
      );
    }

    onVerifying?.call();
    final actualSha = await computeFileSha256(partFile);
    if (actualSha != expectedSha) {
      await _safeDelete(partFile);
      await _safeDelete(partShaFile);
      throw const UpdateSecurityException(
        '安装包 SHA-256 校验不匹配，已自动删除损坏或异常文件。请重试或从官方 Release 页面手动下载。',
      );
    }

    await _safeDelete(partShaFile);
    if (await finalFile.exists()) {
      await finalFile.delete();
    }
    return partFile.rename(finalFile.path);
  }

  /// Attempts an accelerated multi-range download for fresh large files.
  /// Returns `true` if the full file was fetched cleanly via parallel ranges,
  /// or `false` to fall back gracefully to single-stream resumable download.
  Future<bool> _tryParallelRangeDownload({
    required String url,
    required String expectedSha,
    required int expectedSize,
    required File partFile,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
  }) async {
    if (parallelChunkCount < 2) return false;
    // If we already have a valid partial file on disk, resume linearly instead.
    if (await partFile.exists() && await partFile.length() > 0) {
      return false;
    }

    int totalSize;
    String? strongEtag;
    try {
      final headResp = await _dio.head<void>(
        url,
        cancelToken: cancelToken,
        options: Options(
          sendTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 10),
          headers: <String, String>{
            'Accept': 'application/octet-stream',
            'User-Agent': _config.userAgent,
          },
        ),
      );
      final acceptRanges =
          (headResp.headers.value('accept-ranges') ?? '').toLowerCase();
      final clHeader = headResp.headers.value(HttpHeaders.contentLengthHeader);
      final parsedLen = int.tryParse(clHeader ?? '') ?? 0;
      if (!acceptRanges.contains('bytes') ||
          parsedLen < parallelChunkThresholdBytes) {
        return false;
      }
      if (expectedSize > 0 && parsedLen != expectedSize) {
        return false;
      }
      final rawEtag = headResp.headers.value(HttpHeaders.etagHeader)?.trim();
      if (rawEtag != null &&
          rawEtag.startsWith('"') &&
          rawEtag.endsWith('"') &&
          rawEtag.length >= 2) {
        strongEtag = rawEtag;
      }
      totalSize = parsedLen;
    } catch (err) {
      if (err is DioException && CancelToken.isCancel(err)) rethrow;
      return false;
    }

    final chunks = parallelChunkCount.clamp(2, 6);
    final sliceSize = (totalSize / chunks).ceil();
    final ranges = <(int, int)>[];
    var cursor = 0;
    while (cursor < totalSize) {
      final end = (cursor + sliceSize - 1).clamp(cursor, totalSize - 1);
      ranges.add((cursor, end));
      cursor = end + 1;
    }
    if (ranges.length < 2) return false;

    final sliceFiles = List<File>.generate(
      ranges.length,
      (idx) => File('${partFile.path}.slice.$idx'),
    );

    Future<void> cleanupSlices() async {
      for (final sf in sliceFiles) {
        await _safeDelete(sf);
      }
    }

    final siblingCancel = CancelToken();
    void forwardCancel() {
      if (!siblingCancel.isCancelled) {
        siblingCancel.cancel('parent-cancelled');
      }
    }

    if (cancelToken != null) {
      unawaited(cancelToken.whenCancel.then((_) => forwardCancel()));
    }

    final sliceReceived = List<int>.filled(ranges.length, 0);
    var lastReportMs = 0;
    void reportProgress({bool force = false}) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (!force && nowMs - lastReportMs < 80) return;
      lastReportMs = nowMs;
      var sum = 0;
      for (final n in sliceReceived) {
        sum += n;
      }
      onProgress(sum, totalSize);
    }

    try {
      await Future.wait(
        List<Future<void>>.generate(ranges.length, (idx) async {
          try {
            final (start, end) = ranges[idx];
            final expectedSliceLen = end - start + 1;
            final resp = await _dio.get<ResponseBody>(
              url,
              cancelToken: siblingCancel,
              options: Options(
                responseType: ResponseType.stream,
                headers: <String, String>{
                  'Accept': 'application/octet-stream',
                  'User-Agent': _config.userAgent,
                  'Range': 'bytes=$start-$end',
                  if (strongEtag != null) 'If-Range': strongEtag,
                },
                validateStatus: (s) => s == 206,
              ),
            );
            final body = resp.data;
            if (body == null) {
              throw const HttpException('Empty Range response body');
            }
            final cr =
                _parseContentRange(resp.headers.value('content-range') ?? '');
            if (cr == null || cr.$1 != start || cr.$2 != end) {
              throw HttpException(
                'Mismatched Content-Range for slice $idx: ${resp.headers.value('content-range')}',
              );
            }

            final sink = sliceFiles[idx].openWrite();
            var sliceBytes = 0;
            try {
              await for (final chunk in body.stream) {
                if (siblingCancel.isCancelled) {
                  throw DioException.requestCancelled(
                    requestOptions: resp.requestOptions,
                    reason: 'cancelled',
                  );
                }
                if (chunk.isEmpty) continue;
                sink.add(chunk);
                sliceBytes += chunk.length;
                sliceReceived[idx] = sliceBytes;
                reportProgress();
              }
              await sink.flush();
            } finally {
              await sink.close();
            }
            if (sliceBytes != expectedSliceLen) {
              throw HttpException(
                'Truncated slice $idx: expected $expectedSliceLen got $sliceBytes',
              );
            }
          } catch (_) {
            // Cancel sibling range streams immediately on first slice failure.
            forwardCancel();
            rethrow;
          }
        }),
      );

      // Assemble contiguous slices 0..N-1 into partFile (O(1) RAM streaming),
      // checking parent cancellation throughout so a cancelled download never
      // proceeds to SHA-256 verification or installation.
      final outSink = partFile.openWrite();
      try {
        for (final sf in sliceFiles) {
          if (cancelToken?.isCancelled ?? false) {
            throw DioException.requestCancelled(
              requestOptions: RequestOptions(path: url),
              reason: 'cancelled',
            );
          }
          await for (final chunk in sf.openRead()) {
            if (cancelToken?.isCancelled ?? false) {
              throw DioException.requestCancelled(
                requestOptions: RequestOptions(path: url),
                reason: 'cancelled',
              );
            }
            outSink.add(chunk);
          }
          await _safeDelete(sf);
        }
        await outSink.flush();
      } finally {
        await outSink.close();
      }
      if (cancelToken?.isCancelled ?? false) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url),
          reason: 'cancelled',
        );
      }
      reportProgress(force: true);
      return true;
    } catch (err) {
      forwardCancel();
      await cleanupSlices();
      await _safeDelete(partFile);
      if (cancelToken?.isCancelled ?? false) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url),
          reason: 'cancelled',
        );
      }
      return false;
    }
  }

  /// Single-stream resumable download supporting HTTP `Range: bytes=<offset>-`
  /// and `If-Range: "<sha256>"`. Keeps `.part` intact on network drops so the
  /// next retry resumes seamlessly from the last written byte.
  Future<void> _downloadResumableSingleStream({
    required String url,
    required String expectedSha,
    required int expectedSize,
    required File partFile,
    required void Function(int received, int total) onProgress,
    CancelToken? cancelToken,
    bool allow416Retry = true,
  }) async {
    var existingLen = 0;
    if (await partFile.exists()) {
      existingLen = await partFile.length();
      if (expectedSize > 0 && existingLen > expectedSize) {
        await _safeDelete(partFile);
        existingLen = 0;
      } else if (expectedSize > 0 && existingLen == expectedSize) {
        onProgress(existingLen, expectedSize);
        return;
      }
    }

    final reqHeaders = <String, String>{
      'Accept': 'application/octet-stream',
      'User-Agent': _config.userAgent,
    };
    if (existingLen > 0) {
      // Release URLs are version-immutable; omit If-Range so mirrors & CDNs with
      // differing ETag formats honor 206 resume, while mandatory final SHA-256
      // guarantees end-to-end cryptographic integrity.
      reqHeaders['Range'] = 'bytes=$existingLen-';
    }

    final resp = await _dio.get<ResponseBody>(
      url,
      cancelToken: cancelToken,
      options: Options(
        responseType: ResponseType.stream,
        headers: reqHeaders,
        validateStatus: (s) =>
            s != null && (s == 200 || s == 206 || s == 416),
      ),
    );

    final status = resp.statusCode ?? 0;
    if (status == 416) {
      await _safeDelete(partFile);
      if (allow416Retry) {
        await _downloadResumableSingleStream(
          url: url,
          expectedSha: expectedSha,
          expectedSize: expectedSize,
          partFile: partFile,
          onProgress: onProgress,
          cancelToken: cancelToken,
          allow416Retry: false,
        );
        return;
      }
      throw const HttpException('HTTP 416 Range Not Satisfiable');
    }

    final body = resp.data;
    if (body == null) {
      throw const HttpException('Empty download stream');
    }

    var startOffset = 0;
    var totalBytes = expectedSize;
    if (status == 206 && existingLen > 0) {
      final cr = resp.headers.value('content-range') ?? '';
      final parsedCr = _parseContentRange(cr);
      if (parsedCr != null && parsedCr.$1 == existingLen) {
        startOffset = existingLen;
        if (parsedCr.$3 > 0) {
          totalBytes = parsedCr.$3;
        }
      } else {
        // Unexpected Content-Range offset; restart cleanly from 0.
        await _safeDelete(partFile);
        if (allow416Retry) {
          await _downloadResumableSingleStream(
            url: url,
            expectedSha: expectedSha,
            expectedSize: expectedSize,
            partFile: partFile,
            onProgress: onProgress,
            cancelToken: cancelToken,
            allow416Retry: false,
          );
          return;
        }
        throw HttpException('Unexpected Content-Range: $cr');
      }
    } else {
      final cl =
          int.tryParse(resp.headers.value(HttpHeaders.contentLengthHeader) ?? '') ??
              0;
      if (cl > 0) totalBytes = cl;
    }

    final sink = partFile.openWrite(
      mode: startOffset > 0 ? FileMode.append : FileMode.write,
    );
    var received = startOffset;
    var lastReportMs = 0;
    onProgress(received, totalBytes);
    try {
      await for (final chunk in body.stream) {
        if (cancelToken?.isCancelled ?? false) {
          throw DioException.requestCancelled(
            requestOptions: resp.requestOptions,
            reason: 'cancelled',
          );
        }
        if (chunk.isEmpty) continue;
        sink.add(chunk);
        received += chunk.length;
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - lastReportMs >= 80 ||
            (totalBytes > 0 && received >= totalBytes)) {
          lastReportMs = nowMs;
          onProgress(received, totalBytes);
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    final expectedTotal = expectedSize > 0
        ? expectedSize
        : (totalBytes > 0 ? totalBytes : 0);
    if (expectedTotal > 0 && received < expectedTotal) {
      throw HttpException(
        'Incomplete download: received $received / $expectedTotal bytes',
      );
    }
    onProgress(received, expectedTotal > 0 ? expectedTotal : received);
  }

  /// Parses `bytes <start>-<end>/<total>` into `(start, end, total)`.
  static (int, int, int)? _parseContentRange(String raw) {
    final match = RegExp(r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$', caseSensitive: false)
        .firstMatch(raw.trim());
    if (match == null) return null;
    final start = int.tryParse(match.group(1)!);
    final end = int.tryParse(match.group(2)!);
    final totalStr = match.group(3)!;
    final total = totalStr == '*' ? 0 : int.tryParse(totalStr);
    if (start == null || end == null || total == null) return null;
    return (start, end, total);
  }

  static Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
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
    // P1-12: Use private application cache directory instead of world-shared
    // `/tmp/updates` on multi-user Linux systems.
    try {
      final cacheBase = await getApplicationCacheDirectory();
      return Directory(p.join(cacheBase.path, 'updates'));
    } catch (_) {
      final supportBase = await getApplicationSupportDirectory();
      return Directory(p.join(supportBase.path, 'updates'));
    }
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
