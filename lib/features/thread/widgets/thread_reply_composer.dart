import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/core.dart';
import '../../../core/network/thread_parity_api.dart';
import '../../../shared/state/app_state.dart';
import '../../../shared/widgets/x_avatar.dart';
import 'thread_emoji_picker.dart';

/// Enhanced X Borderless Sticky Bottom Reply Bar featuring:
/// - Clean `1px` top divider ONLY (preserves `InputBorder.none`, `filled: false`)
/// - Clear send-channel badge (`本机直连` vs `云端河畔代发` vs `未绑定河畔`)
/// - Quick-format BBCode buttons (`加粗` / `引用` / `代码块` / `链接`)
/// - Collapsible Emoji Picker fetching B6 `GET /api/emojis` with built-in fallback
/// - Secret-forum anonymous toggle & `Ctrl+Enter` / `Cmd+Enter` submit
class ThreadReplyComposer extends ConsumerStatefulWidget {
  const ThreadReplyComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.userName,
    this.userUid,
    this.avatarUrl,
    this.replyTarget,
    required this.allowAnonymous,
    required this.isAnonymous,
    required this.sending,
    required this.hasDirectSession,
    required this.hasCloudRelay,
    this.expanded = false,
    required this.onExpand,
    required this.onCollapse,
    this.onEmojiPanelChanged,
    required this.onClearReplyTarget,
    required this.onToggleAnonymous,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String userName;
  final int? userUid;
  final String? avatarUrl;
  final PostItem? replyTarget;
  final bool allowAnonymous;
  final bool isAnonymous;
  final bool sending;
  final bool hasDirectSession;
  final bool hasCloudRelay;

  /// When `false` (default reading state), renders a slim single-line X pill
  /// with NO live [TextField] mounted so Android IME / focus restoration /
  /// Lightbox dismissal / closing search can NEVER spuriously pop open input.
  final bool expanded;
  final VoidCallback onExpand;
  final VoidCallback onCollapse;
  final ValueChanged<bool>? onEmojiPanelChanged;
  final VoidCallback onClearReplyTarget;
  final ValueChanged<bool> onToggleAnonymous;
  final VoidCallback onSubmit;

  @override
  ConsumerState<ThreadReplyComposer> createState() =>
      _ThreadReplyComposerState();
}

class _ThreadReplyComposerState extends ConsumerState<ThreadReplyComposer> {
  bool _showEmojiPanel = false;
  bool _loadingEmojis = false;
  String _selectedEmojiCategory = 'all';
  List<EmojiItem> _emojis = kDefaultFallbackEmojis;
  List<(String, String)> _emojiCategories = const <(String, String)>[];
  bool _loadedEmojis = false;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onReplyFocusChanged);
  }

  @override
  void didUpdateWidget(covariant ThreadReplyComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onReplyFocusChanged);
      widget.focusNode.addListener(_onReplyFocusChanged);
    }
    if (oldWidget.expanded && !widget.expanded && _showEmojiPanel) {
      _showEmojiPanel = false;
      widget.onEmojiPanelChanged?.call(false);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onReplyFocusChanged);
    super.dispose();
  }

  void _onReplyFocusChanged() {
    if (widget.focusNode.hasFocus && _showEmojiPanel) {
      setState(() => _showEmojiPanel = false);
      widget.onEmojiPanelChanged?.call(false);
    }
  }

  void _toggleEmojiPanel() {
    final next = !_showEmojiPanel;
    setState(() => _showEmojiPanel = next);
    widget.onEmojiPanelChanged?.call(next);
    if (next) {
      widget.focusNode.unfocus();
      if (!_loadedEmojis) {
        unawaited(_loadEmojis());
      }
    } else if (widget.expanded) {
      widget.focusNode.requestFocus();
    }
  }

  Future<void> _loadEmojis() async {
    _loadedEmojis = true;
    // Always prefer the built-in offline emoji pack (zero network, zero cache).
    await BundledEmojiRegistry.instance.ensureLoaded();
    final bundled = BundledEmojiRegistry.instance.entries;
    if (bundled.isNotEmpty) {
      if (!mounted) return;
      final items = <EmojiItem>[
        ...kDefaultFallbackEmojis.where((e) => e.isUnicode),
        for (final b in bundled)
          EmojiItem(
            key: b.key,
            kind: b.prefix,
            id: '${b.code}',
            code: b.token,
            label: b.categoryLabel,
            group: b.category.isEmpty ? b.prefix : b.category,
          ),
      ];
      setState(() {
        _emojis = items;
        _emojiCategories = BundledEmojiRegistry.instance.categories;
        _loadingEmojis = false;
      });
      return;
    }

    // Fallback to remote catalog ONLY when bundled assets are unavailable (e.g. headless tests).
    final session = ref.read(authSessionProvider);
    if (session.isDemoMode || !session.isAuthenticated) {
      return;
    }
    setState(() => _loadingEmojis = true);
    try {
      final fetched = await ref.read(fuckUestcClientProvider).fetchEmojis();
      if (!mounted) return;
      if (fetched.isNotEmpty) {
        final merged = <EmojiItem>[
          ...kDefaultFallbackEmojis.where((e) => e.isUnicode),
          ...fetched,
        ];
        setState(() {
          _emojis = merged;
          _loadingEmojis = false;
        });
      } else {
        setState(() => _loadingEmojis = false);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingEmojis = false);
    }
  }

  List<EmojiItem> get _filteredEmojis {
    if (_selectedEmojiCategory == 'all') return _emojis;
    if (_selectedEmojiCategory == 'unicode') {
      return _emojis.where((e) => e.isUnicode).toList(growable: false);
    }
    return _emojis
        .where((e) => !e.isUnicode && e.group == _selectedEmojiCategory)
        .toList(growable: false);
  }

  void _insertText(String prefix, [String suffix = '']) {
    final ctrl = widget.controller;
    final text = ctrl.text;
    final sel = ctrl.selection;
    final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
    final end = sel.isValid ? sel.end.clamp(0, text.length) : text.length;
    final selected = text.substring(start, end);
    final replacement = '$prefix$selected$suffix';
    final nextText = text.replaceRange(start, end, replacement);
    final cursorOffset = selected.isEmpty
        ? start + prefix.length
        : start + replacement.length;
    ctrl.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: cursorOffset),
    );
    if (widget.expanded && !_showEmojiPanel) {
      widget.focusNode.requestFocus();
    }
  }

  Widget _buildChannelBadge(
    BuildContext context, {
    required Color channelColor,
    required IconData channelIcon,
    required String channelLabel,
  }) {
    return InkWell(
      key: const Key('x_reply_channel_badge'),
      borderRadius: BorderRadius.circular(999),
      onTap: (!widget.hasDirectSession && !widget.hasCloudRelay)
          ? () => context.push('/hepan-connect')
          : null,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: 8,
          vertical: 3,
        ),
        decoration: BoxDecoration(
          color: channelColor.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(channelIcon, size: 12.5, color: channelColor),
            const SizedBox(width: 4),
            Text(
              channelLabel,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: channelColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    final config = ref.watch(appConfigProvider);

    final (Color channelColor, IconData channelIcon, String channelLabel) =
        widget.hasDirectSession
            ? (palette.statusConnected, Icons.bolt_rounded, '本机直连')
            : widget.hasCloudRelay
                ? (palette.accent, Icons.cloud_done_outlined, '云端河畔代发')
                : (palette.statusWarning, Icons.link_off_rounded, '未绑定河畔');

    final channelBadge = _buildChannelBadge(
      context,
      channelColor: channelColor,
      channelIcon: channelIcon,
      channelLabel: channelLabel,
    );

    // Collapsed reading-mode X pill: zero mounted TextField -> immune to
    // spurious Android IME popups, focus restoration, and thumb scroll touches.
    if (!widget.expanded) {
      return Container(
        key: const Key('x_borderless_reply_bar'),
        decoration: BoxDecoration(
          color: palette.surface,
          border: Border(top: BorderSide(color: palette.divider)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 7, 12, 7),
            child: Row(
              children: <Widget>[
                XAvatar(
                  name: widget.userName,
                  authorId: widget.userUid,
                  avatarUrl: widget.avatarUrl,
                  size: 28,
                  isAnonymous: widget.allowAnonymous && widget.isAnonymous,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: widget.controller,
                    builder: (context, value, _) {
                      final draft = value.text.trim();
                      final hasDraft = draft.isNotEmpty;
                      final targetPrefix = widget.replyTarget != null
                          ? '回复 @${widget.replyTarget!.author} · '
                          : '';
                      final pillLabel = hasDraft
                          ? '$targetPrefix草稿：$draft'
                          : (widget.replyTarget != null
                              ? '回复 @${widget.replyTarget!.author} (#${widget.replyTarget!.sequenceNo}楼)'
                              : '发布你的回复');
                      return MouseRegion(
                        cursor: SystemMouseCursors.text,
                        child: GestureDetector(
                          key: const Key('x_reply_collapsed_trigger'),
                          behavior: HitTestBehavior.opaque,
                          onTap: widget.onExpand,
                          child: Container(
                            height: 36,
                            alignment: Alignment.centerLeft,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              color: palette.surfaceElevated,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: hasDraft
                                    ? palette.accent.withValues(alpha: 0.45)
                                    : palette.divider,
                              ),
                            ),
                            child: Text(
                              pillLabel,
                              style: TextStyle(
                                fontSize: 14,
                                color: hasDraft
                                    ? palette.inkPrimary
                                    : palette.inkSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                channelBadge,
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      key: const Key('x_borderless_reply_bar'),
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(top: BorderSide(color: palette.divider)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 7, 12, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // Quote pill + Anonymous toggle
              AnimatedSize(
                duration: xMotionDuration(context, kFastDuration),
                curve: kEaseOut,
                alignment: Alignment.topLeft,
                child: (widget.replyTarget != null || widget.allowAnonymous)
                    ? Padding(
                        padding: const EdgeInsets.only(left: 42, bottom: 6),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            if (widget.replyTarget != null)
                              Container(
                                key: const Key('x_reply_quote_pill'),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.accentSoft,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Text(
                                      '回复 @${widget.replyTarget!.author} · #${widget.replyTarget!.sequenceNo}楼',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: palette.accent,
                                        fontFeatures: XTheme.tabularFigures,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    GestureDetector(
                                      onTap: widget.onClearReplyTarget,
                                      child: Icon(
                                        Icons.close_rounded,
                                        size: 14,
                                        color: palette.accent,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (widget.allowAnonymous)
                              FilterChip(
                                label: const Text('匿名发布'),
                                selected: widget.isAnonymous,
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                labelStyle: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: widget.isAnonymous
                                      ? palette.accent
                                      : palette.inkSecondary,
                                ),
                                selectedColor: palette.accentSoft,
                                onSelected: widget.onToggleAnonymous,
                              ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),

              // Main borderless compose row
              CallbackShortcuts(
                bindings: <ShortcutActivator, VoidCallback>{
                  const SingleActivator(
                    LogicalKeyboardKey.enter,
                    control: true,
                  ): widget.onSubmit,
                  const SingleActivator(
                    LogicalKeyboardKey.enter,
                    meta: true,
                  ): widget.onSubmit,
                },
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: XAvatar(
                        name: widget.userName,
                        authorId: widget.userUid,
                        avatarUrl: widget.avatarUrl,
                        size: 32,
                        isAnonymous:
                            widget.allowAnonymous && widget.isAnonymous,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        key: const Key('x_borderless_reply_field'),
                        controller: widget.controller,
                        focusNode: widget.focusNode,
                        minLines: 1,
                        maxLines: 5,
                        textInputAction: TextInputAction.newline,
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.4,
                          color: palette.inkPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: '发布你的回复',
                          hintStyle: TextStyle(
                            fontSize: 15,
                            color: palette.inkSecondary,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          errorBorder: InputBorder.none,
                          focusedErrorBorder: InputBorder.none,
                          filled: false,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 2,
                            vertical: 8,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: widget.controller,
                      builder: (context, value, _) {
                        final canSend =
                            value.text.trim().isNotEmpty && !widget.sending;
                        return FilledButton(
                          key: const Key('x_reply_submit_button'),
                          onPressed: canSend ? widget.onSubmit : null,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 8,
                            ),
                            minimumSize: const Size(64, 34),
                          ),
                          child: widget.sending
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: palette.onAccent,
                                  ),
                                )
                              : const Text('回复'),
                        );
                      },
                    ),
                  ],
                ),
              ),

              // Compact formatting toolbar + send-channel badge
              // Aligned cleanly below avatar with 8px breathing room so mobile
              // cursor selection handles never obscure the emoji toggle button.
              Padding(
                padding: const EdgeInsets.only(left: 2, top: 8),
                child: Row(
                  children: <Widget>[
                    _FormatIconBtn(
                      key: const Key('x_reply_emoji_toggle'),
                      icon: _showEmojiPanel
                          ? Icons.keyboard_outlined
                          : Icons.sentiment_satisfied_alt_outlined,
                      tooltip: '表情',
                      active: _showEmojiPanel,
                      onTap: _toggleEmojiPanel,
                    ),
                    _FormatIconBtn(
                      icon: Icons.format_bold_rounded,
                      tooltip: '加粗',
                      onTap: () => _insertText('[b]', '[/b]'),
                    ),
                    _FormatIconBtn(
                      icon: Icons.format_quote_rounded,
                      tooltip: '引用',
                      onTap: () => _insertText('[quote]', '[/quote]'),
                    ),
                    _FormatIconBtn(
                      icon: Icons.code_rounded,
                      tooltip: '代码块',
                      onTap: () => _insertText('[code]\n', '\n[/code]'),
                    ),
                    _FormatIconBtn(
                      icon: Icons.link_rounded,
                      tooltip: '插入链接',
                      onTap: () => _insertText('[url=https://]', '[/url]'),
                    ),
                    _FormatIconBtn(
                      key: const Key('x_reply_collapse_btn'),
                      icon: Icons.keyboard_hide_outlined,
                      tooltip: '收起回复栏',
                      onTap: widget.onCollapse,
                    ),
                    const Spacer(),
                    channelBadge,
                  ],
                ),
              ),

              // Collapsible Emoji Picker Panel
              AnimatedSize(
                duration: xMotionDuration(context, kFastDuration),
                curve: kEaseOut,
                alignment: Alignment.topCenter,
                child: _showEmojiPanel
                    ? ThreadEmojiPickerPanel(
                        config: config,
                        loading: _loadingEmojis,
                        emojis: _filteredEmojis,
                        categories: _emojiCategories,
                        selectedCategory: _selectedEmojiCategory,
                        onSelectCategory: (cat) =>
                            setState(() => _selectedEmojiCategory = cat),
                        onSelectEmoji: (emoji) => _insertText(emoji.code),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FormatIconBtn extends StatelessWidget {
  const _FormatIconBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    this.active = false,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Icon(
            icon,
            size: 18,
            color: active ? palette.accent : palette.inkSecondary,
          ),
        ),
      ),
    );
  }
}
