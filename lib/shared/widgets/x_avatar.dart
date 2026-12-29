import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/core.dart';
import '../state/app_state.dart';
import '../utils/time_format.dart';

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

/// Authenticated network image wrapper that uses [CachedNetworkImage] in
/// production and safely falls back in headless widget tests.
class XNetworkImage extends ConsumerWidget {
  const XNetworkImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.placeholder,
    this.errorWidget,
  });

  final String url;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget? placeholder;
  final Widget? errorWidget;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.xPalette;
    final enabled = ref.watch(xNetworkImagesEnabledProvider);
    final config = ref.watch(appConfigProvider);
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

    if (!enabled || resolved.isEmpty) {
      return fallback;
    }

    final sameOrigin = isSameOriginBbsMediaUrl(resolved, config);
    final authHeaders =
        sameOrigin ? ref.watch(mediaAuthHeadersProvider).valueOrNull : null;
    final safeHeaders = resolveSafeImageHeaders(
      resolvedUrl: resolved,
      config: config,
      bbsAuthHeaders: authHeaders,
    );
    final reduced = kReducedMotionGate(context);

    return CachedNetworkImage(
      imageUrl: resolved,
      httpHeaders: safeHeaders,
      fit: fit,
      width: width,
      height: height,
      fadeInDuration: reduced ? Duration.zero : kFastDuration,
      fadeOutDuration: reduced ? Duration.zero : kPressDuration,
      placeholder: (_, __) =>
          placeholder ??
          Container(
            width: width,
            height: height,
            color: palette.surfaceElevated,
          ),
      errorWidget: (_, __, ___) => fallback,
    );
  }
}

/// X-style circular avatar with deterministic initial fallback and optional
/// surface ring (e.g. 4px ring on X Profile header).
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

    final rawUrl = (avatarUrl != null && avatarUrl!.trim().isNotEmpty)
        ? config.resolveBbsUrl(avatarUrl)
        : (!isAnonymous && authorId != null && authorId! > 0
            ? config.avatarUrl(authorId!)
            : '');

    final bgColor = isAnonymous
        ? palette.surfaceSubtle
        : deterministicAvatarColor('${authorId ?? 0}:$name');
    final initial = isAnonymous ? '匿' : extractAvatarInitial(name);

    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bgColor,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: isAnonymous ? palette.inkSecondary : Colors.white,
          fontSize: (size * 0.42).clamp(11.0, 32.0),
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
    );

    Widget content;
    if (!enabled || rawUrl.isEmpty || isAnonymous) {
      content = fallback;
    } else {
      content = ClipOval(
        child: XNetworkImage(
          url: rawUrl,
          width: size,
          height: size,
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
