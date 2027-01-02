import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/core.dart';
import '../../shared/state/app_state.dart';
import '../../shared/utils/sample_data.dart';

/// Resolves Hepan `/goto/<pid>` (and `/goto/<tid>/<pid>`) post-ID links to
/// their parent thread in-app via cloud `GET /api/goto/<pid>` with direct
/// `GET /_/post/find?pid=<pid>` fallback.
class GotoResolverScreen extends ConsumerStatefulWidget {
  const GotoResolverScreen({
    super.key,
    required this.pid,
    this.threadIdHint,
  });

  final String pid;
  final int? threadIdHint;

  @override
  ConsumerState<GotoResolverScreen> createState() => _GotoResolverScreenState();
}

class _GotoResolverScreenState extends ConsumerState<GotoResolverScreen> {
  static final RegExp _pidDigitsRe = RegExp(r'^[1-9]\d{0,17}$');

  bool _loading = true;
  bool _canRetry = false;
  String? _title;
  String? _message;
  String _sourceUrl = '';
  int? _resolvedThreadId;

  String get _cleanPid => widget.pid.trim();

  @override
  void initState() {
    super.initState();
    final config = ref.read(appConfigProvider);
    _sourceUrl = _pidDigitsRe.hasMatch(_cleanPid)
        ? '${config.normalizedHepanOrigin}/goto/$_cleanPid'
        : config.normalizedHepanOrigin;

    if (!_pidDigitsRe.hasMatch(_cleanPid)) {
      _loading = false;
      _title = '无效的帖子编号';
      _message = '无法识别该楼层链接中的帖子编号，请核对链接后重试。';
      return;
    }

    final tidHint = widget.threadIdHint;
    if (tidHint != null && tidHint > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.pushReplacement('/thread/$tidHint?pid=$_cleanPid');
        }
      });
      return;
    }

    unawaited(_resolve());
  }

  Future<void> _resolve() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _canRetry = false;
      _title = null;
      _message = null;
    });

    final pid = _cleanPid;
    final auth = ref.read(authSessionProvider);
    final hasDirect = auth.hepanSession?.isValid ?? false;
    final config = ref.read(appConfigProvider);
    final defaultSourceUrl = '${config.normalizedHepanOrigin}/goto/$pid';

    // Demo mode: search built-in demo threads before showing fallback card.
    if (auth.isDemoMode) {
      for (final card in DemoFixtures.feedCards) {
        final detail = DemoFixtures.threadDetail(card.threadId);
        if (detail.posts.any((p) => p.sourcePostId == pid)) {
          if (mounted) {
            context.pushReplacement('/thread/${card.threadId}?pid=$pid');
          }
          return;
        }
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _title = '该楼层暂未归档';
        _message = '演示模式下未收录帖子 #$pid，你可以在浏览器中打开原站楼层查看。';
        _sourceUrl = defaultSourceUrl;
      });
      return;
    }

    FuckUestcApiException? cloudError;
    GotoPostResolution? cloudRes;

    // 1. Primary path: cloud `/api/goto/<pid>` resolver.
    if (auth.isAuthenticated) {
      try {
        cloudRes =
            await ref.read(fuckUestcClientProvider).resolveGotoPost(pid);
      } on FuckUestcApiException catch (err) {
        cloudError = err;
      } catch (_) {
        cloudError = const FuckUestcApiException(
          statusCode: 0,
          code: 'NETWORK_ERROR',
          message: '连接归档解析服务失败，请稍后重试。',
          isTransient: true,
        );
      }
    }

    if (!mounted) return;

    if (cloudRes != null && cloudRes.threadId > 0) {
      if (cloudRes.archived) {
        context.pushReplacement(
          '/thread/${cloudRes.threadId}?pid=${cloudRes.postId}',
        );
        return;
      }
      setState(() {
        _loading = false;
        _resolvedThreadId = cloudRes!.threadId;
        _sourceUrl = cloudRes.sourceUrl.isNotEmpty
            ? cloudRes.sourceUrl
            : defaultSourceUrl;
        _title = '主题 #${cloudRes.threadId} 尚未归档';
        _message =
            '已定位到原站主题 #${cloudRes.threadId}（楼层编号 #$pid），但归档站暂未收录该帖，可在浏览器中打开原站楼层查看。';
      });
      return;
    }

    // 2. Fallback path: direct Hepan `GET /_/post/find?pid=<pid>`.
    if (hasDirect && cloudError?.isForbidden != true) {
      final pidInt = int.tryParse(pid);
      if (pidInt != null && pidInt > 0) {
        try {
          final loc = await ref
              .read(hepanDirectClientProvider)
              .findPostLocation(pidInt);
          if (!mounted) return;
          if (loc != null && loc.threadId > 0) {
            // ThreadScreen loads exclusively from the archive API; verify the
            // resolved thread exists in the archive before redirecting so we
            // never replace a working original-site fallback with a 404.
            var archivedInCloud = false;
            FuckUestcApiException? archiveCheckError;
            if (auth.isAuthenticated) {
              try {
                await ref.read(fuckUestcClientProvider).fetchThreadDetail(
                      loc.threadId,
                      pageSize: 1,
                      summary: true,
                    );
                archivedInCloud = true;
              } on FuckUestcApiException catch (err) {
                archiveCheckError = err;
              } catch (_) {
                archiveCheckError = const FuckUestcApiException(
                  statusCode: 0,
                  code: 'NETWORK_ERROR',
                  message: '连接归档校验服务失败，请稍后重试，或直接在浏览器中打开原站楼层。',
                  isTransient: true,
                );
              }
            }
            if (!mounted) return;
            if (archivedInCloud) {
              context.pushReplacement('/thread/${loc.threadId}?pid=$pid');
              return;
            }
            final retryableArchiveError = archiveCheckError != null &&
                !archiveCheckError.isNotFound &&
                !archiveCheckError.isForbidden &&
                (archiveCheckError.isTransient ||
                    archiveCheckError.isRateLimited ||
                    archiveCheckError.statusCode >= 500 ||
                    archiveCheckError.statusCode == 0);
            final String directTitle;
            final String directMessage;
            if (archiveCheckError != null && archiveCheckError.isForbidden) {
              directTitle = '受限版面楼层';
              directMessage = archiveCheckError.message;
            } else if (retryableArchiveError) {
              directTitle = archiveCheckError.isRateLimited
                  ? '解析请求过于频繁'
                  : '归档校验暂不可用';
              directMessage =
                  '已通过直连定位到原站主题 #${loc.threadId}（楼层编号 #$pid），但校验归档状态时遇到临时错误：${archiveCheckError.message}';
            } else {
              directTitle = '主题 #${loc.threadId} 尚未归档';
              directMessage = auth.isAuthenticated
                  ? '已通过直连定位到原站主题 #${loc.threadId}（楼层编号 #$pid），但归档站暂未收录该帖，可在浏览器中打开原站楼层查看。'
                  : '已通过直连定位到原站主题 #${loc.threadId}（楼层编号 #$pid），登录后可查看归档内容，或直接在浏览器中打开原站楼层。';
            }
            setState(() {
              _loading = false;
              _canRetry = retryableArchiveError;
              _resolvedThreadId = loc.threadId;
              _sourceUrl = defaultSourceUrl;
              _title = directTitle;
              _message = directMessage;
            });
            return;
          }
        } catch (_) {
          // Fall through to X-style fallback card.
        }
      }
    }

    if (!mounted) return;

    final String title;
    final String message;
    var canRetry = false;
    if (cloudError != null && cloudError.isForbidden) {
      title = '受限版面楼层';
      message = cloudError.message;
    } else if (cloudError != null && cloudError.isRateLimited) {
      title = '解析请求过于频繁';
      message = cloudError.message;
      canRetry = true;
    } else if (cloudError != null && cloudError.isTransient) {
      title = '楼层解析暂不可用';
      message = cloudError.message;
      canRetry = true;
    } else if (!auth.isAuthenticated && !hasDirect) {
      title = '暂无法在站内定位该楼层';
      message = '登录归档账号或连接河畔直连后即可自动定位 #$pid，也可以直接在浏览器打开原站楼层。';
    } else {
      title = '未找到对应归档楼层';
      message = '暂未在归档库中找到帖子编号 #$pid，该楼层可能尚未同步或已删除。';
    }

    setState(() {
      _loading = false;
      _canRetry = canRetry;
      _title = title;
      _message = message;
      _sourceUrl = defaultSourceUrl;
    });
  }

  void _goBack() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  Future<void> _openInBrowser() async {
    final uri = Uri.tryParse(_sourceUrl);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final pidLabel = _cleanPid.isNotEmpty ? '#$_cleanPid' : '';

    return Scaffold(
      backgroundColor: palette.surface,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Container(
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: palette.surface,
                border: Border(bottom: BorderSide(color: palette.divider)),
              ),
              child: Row(
                children: <Widget>[
                  IconButton(
                    tooltip: '返回',
                    onPressed: _goBack,
                    icon: Icon(
                      Icons.arrow_back_rounded,
                      color: palette.inkPrimary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      pidLabel.isEmpty ? '定位楼层' : '定位楼层 $pidLabel',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: palette.inkPrimary,
                        fontFeatures: XTheme.tabularFigures,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: _loading
                        ? _buildLoading(palette, pidLabel)
                        : _buildFallbackCard(palette),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoading(XPalette palette, String pidLabel) {
    return Column(
      key: const Key('goto_resolver_loading'),
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: palette.accent,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '正在定位楼层 $pidLabel…',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: palette.inkPrimary,
            fontFeatures: XTheme.tabularFigures,
          ),
        ),
      ],
    );
  }

  Widget _buildFallbackCard(XPalette palette) {
    return Container(
      key: const Key('goto_resolver_fallback_card'),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: palette.accentSoft,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.travel_explore_rounded,
                  size: 20,
                  color: palette.accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _title ?? '暂未找到该楼层',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: palette.inkPrimary,
                      ),
                    ),
                    if (_resolvedThreadId != null)
                      Text(
                        '原站主题 #$_resolvedThreadId',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.inkSecondary,
                          fontFeatures: XTheme.tabularFigures,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (_message != null && _message!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              _message!,
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: palette.inkSecondary,
              ),
            ),
          ],
          const SizedBox(height: 18),
          if (_pidDigitsRe.hasMatch(_cleanPid))
            FilledButton.icon(
              key: const Key('goto_resolver_open_browser_btn'),
              onPressed: _openInBrowser,
              style: FilledButton.styleFrom(
                backgroundColor: palette.inkPrimary,
                foregroundColor: palette.surface,
                shape: const StadiumBorder(),
                minimumSize: const Size(0, 44),
              ),
              icon: const Icon(Icons.open_in_new_rounded, size: 17),
              label: const Text(
                '在浏览器打开原站楼层',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          if (_canRetry) ...<Widget>[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _resolve,
              style: OutlinedButton.styleFrom(
                shape: const StadiumBorder(),
                side: BorderSide(color: palette.divider),
                foregroundColor: palette.inkPrimary,
                minimumSize: const Size(0, 42),
              ),
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text(
                '重试解析',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
          const SizedBox(height: 10),
          OutlinedButton(
            key: const Key('goto_resolver_back_btn'),
            onPressed: _goBack,
            style: OutlinedButton.styleFrom(
              shape: const StadiumBorder(),
              side: BorderSide(color: palette.divider),
              foregroundColor: palette.inkPrimary,
              minimumSize: const Size(0, 42),
            ),
            child: const Text(
              '返回',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
