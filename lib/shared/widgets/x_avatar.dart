import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/core.dart';
import '../state/app_state.dart';

/// Resolves an image URL safely, rejecting protocol-relative (`//evil.com`)
/// and non-HTTP(S) schemes (`javascript:`, `data:`, `file:`, etc.).
String resolveSafeImageUrl(String rawUrl, AppConfig config) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('//')) return '';
  if (trimmed.startsWith('/')) {
    return config.resolveBbsUrl(trimmed);
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return '';
  final scheme = uri.scheme.toLowerCase();
  if ((scheme == 'http' || scheme == 'https') && uri.host.trim().isNotEmpty) {
    return trimmed;
  }
  return '';
}

/// Returns `true` ONLY when [resolvedUrl] strictly matches the exact origin
/// (`scheme`, `host`, effective `port`, and empty `userInfo`) of
/// [AppConfig.normalizedBbsOrigin].
///
/// Prevents exfiltrating FuckUESTC OAuth Bearer tokens to external third-party
/// image hosts embedded in BBCode/Markdown posts (e.g. `[img]https://evil.com/x.png[/img]`).
bool isSameOriginBbsMediaUrl(String resolvedUrl, AppConfig config) {
  final target = Uri.tryParse(resolvedUrl.trim());
  final expected = Uri.tryParse(config.normalizedBbsOrigin);
  if (target == null || expected == null) return false;
  return DioMediaFileService.isSameOrigin(target, expected);
}

bool _isSameOriginHepanUrl(String resolvedUrl, AppConfig config) {
  final target = Uri.tryParse(resolvedUrl.trim());
  final expected = Uri.tryParse(config.normalizedHepanOrigin);
  if (target == null || expected == null) return false;
  return DioMediaFileService.isSameOrigin(target, expected);
}

/// Resolves safe HTTP headers for [XNetworkImage].
///
/// Attaches [bbsAuthHeaders] (which carry `Authorization: Bearer ...`) ONLY
/// when [resolvedUrl] is strictly same-origin with `bbs.fuckuestc.com`.
/// All external third-party hosts receive ONLY `User-Agent` (zero credentials).
Map<String, String> resolveSafeImageHeaders({
  required String resolvedUrl,
  required AppConfig config,
  Map<String, String>? bbsAuthHeaders,
}) {
  if (isSameOriginBbsMediaUrl(resolvedUrl, config) &&
      bbsAuthHeaders != null &&
      bbsAuthHeaders.isNotEmpty) {
    return bbsAuthHeaders;
  }
  return <String, String>{'User-Agent': config.userAgent};
}

/// Bounded in-memory negative cache for non-avatar permanent 404/410/415 URLs
/// (avatars use the persistent disk-backed [AvatarNegativeCache]).
final Set<String> _failedImageUrlCache = <String>{};
const int _kMaxFailedImageUrlCache = 1000;

void _recordFailedImageUrl(String url) {
  if (_failedImageUrlCache.length >= _kMaxFailedImageUrlCache) {
    _failedImageUrlCache.remove(_failedImageUrlCache.first);
  }
  _failedImageUrlCache.add(url);
}

/// Clears the session negative image cache (called on sign-out or cache clear).
void clearFailedImageUrlCache() {
  _failedImageUrlCache.clear();
}

/// Authenticated persistent network image backed by [AvatarCacheManager] /
/// [MediaCacheManager] and [DioMediaFileService].
///
/// Key guarantees:
/// - Real-time OAuth Bearer injection, 401 singleflight refresh, cross-origin
///   credential stripping, and dual-channel proxy routing live in
///   [DioMediaFileService] (zero cold-start race or token-rotation flicker).
/// - Uses stable signature-independent `cacheKey`s (`av:*`, `att:*`, `emoji:*`).
/// - Uses Emil Kowalski `kEaseOut` for both fade-in and fade-out (never `ease-in`).
/// - Supports DPR-scaled [memCacheWidth]/[memCacheHeight] downsampling without
///   re-encoding disk files.
class XNetworkImage extends ConsumerWidget {
  const XNetworkImage({
    super.key,
    required this.url,
    this.fallbackUrls = const <String>[],
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.width,
    this.height,
    this.placeholder,
    this.errorWidget,
    this.cacheManager,
    this.cacheKey,
    this.memCacheWidth,
    this.memCacheHeight,
    this.isAvatar = false,
    this.avatarAuthorId,
    this.useOldImageOnUrlChange = false,
  });

  final String url;
  final List<String> fallbackUrls;
  final BoxFit fit;
  final Alignment alignment;
  final double? width;
  final double? height;
  final Widget? placeholder;
  final Widget? errorWidget;
  final BaseCacheManager? cacheManager;
  final String? cacheKey;
  final int? memCacheWidth;
  final int? memCacheHeight;
  final bool isAvatar;
  final int? avatarAuthorId;
  final bool useOldImageOnUrlChange;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final enabled = ref.watch(xNetworkImagesEnabledProvider);
    final config = ref.watch(appConfigProvider);
    final negCache = ref.watch(avatarNegativeCacheProvider);
    final resolved = resolveSafeImageUrl(url, config);
    final fallback = errorWidget ??
        Container(
          width: width,
          height: height,
          color: palette.surfaceElevated,
          alignment: Alignment.center,
          child: Icon(
            Icons.image_outlined,
            size: 20,
            color: palette.inkTertiary,
          ),
        );

    final remainingFallbacks = fallbackUrls
        .where((candidate) => candidate.trim().isNotEmpty)
        .toList(growable: false);

    Widget buildNextOrFallback() {
      if (remainingFallbacks.isEmpty) return fallback;
      return XNetworkImage(
        url: remainingFallbacks.first,
        fallbackUrls: remainingFallbacks.length > 1
            ? remainingFallbacks.sublist(1)
            : const <String>[],
        fit: fit,
        alignment: alignment,
        width: width,
        height: height,
        placeholder: placeholder,
        errorWidget: fallback,
        cacheManager: cacheManager,
        memCacheWidth: memCacheWidth,
        memCacheHeight: memCacheHeight,
        isAvatar: isAvatar,
        avatarAuthorId: avatarAuthorId,
        useOldImageOnUrlChange: useOldImageOnUrlChange,
      );
    }

    if (!enabled) {
      return fallback;
    }
    if (resolved.isEmpty ||
        _failedImageUrlCache.contains(resolved) ||
        negCache.isTransientBackoffActive(resolved)) {
      return buildNextOrFallback();
    }

    final sameOrigin = isSameOriginBbsMediaUrl(resolved, config);
    final isHepan = _isSameOriginHepanUrl(resolved, config);
    final authHeaders =
        sameOrigin ? ref.watch(mediaAuthHeadersProvider).valueOrNull : null;
    final safeHeaders = resolveSafeImageHeaders(
      resolvedUrl: resolved,
      config: config,
      bbsAuthHeaders: authHeaders,
    );

    final effectiveManager = cacheManager ??
        (isAvatar
            ? ref.watch(avatarCacheManagerProvider)
            : ref.watch(mediaCacheManagerProvider));
    final effectiveKey = cacheKey ??
        (isAvatar
            ? avatarCacheKeyForUrl(
                resolved,
                config,
                authorId: avatarAuthorId,
              )
            : mediaCacheKeyForUrl(resolved, config));
    final reduced = kReducedMotionGate(context);

    return CachedNetworkImage(
      key: ValueKey<String>(effectiveKey),
      imageUrl: resolved,
      cacheKey: effectiveKey,
      cacheManager: effectiveManager,
      httpHeaders: safeHeaders,
      fit: fit,
      alignment: alignment,
      width: width,
      height: height,
      memCacheWidth: memCacheWidth,
      memCacheHeight: memCacheHeight,
      useOldImageOnUrlChange: useOldImageOnUrlChange,
      fadeInDuration: reduced ? Duration.zero : kFastDuration,
      fadeOutDuration: reduced ? Duration.zero : kPressDuration,
      fadeInCurve: kEaseOut,
      fadeOutCurve: kEaseOut,
      placeholder: (_, __) =>
          placeholder ??
          Container(
            width: width,
            height: height,
            color: palette.surfaceElevated,
          ),
      errorWidget: (_, __, error) {
        final statusCode =
            error is HttpExceptionWithStatus ? error.statusCode : null;
        if (isAvatar && avatarAuthorId != null && avatarAuthorId! > 0) {
          negCache.recordHttpError(
            uid: avatarAuthorId,
            url: resolved,
            isBbsOrigin: sameOrigin,
            isHepanOrigin: isHepan,
            statusCode: statusCode,
          );
        } else if (statusCode == HttpStatus.notFound ||
            statusCode == HttpStatus.gone ||
            statusCode == HttpStatus.unsupportedMediaType) {
          _recordFailedImageUrl(resolved);
        } else {
          negCache.recordTransientFailure(resolved);
        }
        return buildNextOrFallback();
      },
    );
  }
}

/// Returns `true` when an author record represents an anonymous poster.
bool isAnonymousAuthor({required String name, int? authorId}) {
  final trimmed = name.trim();
  if (authorId != null && authorId > 0) return false;
  return trimmed.isEmpty || trimmed == '匿名' || trimmed == '匿名用户';
}

/// Official bundled new Qingshuihepan default & anonymous avatar assets.
const String kDefaultHepanAvatarAsset = 'assets/avatars/default_avatar.png';
const String kAnonymousHepanAvatarAsset = 'assets/avatars/anonymous_avatar.png';

/// X-style circular avatar backed by [AvatarCacheManager] + persistent
/// [AvatarNegativeCache] with 3-tier resolution:
/// 1. Explicit [avatarUrl] (e.g. `/account/avatar/<id>?v=1`) or archived
///    `https://bbs.fuckuestc.com/avatar/<uid>` (skipped for 12h after `bbs404`)
/// 2. Live UCenter source avatar `https://bbs.uestc.edu.cn/uc_server/data/avatar/...`
///    (Client 2 direct proxy, zero credentials; skipped for 24h after `source404`)
/// 3. Bundled official new Qingshuihepan mascot avatar (`default_avatar.png` /
///    `anonymous_avatar.png`) rendered instantaneously offline with ZERO network
///    requests on anonymous posts or `source404` hits!
class XAvatar extends ConsumerWidget {
  const XAvatar({
    super.key,
    required this.name,
    this.authorId,
    this.avatarUrl,
    this.size = 40,
    this.borderWidth = 0,
    this.borderColor,
    this.isAnonymous = false,
    this.onTap,
  });

  final String name;
  final int? authorId;
  final String? avatarUrl;
  final double size;
  final double borderWidth;
  final Color? borderColor;
  final bool isAnonymous;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);
    final enabled = ref.watch(xNetworkImagesEnabledProvider);
    final negCache = ref.watch(avatarNegativeCacheProvider);
    final effectiveAnon =
        isAnonymous || isAnonymousAuthor(name: name, authorId: authorId);

    final candidateUrls = <String>[];
    void addCandidate(String raw) {
      final resolved = resolveSafeImageUrl(raw, config);
      if (resolved.isNotEmpty && !candidateUrls.contains(resolved)) {
        candidateUrls.add(resolved);
      }
    }

    if (!effectiveAnon) {
      final missStage =
          (authorId != null && authorId! > 0) ? negCache.stageFor(authorId!) : null;
      if (avatarUrl != null && avatarUrl!.trim().isNotEmpty) {
        final resolvedExplicit =
            resolveSafeImageUrl(config.resolveBbsUrl(avatarUrl), config);
        // Standard `/avatar/<uid>` URLs returned by feed/thread payloads MUST
        // respect AvatarNegativeCache; only distinct custom URLs such as
        // `/account/avatar/<uid>?v=...` bypass `/avatar/<uid>` negative state.
        final isStandardUidUrl = authorId != null &&
            authorId! > 0 &&
            resolvedExplicit == config.avatarUrl(authorId!);
        if (!isStandardUidUrl || missStage == null) {
          addCandidate(resolvedExplicit);
        }
      }
      if (authorId != null && authorId! > 0) {
        if (missStage == null) {
          addCandidate(config.avatarUrl(authorId!));
          addCandidate(config.hepanAvatarUrl(authorId!));
        } else if (missStage == AvatarMissStage.bbs404) {
          addCandidate(config.hepanAvatarUrl(authorId!));
        }
        // When missStage == AvatarMissStage.source404, leave candidateUrls
        // empty so the bundled official new Hepan mascot renders offline with
        // ZERO network traffic!
      }
    }

    final assetPath =
        effectiveAnon ? kAnonymousHepanAvatarAsset : kDefaultHepanAvatarAsset;
    final fallback = ClipOval(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: palette.surfaceElevated,
          shape: BoxShape.circle,
          border: Border.all(
            color: palette.divider.withValues(alpha: 0.6),
            width: 0.5,
          ),
        ),
        child: Opacity(
          opacity: 0.84,
          child: Image.asset(
            assetPath,
            key: Key(
              effectiveAnon
                  ? 'x_avatar_anonymous_asset'
                  : 'x_avatar_default_asset',
            ),
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => Center(
              child: Icon(
                Icons.person_rounded,
                size: (size * 0.56).clamp(14.0, 42.0),
                color: palette.inkSecondary,
              ),
            ),
          ),
        ),
      ),
    );

    Widget content;
    if (!enabled || candidateUrls.isEmpty) {
      content = fallback;
    } else {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final memSize = (size * dpr).round().clamp(48, 256);
      content = ClipOval(
        child: XNetworkImage(
          url: candidateUrls.first,
          fallbackUrls: candidateUrls.length > 1
              ? candidateUrls.sublist(1)
              : const <String>[],
          width: size,
          height: size,
          memCacheWidth: memSize,
          memCacheHeight: memSize,
          isAvatar: true,
          avatarAuthorId: effectiveAnon ? null : authorId,
          cacheManager: ref.watch(avatarCacheManagerProvider),
          placeholder: fallback,
          errorWidget: fallback,
        ),
      );
    }

    if (borderWidth > 0) {
      content = Container(
        width: size + borderWidth * 2,
        height: size + borderWidth * 2,
        padding: EdgeInsets.all(borderWidth),
        decoration: BoxDecoration(
          color: borderColor ?? palette.surface,
          shape: BoxShape.circle,
        ),
        child: content,
      );
    }

    if (onTap == null) return content;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: content,
      ),
    );
  }
}
