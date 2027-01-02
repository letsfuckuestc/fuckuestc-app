import 'package:flutter/material.dart';

import '../../../core/core.dart';
import '../../../shared/widgets/x_avatar.dart';

/// Built-in emoji fallback catalog when offline or before `GET /api/emojis` responds.
const List<EmojiItem> kDefaultFallbackEmojis = <EmojiItem>[
  EmojiItem(key: 'u-joy', kind: 'unicode', id: '😂', code: '😂', label: '笑哭'),
  EmojiItem(key: 'u-sweat', kind: 'unicode', id: '😅', code: '😅', label: '流汗'),
  EmojiItem(key: 'u-thumbs', kind: 'unicode', id: '👍', code: '👍', label: '赞'),
  EmojiItem(key: 'u-fire', kind: 'unicode', id: '🔥', code: '🔥', label: '火'),
  EmojiItem(key: 'u-heart', kind: 'unicode', id: '❤️', code: '❤️', label: '爱心'),
  EmojiItem(key: 'u-think', kind: 'unicode', id: '🤔', code: '🤔', label: '思考'),
  EmojiItem(key: 'u-sob', kind: 'unicode', id: '😭', code: '😭', label: '大哭'),
  EmojiItem(key: 'u-tada', kind: 'unicode', id: '🎉', code: '🎉', label: '庆祝'),
  EmojiItem(key: 'u-eyes', kind: 'unicode', id: '👀', code: '👀', label: '围观'),
  EmojiItem(key: 'u-pray', kind: 'unicode', id: '🙏', code: '🙏', label: '感谢'),
  EmojiItem(key: 'u-cool', kind: 'unicode', id: '😎', code: '😎', label: '墨镜'),
  EmojiItem(key: 'u-handshake', kind: 'unicode', id: '🤝', code: '🤝', label: '赞同'),
  EmojiItem(key: 'a-1', kind: 'a', id: '1', code: '[a:1]', label: '阿鲁1', group: '阿鲁经典'),
  EmojiItem(key: 'a-2', kind: 'a', id: '2', code: '[a:2]', label: '阿鲁2', group: '阿鲁经典'),
  EmojiItem(key: 'a-3', kind: 'a', id: '3', code: '[a:3]', label: '阿鲁3', group: '阿鲁经典'),
  EmojiItem(key: 'a-5', kind: 'a', id: '5', code: '[a:5]', label: '阿鲁5', group: '阿鲁经典'),
  EmojiItem(key: 'a-8', kind: 'a', id: '8', code: '[a:8]', label: '阿鲁8', group: '阿鲁经典'),
  EmojiItem(key: 'a-12', kind: 'a', id: '12', code: '[a:12]', label: '阿鲁12', group: '阿鲁经典'),
  EmojiItem(key: 'a-15', kind: 'a', id: '15', code: '[a:15]', label: '阿鲁15', group: '阿鲁经典'),
  EmojiItem(key: 'a-20', kind: 'a', id: '20', code: '[a:20]', label: '阿鲁20', group: '阿鲁经典'),
  EmojiItem(key: 's-1', kind: 's', id: '1', code: '[s:1]', label: '河畔1', group: '新版表情'),
  EmojiItem(key: 's-2', kind: 's', id: '2', code: '[s:2]', label: '河畔2', group: '新版表情'),
  EmojiItem(key: 's-3', kind: 's', id: '3', code: '[s:3]', label: '河畔3', group: '新版表情'),
  EmojiItem(key: 's-5', kind: 's', id: '5', code: '[s:5]', label: '河畔5', group: '新版表情'),
  EmojiItem(key: 's-8', kind: 's', id: '8', code: '[s:8]', label: '河畔8', group: '新版表情'),
  EmojiItem(key: 's-10', kind: 's', id: '10', code: '[s:10]', label: '河畔10', group: '新版表情'),
];

/// Collapsible offline-first emoji grid panel used by `ThreadReplyComposer`.
class ThreadEmojiPickerPanel extends StatelessWidget {
  const ThreadEmojiPickerPanel({
    super.key,
    required this.config,
    required this.loading,
    required this.emojis,
    required this.categories,
    required this.selectedCategory,
    required this.onSelectCategory,
    required this.onSelectEmoji,
  });

  final AppConfig config;
  final bool loading;
  final List<EmojiItem> emojis;
  final List<(String, String)> categories;
  final String selectedCategory;
  final ValueChanged<String> onSelectCategory;
  final ValueChanged<EmojiItem> onSelectEmoji;

  @override
  Widget build(BuildContext context) {
    final palette = context.xPalette;
    return Container(
      key: const Key('x_reply_emoji_panel'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(8),
      constraints: const BoxConstraints(maxHeight: 210),
      decoration: BoxDecoration(
        color: palette.surfaceElevated,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.divider),
      ),
      child: loading && emojis.isEmpty
          ? const Center(
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (categories.isNotEmpty) ...<Widget>[
                  SizedBox(
                    height: 30,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: <Widget>[
                        for (final cat in <(String, String)>[
                          ('all', '全部'),
                          ('unicode', '常用'),
                          ...categories,
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(
                                cat.$2,
                                style: const TextStyle(fontSize: 11.5),
                              ),
                              selected: selectedCategory == cat.$1,
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => onSelectCategory(cat.$1),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
                Flexible(
                  child: GridView.builder(
                    shrinkWrap: true,
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 44,
                      mainAxisSpacing: 4,
                      crossAxisSpacing: 4,
                    ),
                    itemCount: emojis.length,
                    itemBuilder: (context, index) {
                      final emoji = emojis[index];
                      final bundledAsset = emoji.isUnicode
                          ? null
                          : BundledEmojiRegistry.instance.assetPathFor(
                              emoji.kind,
                              emoji.id,
                            );
                      return Tooltip(
                        message: '${emoji.label} ${emoji.code}',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => onSelectEmoji(emoji),
                          child: Center(
                            child: emoji.isUnicode
                                ? Text(
                                    emoji.code,
                                    style: const TextStyle(fontSize: 20),
                                  )
                                : (bundledAsset != null
                                    ? Image.asset(
                                        bundledAsset,
                                        width: 28,
                                        height: 28,
                                        fit: BoxFit.contain,
                                      )
                                    : XNetworkImage(
                                        url: emoji.url ??
                                            config.emojiUrl(
                                              emoji.kind,
                                              emoji.id,
                                            ),
                                        width: 26,
                                        height: 26,
                                        fit: BoxFit.contain,
                                        errorWidget: Text(
                                          emoji.code,
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: palette.inkSecondary,
                                          ),
                                          overflow: TextOverflow.clip,
                                        ),
                                      )),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
    );
  }
}
