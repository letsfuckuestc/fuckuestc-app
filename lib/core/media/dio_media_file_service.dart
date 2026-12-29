import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;

import '../auth/oauth_service.dart';
import '../config/app_config.dart';
import '../network/proxy_router.dart';
import 'avatar_negative_cache.dart';

/// Raised when an endpoint returns an HTML/non-media document (e.g. a login
/// wall with HTTP 200) so it is NEVER written to the image cache.
class MediaContentTypeRejectedException extends HttpExceptionWithStatus {
  const MediaContentTypeRejectedException({
    required this.contentType,
    required Uri uri,
  }) : super(
          HttpStatus.unsupportedMediaType,
          'Rejected non-media content-type: $contentType',
          uri: uri,
        );

  final String contentType;
}

/// Dual-channel, credential-safe [FileService] for `flutter_cache_manager`.
///
/// Key guarantees:
/// 1. **`bbs.fuckuestc.com` (same-origin)**: routes through Client 1 proxy
///    (`DualProxyConfig.fuckuestc`), injects real-time OAuth Bearer token via
///    [OAuthService.getValidAccessToken], handles HTTP 401 with singleflight
///    refresh-once retry, and forwards `If-None-Match` for `304 Not Modified`.
/// 2. **`bbs.uestc.edu.cn` (UCenter live avatar source)**: routes through
///    Client 2 direct proxy (`DualProxyConfig.hepanDirect`), NEVER attaches
///    `Authorization` or `Cookie`, and normalizes `302 -> noavatar_*.gif`
///    redirects into synthetic `404` so default silhouettes are never cached
///    thousands of times.
/// 3. **Manual redirect loop (`301/302/303/307/308`)**: rejects non-HTTP(S)
///    schemes and `userInfo`, preserves Bearer ONLY across same-origin
///    `bbs.fuckuestc.com` hops, and **strictly strips `Authorization` & `Cookie`**
///    when crossing onto R2 / EWS / CDN presigned URLs.
/// 4. **Cache hygiene**: refuses `text/html` / `application/xhtml+xml` responses
///    and applies a [minCacheTtl] floor on 200/304 responses so short R2 4h
///    headers do not trigger unnecessary re-downloads.
class DioMediaFileService extends FileService {
  DioMediaFileService({
    required this.config,
    required this.oauthService,
    required DualProxyConfig Function() readProxyConfig,
    this.minCacheTtl = const Duration(days: 7),
    this.maxRedirects = 5,
    int concurrentFetches = 12,
    Dio? client1Dio,
    Dio? client2Dio,
    DateTime Function()? clock,
    this.negativeCache,
  })  : _ownsClient1Dio = client1Dio == null,
        _ownsClient2Dio = client2Dio == null,
        _client1Dio = client1Dio ?? _createDefaultDio(config),
        _client2Dio = client2Dio ?? _createDefaultDio(config),
        _clock = clock ?? _defaultUtcClock,
        _bbsOriginUri = Uri.parse(config.normalizedBbsOrigin),
        _hepanOriginUri = Uri.parse(config.normalizedHepanOrigin) {
    this.concurrentFetches = concurrentFetches;
    final initialProxy = readProxyConfig();
    if (_ownsClient1Dio) {
      ProxyRouter.applyToDio(_client1Dio, initialProxy.fuckuestc);
    }
    if (_ownsClient2Dio) {
      ProxyRouter.applyToDio(_client2Dio, initialProxy.hepanDirect);
    }
  }

  static DateTime _defaultUtcClock() => DateTime.now().toUtc();

  static Dio _createDefaultDio(AppConfig config) {
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 30),
        followRedirects: false,
        validateStatus: (status) => status != null && status < 600,
        headers: <String, String>{
          'User-Agent': config.userAgent,
        },
      ),
    );
  }

  final AppConfig config;
  final OAuthService oauthService;
  final Duration minCacheTtl;
  final int maxRedirects;
  final bool _ownsClient1Dio;
  final bool _ownsClient2Dio;
  final Dio _client1Dio;
  final Dio _client2Dio;
  final DateTime Function() _clock;
  final Uri _bbsOriginUri;
  final Uri _hepanOriginUri;
  final AvatarNegativeCache? negativeCache;

  static final RegExp _bbsAvatarUidRe = RegExp(r'^/avatar/(\d+)$');
  static final RegExp _ucAvatarUidRe = RegExp(
    r'/uc_server/data/avatar/(\d{3})/(\d{2})/(\d{2})/(\d{2})_avatar_',
  );

  int? _extractAvatarUid(Uri uri, {required bool onBbs, required bool onHepan}) {
    if (onBbs) {
      final m = _bbsAvatarUidRe.firstMatch(uri.path);
      return m != null ? int.tryParse(m.group(1)!) : null;
    }
    if (onHepan) {
      final m = _ucAvatarUidRe.firstMatch(uri.path);
      if (m != null) {
        return int.tryParse(
          '${m.group(1)}${m.group(2)}${m.group(3)}${m.group(4)}',
        );
      }
    }
    return null;
  }

  // Cross-request singleflight dedupe for staggered concurrent 401 responses.
  String? _lastRefreshedFromToken;
  String? _lastRefreshedToToken;
  Future<String?>? _inflightForceRefresh;

  /// Hot-swaps proxy adapters whenever `dualProxyConfigProvider` updates.
  void updateProxyConfig(DualProxyConfig next) {
    if (_ownsClient1Dio) {
      ProxyRouter.applyToDio(_client1Dio, next.fuckuestc);
    }
    if (_ownsClient2Dio) {
      ProxyRouter.applyToDio(_client2Dio, next.hepanDirect);
    }
  }

  /// Strictly checks scheme, host, effective port, and empty `userInfo`.
  static bool isSameOrigin(Uri target, Uri expected) {
    if (target.userInfo.isNotEmpty) return false;
    final targetScheme = target.scheme.toLowerCase();
    final expectedScheme = expected.scheme.toLowerCase();
    if (targetScheme != expectedScheme) return false;
    if (targetScheme != 'http' && targetScheme != 'https') return false;
    if (target.host.toLowerCase() != expected.host.toLowerCase()) return false;
    int effectivePort(Uri uri) => uri.hasPort
        ? uri.port
        : (uri.scheme.toLowerCase() == 'https' ? 443 : 80);
    return effectivePort(target) == effectivePort(expected);
  }

  bool isBbsOriginUri(Uri uri) => isSameOrigin(uri, _bbsOriginUri);

  bool isHepanOriginUri(Uri uri) => isSameOrigin(uri, _hepanOriginUri);

  /// Detects UCenter default placeholder redirects such as
  /// `/uc_server/images/noavatar_middle.gif`.
  static bool isNoAvatarUri(Uri uri) {
    final lowerPath = uri.path.toLowerCase();
    return lowerPath.contains('/noavatar') ||
        p.basename(lowerPath).startsWith('noavatar');
  }

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    final initialUri = Uri.tryParse(url.trim());
    if (initialUri == null || !_isAllowedHttpUri(initialUri)) {
      throw HttpExceptionWithStatus(
        HttpStatus.badRequest,
        'Unsupported or unsafe media URL: $url',
        uri: initialUri,
      );
    }

    final initialOnBbs = isBbsOriginUri(initialUri);
    final initialOnHepan = isHepanOriginUri(initialUri);
    final neg = negativeCache;
    if (neg != null) {
      final initialUid = _extractAvatarUid(
        initialUri,
        onBbs: initialOnBbs,
        onHepan: initialOnHepan,
      );
      if (initialUid != null && initialUid > 0) {
        if ((initialOnBbs && neg.shouldSkipBbs(initialUid)) ||
            (initialOnHepan && neg.shouldSkipSource(initialUid))) {
          return _DioMediaFileResponse(
            statusCode: HttpStatus.notFound,
            content: const Stream<List<int>>.empty(),
            contentLength: 0,
            validTill: _clock(),
            eTag: null,
            fileExtension: '',
          );
        }
      }
    }

    final ifNoneMatch = _findHeaderCaseInsensitive(
      headers,
      HttpHeaders.ifNoneMatchHeader,
    );

    var currentUri = initialUri;
    var retriedAuth = false;

    for (var hop = 0; hop <= maxRedirects; hop++) {
      final onBbs = isBbsOriginUri(currentUri);
      final onHepan = isHepanOriginUri(currentUri);
      final dio = onHepan ? _client2Dio : _client1Dio;

      String? sentBearer;
      final requestHeaders = <String, String>{
        'User-Agent': config.userAgent,
        'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
      };
      if (hop == 0 && ifNoneMatch != null && ifNoneMatch.isNotEmpty) {
        requestHeaders[HttpHeaders.ifNoneMatchHeader] = ifNoneMatch;
      }

      if (onBbs) {
        sentBearer = await _readCurrentBearer();
        if (sentBearer != null && sentBearer.isNotEmpty) {
          requestHeaders[HttpHeaders.authorizationHeader] =
              'Bearer $sentBearer';
        }
      }

      final response = await dio.get<ResponseBody>(
        currentUri.toString(),
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: false,
          headers: requestHeaders,
          validateStatus: (status) => status != null && status < 600,
        ),
      );

      final status = response.statusCode ?? 0;

      // 1) Same-origin first-hop 401 -> singleflight OAuth refresh & retry once.
      if (status == HttpStatus.unauthorized &&
          onBbs &&
          hop == 0 &&
          !retriedAuth) {
        await _drainQuietly(response.data);
        retriedAuth = true;
        final refreshed = await _refreshAfter401(sentBearer);
        if (refreshed != null && refreshed.isNotEmpty) {
          hop--; // Retry hop 0 with the refreshed token.
          continue;
        }
        return _DioMediaFileResponse(
          statusCode: HttpStatus.unauthorized,
          content: const Stream<List<int>>.empty(),
          contentLength: 0,
          validTill: _clock(),
          eTag: null,
          fileExtension: '',
        );
      }

      // 2) Manual redirect loop (301/302/303/307/308) with strict cross-origin
      //    credential stripping & UCenter noavatar normalization.
      if (_isRedirectStatus(status)) {
        await _drainQuietly(response.data);
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null || location.trim().isEmpty) {
          return _DioMediaFileResponse(
            statusCode: HttpStatus.badGateway,
            content: const Stream<List<int>>.empty(),
            contentLength: 0,
            validTill: _clock(),
            eTag: null,
            fileExtension: '',
          );
        }
        if (hop >= maxRedirects) {
          throw HttpExceptionWithStatus(
            310,
            'Too many redirects while fetching media',
            uri: currentUri,
          );
        }
        final nextUri = currentUri.resolve(location.trim());
        if (!_isAllowedHttpUri(nextUri)) {
          throw HttpExceptionWithStatus(
            HttpStatus.badRequest,
            'Rejected unsafe redirect target',
            uri: currentUri,
          );
        }
        if (onHepan && isNoAvatarUri(nextUri)) {
          final uid = _extractAvatarUid(currentUri, onBbs: false, onHepan: true);
          if (uid != null && uid > 0) {
            negativeCache?.recordSource404(uid);
          }
          return _DioMediaFileResponse(
            statusCode: HttpStatus.notFound,
            content: const Stream<List<int>>.empty(),
            contentLength: 0,
            validTill: _clock(),
            eTag: null,
            fileExtension: '',
          );
        }
        currentUri = nextUri;
        continue;
      }

      // 3) 304 Not Modified -> keep cached file and renew validTill.
      if (status == HttpStatus.notModified) {
        await _drainQuietly(response.data);
        final eTag =
            response.headers.value(HttpHeaders.etagHeader) ?? ifNoneMatch;
        return _DioMediaFileResponse(
          statusCode: HttpStatus.notModified,
          content: const Stream<List<int>>.empty(),
          contentLength: 0,
          validTill: _computeValidTill(
            response.headers.value(HttpHeaders.cacheControlHeader),
          ),
          eTag: eTag,
          fileExtension: '',
        );
      }

      // 4) 200 / 202 OK -> reject HTML error/login pages; apply minCacheTtl floor.
      if (status == HttpStatus.ok || status == HttpStatus.accepted) {
        final rawContentType =
            response.headers.value(HttpHeaders.contentTypeHeader) ?? '';
        final mime = _extractMimeType(rawContentType);
        if (_isRejectedHtmlMime(mime)) {
          await _drainQuietly(response.data);
          throw MediaContentTypeRejectedException(
            contentType: mime,
            uri: currentUri,
          );
        }

        final contentLength = int.tryParse(
          response.headers.value(HttpHeaders.contentLengthHeader) ?? '',
        );
        final bodyStream = response.data?.stream.map<List<int>>(
              (Uint8List chunk) => chunk,
            ) ??
            const Stream<List<int>>.empty();

        return _DioMediaFileResponse(
          statusCode: status,
          content: bodyStream,
          contentLength: contentLength,
          validTill: _computeValidTill(
            response.headers.value(HttpHeaders.cacheControlHeader),
          ),
          eTag: response.headers.value(HttpHeaders.etagHeader),
          fileExtension: _resolveFileExtension(mime, currentUri),
        );
      }

      // 5) Any other status (404/403/429/5xx): drain body so sockets don't leak.
      await _drainQuietly(response.data);
      if (status == HttpStatus.notFound && negativeCache != null) {
        final uid = _extractAvatarUid(
          currentUri,
          onBbs: onBbs,
          onHepan: onHepan,
        );
        if (uid != null && uid > 0) {
          if (onBbs) {
            negativeCache!.recordBbs404(uid);
          } else if (onHepan) {
            negativeCache!.recordSource404(uid);
          }
        }
      }
      return _DioMediaFileResponse(
        statusCode: status,
        content: const Stream<List<int>>.empty(),
        contentLength: 0,
        validTill: _clock(),
        eTag: null,
        fileExtension: '',
      );
    }

    throw HttpExceptionWithStatus(
      310,
      'Exceeded redirect limit ($maxRedirects)',
      uri: initialUri,
    );
  }

  Future<String?> _readCurrentBearer() async {
    try {
      return await oauthService.getValidAccessToken();
    } catch (_) {
      return null;
    }
  }

  Future<String?> _refreshAfter401(String? failedToken) async {
    if (failedToken != null &&
        failedToken == _lastRefreshedFromToken &&
        _lastRefreshedToToken != null &&
        _lastRefreshedToToken!.isNotEmpty) {
      return _lastRefreshedToToken;
    }

    final existing = _inflightForceRefresh;
    if (existing != null) {
      return existing;
    }

    try {
      final latest = await oauthService.getValidAccessToken();
      if (latest != null && latest.isNotEmpty && latest != failedToken) {
        _lastRefreshedFromToken = failedToken;
        _lastRefreshedToToken = latest;
        return latest;
      }
    } catch (_) {
      // Proceed to forced refresh below.
    }

    late final Future<String?> future;
    future = () async {
      try {
        final refreshed =
            await oauthService.getValidAccessToken(forceRefresh: true);
        if (refreshed != null && refreshed.isNotEmpty) {
          _lastRefreshedFromToken = failedToken;
          _lastRefreshedToToken = refreshed;
        }
        return refreshed;
      } catch (_) {
        return null;
      }
    }()
        .whenComplete(() {
      if (identical(_inflightForceRefresh, future)) {
        _inflightForceRefresh = null;
      }
    });
    _inflightForceRefresh = future;
    return future;
  }

  DateTime _computeValidTill(String? cacheControlHeader) {
    var serverDuration = Duration.zero;
    if (cacheControlHeader != null && cacheControlHeader.trim().isNotEmpty) {
      for (final rawDirective in cacheControlHeader.split(',')) {
        final directive = rawDirective.trim().toLowerCase();
        if (directive.startsWith('max-age=')) {
          final seconds = int.tryParse(directive.substring(8).trim());
          if (seconds != null && seconds > 0) {
            serverDuration = Duration(seconds: seconds);
          }
        }
      }
    }
    final effective =
        serverDuration > minCacheTtl ? serverDuration : minCacheTtl;
    return _clock().add(effective);
  }

  static bool _isAllowedHttpUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') &&
        uri.host.trim().isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  static bool _isRedirectStatus(int status) {
    return status == HttpStatus.movedPermanently ||
        status == HttpStatus.found ||
        status == HttpStatus.seeOther ||
        status == HttpStatus.temporaryRedirect ||
        status == HttpStatus.permanentRedirect;
  }

  static String? _findHeaderCaseInsensitive(
    Map<String, String>? headers,
    String targetName,
  ) {
    if (headers == null || headers.isEmpty) return null;
    final lower = targetName.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lower) {
        return entry.value.trim();
      }
    }
    return null;
  }

  static String _extractMimeType(String rawHeader) {
    if (rawHeader.trim().isEmpty) return '';
    return rawHeader.split(';').first.trim().toLowerCase();
  }

  static bool _isRejectedHtmlMime(String mime) {
    return mime == 'text/html' || mime == 'application/xhtml+xml';
  }

  static String _resolveFileExtension(String mime, Uri uri) {
    const mimeToExt = <String, String>{
      'image/jpeg': '.jpg',
      'image/jpg': '.jpg',
      'image/png': '.png',
      'image/webp': '.webp',
      'image/gif': '.gif',
      'image/avif': '.avif',
      'image/bmp': '.bmp',
      'image/svg+xml': '.svg',
      'image/x-icon': '.ico',
      'image/vnd.microsoft.icon': '.ico',
    };
    final mapped = mimeToExt[mime];
    if (mapped != null) return mapped;
    final pathExt = p.extension(uri.path).toLowerCase();
    if (pathExt.length >= 2 && pathExt.length <= 6) {
      return pathExt;
    }
    return '.img';
  }

  static Future<void> _drainQuietly(ResponseBody? body) async {
    if (body == null) return;
    try {
      await body.stream.drain<void>();
    } catch (_) {
      // Ignore closed/aborted body streams.
    }
  }
}

class _DioMediaFileResponse implements FileServiceResponse {
  const _DioMediaFileResponse({
    required this.statusCode,
    required this.content,
    required this.contentLength,
    required this.validTill,
    required this.eTag,
    required this.fileExtension,
  });

  @override
  final int statusCode;

  @override
  final Stream<List<int>> content;

  @override
  final int? contentLength;

  @override
  final DateTime validTill;

  @override
  final String? eTag;

  @override
  final String fileExtension;
}
