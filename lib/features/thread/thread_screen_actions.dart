part of 'thread_screen.dart';

mixin _ThreadScreenActionsMixin on _ThreadScreenStateBase {
  void _expandComposer({PostItem? quoteTarget}) {
    if (_searchVisible) {
      _closeInThreadSearch();
    }
    setState(() {
      if (quoteTarget != null) {
        _replyTarget = quoteTarget;
      }
      _composerExpanded = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _composerExpanded && !_replyEmojiPanelOpen) {
        _replyFocusNode.requestFocus();
      }
    });
  }

  void _collapseComposer() {
    _keyboardWasVisible = false;
    _replyFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    if (_composerExpanded || _replyEmojiPanelOpen) {
      setState(() {
        _composerExpanded = false;
        _replyEmojiPanelOpen = false;
      });
    }
  }

  void _closeInThreadSearch() {
    _searchFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
    if (_searchVisible) {
      setState(() {
        _searchVisible = false;
        _searchQuery = '';
        _searchController.clear();
        _remoteSearchHits = const <SearchHit>[];
        _remoteSearchHasMore = false;
      });
    }
  }

  void _applyFilter(ThreadFilterState next) {
    if (next == _filter) return;
    setState(() => _filter = next);
    unawaited(_loadThread(page: 1));
  }

  void _filterByAuthor(int authorId, String authorName) {
    if (authorId <= 0) return;
    _applyFilter(
      _filter.copyWith(
        onlyOp: false,
        authorId: authorId,
        authorName: authorName.trim().isEmpty ? 'UID $authorId' : authorName,
      ),
    );
  }

  Future<void> _muteAuthor(int authorId, String authorName) async {
    if (authorId <= 0) return;
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      ref.read(xToastProvider.notifier).show('演示模式下已模拟屏蔽 @$authorName');
      return;
    }
    try {
      await ref.read(fuckUestcClientProvider).setAuthorPreferenceInThread(
            authorId: authorId,
            action: 'mute',
          );
      if (!mounted) return;
      final detail = _detail;
      if (detail != null) {
        final updated = detail.posts
            .map(
              (p) => p.authorId == authorId
                  ? p.copyWith(isAuthorMuted: true)
                  : p,
            )
            .toList(growable: false);
        setState(() => _detail = detail.copyWith(posts: updated));
      }
      ref.read(xToastProvider.notifier).show(
            '已屏蔽 @$authorName（可在设置中取消）',
            kind: XToastKind.success,
          );
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '屏蔽失败：${err.message}',
            kind: XToastKind.error,
          );
    } catch (_) {
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '屏蔽操作失败，请稍后重试',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _exportFullMarkdown() async {
    final detail = _detail;
    if (detail == null) return;
    final session = ref.read(authSessionProvider);
    final config = ref.read(appConfigProvider);
    try {
      String markdown;
      if (session.isDemoMode || !session.isAuthenticated) {
        final payload = XSharePayload.multi(
          thread: detail.thread,
          selectedPosts: detail.posts,
          activeFilter: _filter,
        );
        markdown = payload.toMarkdown(config);
      } else {
        markdown = await ref
            .read(fuckUestcClientProvider)
            .exportThreadMarkdown(widget.threadId, filter: _filter);
      }
      await Clipboard.setData(ClipboardData(text: markdown));
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '已导出完整 Markdown 到剪贴板（${markdown.length} 字）',
            kind: XToastKind.success,
          );
    } catch (_) {
      if (!mounted) return;
      ref.read(xToastProvider.notifier).show(
            '导出 Markdown 失败，请稍后重试',
            kind: XToastKind.error,
          );
    }
  }

  void _updatePost(String sourcePostId, PostItem nextPost) {
    final detail = _detail;
    if (detail == null) return;
    final updated = detail.posts
        .map((p) => p.sourcePostId == sourcePostId ? nextPost : p)
        .toList(growable: false);
    setState(() => _detail = detail.copyWith(posts: updated));
  }

  Future<void> _handlePostReaction(
    PostItem post,
    bool support, {
    bool allowDirectOnlyOnMismatch = false,
  }) async {
    final pid = post.numericPostId ?? 0;
    if (pid <= 0) return;

    final session = ref.read(authSessionProvider);
    final coordinator = ref.read(reactionCoordinatorProvider);
    final current = ReactionSnapshot(
      reaction: post.userReaction,
      supportCount: post.supportCount,
      opposeCount: post.opposeCount,
    );

    final result = await coordinator.toggleReaction(
      threadId: widget.threadId,
      postId: pid,
      support: support,
      current: current,
      fuckuestcUserId: session.bootstrap?.user.id,
      boundBbsUid: session.boundBbsUid,
      bindingId: session.bbsBinding?.id,
      boundBbsUsername: session.boundBbsUsername,
      allowDirectOnlyOnMismatch: allowDirectOnlyOnMismatch,
      allowServerFallback: session.hasServerHepanFallback,
      onOptimistic: (opt) {
        if (!mounted) return;
        _updatePost(
          post.sourcePostId,
          post.copyWith(
            userReaction: opt.reaction,
            clearUserReaction: opt.reaction == null,
            supportCount: opt.supportCount,
            opposeCount: opt.opposeCount,
          ),
        );
      },
      onRollback: (restored) {
        if (!mounted) return;
        _updatePost(
          post.sourcePostId,
          post.copyWith(
            userReaction: restored.reaction,
            clearUserReaction: restored.reaction == null,
            supportCount: restored.supportCount,
            opposeCount: restored.opposeCount,
          ),
        );
      },
    );

    if (!mounted) return;

    switch (result.kind) {
      case ReactionActionKind.succeeded:
        _updatePost(
          post.sourcePostId,
          post.copyWith(
            userReaction: result.snapshot.reaction,
            clearUserReaction: result.snapshot.reaction == null,
            supportCount: result.snapshot.supportCount,
            opposeCount: result.snapshot.opposeCount,
          ),
        );
      case ReactionActionKind.needsHepanLogin:
        ref.read(xToastProvider.notifier).show(
              result.message ?? '请先连接清水河畔账号',
              kind: XToastKind.warning,
              actionLabel: '去连接',
              onAction: () => context.push('/hepan-connect'),
            );
      case ReactionActionKind.accountMismatch:
        final match = result.accountMatch;
        if (match != null) {
          final hasMatchCloud =
              session.bbsBindings.any((b) => b.bbsUid == match.directUid);
          final choice = await showAccountMismatchDialog(
            context,
            match: match,
            canSwitchBoundToDirect: hasMatchCloud,
          );
          if (!mounted) return;
          if (choice == MismatchResolution.switchBoundAccount &&
              hasMatchCloud) {
            await ref
                .read(authSessionProvider.notifier)
                .switchActiveHepanAccount(bbsUid: match.directUid);
            if (!mounted) return;
            await _handlePostReaction(post, support);
          } else if (choice == MismatchResolution.reloginBoundAccount) {
            await context.push('/hepan-connect');
          } else if (choice == MismatchResolution.directOnlyWithoutSync) {
            await _handlePostReaction(
              post,
              support,
              allowDirectOnlyOnMismatch: true,
            );
          }
        }
      case ReactionActionKind.locked:
      case ReactionActionKind.failed:
        ref.read(xToastProvider.notifier).show(
              result.message ?? '评价操作失败',
              kind: XToastKind.error,
            );
    }
  }

  Future<void> _toggleThreadBookmark() async {
    final detail = _detail;
    if (detail == null) return;
    final nextVal = !detail.thread.bookmarked;
    setState(() {
      _detail = detail.copyWith(
        thread: detail.thread.copyWith(bookmarked: nextVal),
      );
    });
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            nextVal ? '已收藏帖子（演示）' : '已取消收藏（演示）',
          );
      return;
    }
    try {
      final serverVal = await ref
          .read(fuckUestcClientProvider)
          .toggleBookmark(threadId: widget.threadId);
      if (mounted && _detail != null) {
        setState(() {
          _detail = _detail!.copyWith(
            thread: _detail!.thread.copyWith(bookmarked: serverVal),
          );
        });
      }
    } catch (_) {
      if (mounted && _detail != null) {
        // P2-05: Roll back only the bookmarked flag on the latest detail
        // instead of overwriting newer pages/reactions with a stale snapshot.
        setState(() {
          _detail = _detail!.copyWith(
            thread: _detail!.thread.copyWith(bookmarked: !nextVal),
          );
        });
        ref.read(xToastProvider.notifier).show(
              '收藏操作失败',
              kind: XToastKind.error,
            );
      }
    }
  }

  Future<void> _togglePostBookmark(PostItem post) async {
    final nextVal = !post.bookmarked;
    _updatePost(post.sourcePostId, post.copyWith(bookmarked: nextVal));
    if (ref.read(authSessionProvider).isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            nextVal ? '已收藏楼层 #${post.sequenceNo}' : '已取消楼层收藏',
          );
      return;
    }
    try {
      final serverVal = await ref
          .read(fuckUestcClientProvider)
          .toggleBookmark(
            threadId: widget.threadId,
            sourcePostId: post.sourcePostId,
          );
      if (mounted) {
        _updatePost(post.sourcePostId, post.copyWith(bookmarked: serverVal));
      }
    } catch (_) {
      if (mounted) {
        _updatePost(post.sourcePostId, post);
      }
    }
  }

  void _quoteFloor(PostItem post) {
    _expandComposer(quoteTarget: post);
  }

  Future<void> _submitReply({bool allowDirectOnlyOnMismatch = false}) async {
    final submittedRaw = _replyController.text;
    final text = submittedRaw.trim();
    if (text.isEmpty || _sendingReply) return;
    final detail = _detail;
    if (detail == null) return;

    final session = ref.read(authSessionProvider);
    if (session.isDemoMode) {
      ref.read(xToastProvider.notifier).show(
            '离线演示模式不支持真实发帖回复，请登录后操作',
            kind: XToastKind.warning,
          );
      return;
    }
    final hasDirect =
        session.hepanSession != null && session.hepanSession!.isValid;
    final hasServerFallback = session.hasServerHepanFallback;
    final allowCloudFallback = hasServerFallback &&
        !allowDirectOnlyOnMismatch &&
        session.accountMatch?.isMismatch != true;
    if (!hasDirect && !allowCloudFallback) {
      ref.read(xToastProvider.notifier).show(
            '请先连接清水河畔账号再发布回复',
            kind: XToastKind.warning,
            actionLabel: '去连接',
            onAction: () => context.push('/hepan-connect'),
          );
      return;
    }

    // P0-1 / P1-3: Enforce the exact same Hepan account mismatch guard on
    // replies as reactions so mismatched local sessions never silently post
    // under the wrong public Hepan identity.
    if (hasDirect && !allowDirectOnlyOnMismatch) {
      final match = session.accountMatch;
      if (match != null && match.isMismatch) {
        final hasMatchCloud =
            session.bbsBindings.any((b) => b.bbsUid == match.directUid);
        final choice = await showAccountMismatchDialog(
          context,
          match: match,
          canSwitchBoundToDirect: hasMatchCloud,
        );
        if (!mounted) return;
        if (choice == MismatchResolution.switchBoundAccount && hasMatchCloud) {
          await ref
              .read(authSessionProvider.notifier)
              .switchActiveHepanAccount(bbsUid: match.directUid);
          if (!mounted) return;
          await _submitReply();
        } else if (choice == MismatchResolution.reloginBoundAccount) {
          await context.push('/hepan-connect');
        } else if (choice == MismatchResolution.directOnlyWithoutSync) {
          await _submitReply(allowDirectOnlyOnMismatch: true);
        }
        return;
      }
    }

    final reqSeq = _loadSeq;
    final reqFilter = _filter;
    final reqPage = _page;
    final submittedAnon = _isAnonymous;
    final quoted = _replyTarget;
    final allowAnon = detail.thread.allowAnonymous ||
        detail.thread.forumId == AppConfig.secretGardenForumId;
    final idempotencyKey =
        'app-${DateTime.now().toUtc().millisecondsSinceEpoch}-${widget.threadId}';

    setState(() => _sendingReply = true);

    try {
      int? createdPid;
      int? createdPos;
      var usedDirect = hasDirect;
      if (hasDirect) {
        try {
          final result = await ref.read(hepanDirectClientProvider).postReply(
                threadId: widget.threadId,
                message: text,
                replyToPostId: quoted?.numericPostId,
                isAnonymous: allowAnon && submittedAnon,
              );
          createdPid = result.postId;
          createdPos = result.position;
        } on HepanSessionExpiredException {
          // P0-01: Never fall back to a different cloud-bound account when the
          // user explicitly selected direct-only or local/cloud accounts differ.
          if (allowCloudFallback) {
            usedDirect = false;
            final resp =
                await ref.read(fuckUestcClientProvider).postReplyViaServer(
                      threadId: widget.threadId,
                      message: text,
                      replyToPostId: quoted?.numericPostId,
                      isAnonymous: allowAnon && submittedAnon,
                      idempotencyKey: idempotencyKey,
                      bindingId: session.bbsBinding?.id,
                    );
            createdPid = jsonInt(resp['post_id'] ?? resp['pid']);
            createdPos = jsonInt(resp['position'] ?? resp['sequence_no']);
          } else {
            rethrow;
          }
        }
      } else {
        final resp = await ref.read(fuckUestcClientProvider).postReplyViaServer(
              threadId: widget.threadId,
              message: text,
              replyToPostId: quoted?.numericPostId,
              isAnonymous: allowAnon && submittedAnon,
              idempotencyKey: idempotencyKey,
              bindingId: session.bbsBinding?.id,
            );
        createdPid = jsonInt(resp['post_id'] ?? resp['pid']);
        createdPos = jsonInt(resp['position'] ?? resp['sequence_no']);
      }
      if (!mounted) return;

      final currentDetail = _detail;
      final isOnLastPage =
          currentDetail != null && currentDetail.page >= currentDetail.totalPages;
      final canAppendInline = currentDetail != null &&
          isOnLastPage &&
          _loadSeq == reqSeq &&
          _filter == reqFilter &&
          _page == reqPage &&
          _filter.isDefault;

      final nextSeq = createdPos ??
          (((currentDetail ?? detail)
                  .posts
                  .map((p) => p.sequenceNo)
                  .fold<int>(1, (a, b) => a > b ? a : b)) +
              1);
      final authorName = (allowAnon && submittedAnon)
          ? '匿名'
          : (usedDirect
              ? session.hepanSession!.bbsUsername
              : session.boundBbsUsername);
      final authorUid = (allowAnon && submittedAnon)
          ? null
          : (usedDirect ? session.hepanSession!.bbsUid : session.boundBbsUid);
      final livePost = PostItem(
        sourcePostId: createdPid != null
            ? '$createdPid'
            : 'pending_${DateTime.now().millisecondsSinceEpoch}',
        sequenceNo: nextSeq,
        author: authorName,
        authorId: authorUid,
        postedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        content: text,
        isAnonymous: allowAnon && submittedAnon,
        isLiveRealtime: true,
        replyTo: quoted != null
            ? ReplyToInfo(
                pid: quoted.sourcePostId,
                floor: quoted.sequenceNo,
                author: quoted.author,
                snippet: quoted.content.replaceAll('\n', ' ').trim(),
              )
            : null,
      );

      // P1-5: Only clear editor if user hasn't typed a new draft while awaiting.
      final clearedDraft = _replyController.text == submittedRaw;
      if (clearedDraft) {
        _replyController.clear();
      }
      _replyFocusNode.unfocus();
      FocusManager.instance.primaryFocus?.unfocus();
      setState(() {
        _sendingReply = false;
        if (clearedDraft) {
          _composerExpanded = false;
          _replyEmojiPanelOpen = false;
        }
        if (_replyTarget == quoted) {
          _replyTarget = null;
        }
        if (canAppendInline) {
          _detail = currentDetail.copyWith(
            thread: currentDetail.thread.copyWith(
              replyCount: currentDetail.thread.replyCount + 1,
            ),
            totalPosts: currentDetail.totalPosts + 1,
            posts: <PostItem>[...currentDetail.posts, livePost],
          );
        } else if (currentDetail != null) {
          _detail = currentDetail.copyWith(
            thread: currentDetail.thread.copyWith(
              replyCount: currentDetail.thread.replyCount + 1,
            ),
            totalPosts: currentDetail.totalPosts + 1,
          );
        }
      });
      ref.read(hepanDirectClientProvider).invalidateLivePage(
            widget.threadId,
            reqPage,
          );
      ref.read(xToastProvider.notifier).show(
            usedDirect
                ? '回复已直发清水河畔 (#$nextSeq楼)'
                : '回复已通过云端河畔代发 (#$nextSeq楼)',
            kind: XToastKind.success,
          );
    } on HepanSessionExpiredException catch (err) {
      if (!mounted) return;
      setState(() => _sendingReply = false);
      await ref.read(authSessionProvider.notifier).refreshHepanSession();
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.warning,
            actionLabel: '重登',
            onAction: () => context.push('/hepan-connect'),
          );
    } on HepanDirectException catch (err) {
      if (!mounted) return;
      setState(() => _sendingReply = false);
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } on FuckUestcApiException catch (err) {
      if (!mounted) return;
      setState(() => _sendingReply = false);
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } catch (_) {
      if (!mounted) return;
      setState(() => _sendingReply = false);
      ref.read(xToastProvider.notifier).show(
            '发布回复失败，请稍后重试',
            kind: XToastKind.error,
          );
    }
  }
}
