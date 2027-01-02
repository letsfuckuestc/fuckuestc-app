part of 'bookmarks_screen.dart';

mixin _BookmarksPaneActionsMixin on _BookmarksListPaneStateBase {
  Future<void> _manageTagsDialog() async {
    if (_tags.isEmpty) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('管理收藏标签'),
        content: SizedBox(
          width: 340,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (final t in _tags)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('#${t.name}'),
                    subtitle: Text('${t.count} 条收藏'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        IconButton(
                          tooltip: '重命名',
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            await _renameTag(t.name);
                          },
                        ),
                        IconButton(
                          tooltip: '删除标签',
                          icon: const Icon(Icons.delete_outline_rounded, size: 18),
                          onPressed: () async {
                            Navigator.of(ctx).pop();
                            await _deleteTag(t.name);
                          },
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _renameTag(String oldName) async {
    final ctrl = TextEditingController(text: oldName);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('重命名标签 #$oldName'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: '新标签名'),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    final nextName = ctrl.text.trim();
    ctrl.dispose();
    if (confirmed != true || nextName.isEmpty || nextName == oldName) return;
    if (ref.read(authSessionProvider).isDemoMode) return;
    try {
      await ref.read(fuckUestcClientProvider).manageBookmarkTag(
            action: 'rename',
            name: oldName,
            newName: nextName,
          );
      if (_activeTag == oldName) _activeTag = nextName;
      await _load(reset: true);
      ref.read(xToastProvider.notifier).show(
            '标签已重命名为 #$nextName',
            kind: XToastKind.success,
          );
    } catch (_) {
      ref.read(xToastProvider.notifier).show(
            '重命名标签失败',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _deleteTag(String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除标签 #$name？'),
        content: const Text('仅从所有收藏中移除该标签，不会删除收藏本身。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (ref.read(authSessionProvider).isDemoMode) return;
    try {
      await ref.read(fuckUestcClientProvider).manageBookmarkTag(
            action: 'delete',
            name: name,
          );
      if (_activeTag == name) _activeTag = null;
      await _load(reset: true);
      ref.read(xToastProvider.notifier).show(
            '已删除标签 #$name',
            kind: XToastKind.success,
          );
    } catch (_) {
      ref.read(xToastProvider.notifier).show(
            '删除标签失败',
            kind: XToastKind.error,
          );
    }
  }

  List<({int threadId, String? sourcePostId})> _selectedTargets() {
    final out = <({int threadId, String? sourcePostId})>[];
    for (final bm in _items) {
      if (_selectedKeys.contains(_itemKey(bm))) {
        out.add((threadId: bm.threadId, sourcePostId: bm.sourcePostId));
      }
    }
    return out;
  }

  Future<void> _runBulkAction(String action) async {
    final targets = _selectedTargets();
    if (targets.isEmpty) return;

    List<String>? tags;
    if (action == 'add_tags') {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('为 ${targets.length} 条收藏批量打标'),
          content: TextField(
            controller: ctrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: '输入标签（逗号分隔）',
              hintText: '例如：精华, 归档',
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('应用'),
            ),
          ],
        ),
      );
      final parsed = ctrl.text
          .split(RegExp(r'[,，]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
      ctrl.dispose();
      if (ok != true || parsed.isEmpty) return;
      tags = parsed;
    } else if (action == 'delete') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('删除已选 ${targets.length} 条收藏？'),
          content: const Text('批量删除后将从收藏夹移除所选条目。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('确认删除'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }

    if (ref.read(authSessionProvider).isDemoMode) {
      setState(() {
        if (action == 'delete') {
          _items = _items
              .where((e) => !_selectedKeys.contains(_itemKey(e)))
              .toList(growable: false);
        } else if (action == 'pin') {
          _items = _items
              .map(
                (e) => _selectedKeys.contains(_itemKey(e))
                    ? e.copyWith(pinned: true)
                    : e,
              )
              .toList(growable: false);
        } else if (action == 'add_tags' && tags != null) {
          _items = _items
              .map(
                (e) => _selectedKeys.contains(_itemKey(e))
                    ? e.copyWith(
                        tags: <String>{...e.tags, ...tags!}.toList(),
                      )
                    : e,
              )
              .toList(growable: false);
        }
        _selectedKeys.clear();
        _batchMode = false;
      });
      ref
          .read(xToastProvider.notifier)
          .show('批量操作已完成', kind: XToastKind.success);
      return;
    }

    try {
      await ref.read(fuckUestcClientProvider).bulkUpdateBookmarks(
            action: action,
            items: targets,
            tags: tags,
          );
      if (!mounted) return;
      setState(() {
        _selectedKeys.clear();
        _batchMode = false;
      });
      await _load(reset: true);
      ref
          .read(xToastProvider.notifier)
          .show('已批量处理 ${targets.length} 条收藏', kind: XToastKind.success);
    } on FuckUestcApiException catch (err) {
      ref.read(xToastProvider.notifier).show(
            err.message,
            kind: XToastKind.error,
          );
    } catch (_) {
      ref.read(xToastProvider.notifier).show(
            '批量操作失败',
            kind: XToastKind.error,
          );
    }
  }

  Future<void> _exportBookmarks(String format) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      late final String text;
      final ext = format == 'json' ? 'json' : 'md';
      if (ref.read(authSessionProvider).isDemoMode) {
        text = format == 'json'
            ? const JsonEncoder.withIndent('  ')
                .convert(_items.map((e) => e.toJson()).toList())
            : _items
                .map((e) => '- [${e.subject}](/thread/${e.threadId}) ${e.note}')
                .join('\n');
      } else {
        final bytes = await ref
            .read(fuckUestcClientProvider)
            .exportBookmarksBytes(
              format: format,
              type: _type,
              sort: _sort,
              tag: _activeTag,
              query: _searchController.text.trim().isEmpty
                  ? null
                  : _searchController.text.trim(),
              pinned: _pinnedOnly ? true : null,
            );
        text = utf8.decode(bytes, allowMalformed: true);
      }

      String? savedPath;
      if (!kIsWeb && Platform.environment['FLUTTER_TEST'] != 'true') {
        try {
          final dir = await getApplicationDocumentsDirectory();
          final exportDir = Directory(p.join(dir.path, 'Qingshuihepan'));
          await exportDir.create(recursive: true);
          final stamp = DateTime.now().millisecondsSinceEpoch;
          final outFile = File(
            p.join(exportDir.path, 'bookmarks_$stamp.$ext'),
          );
          await outFile.writeAsString(text, flush: true);
          savedPath = outFile.path;
        } catch (_) {
          // Clipboard fallback still succeeds below.
        }
      }
      var copiedToClipboard = false;
      if (text.length <= 500000) {
        try {
          await Clipboard.setData(ClipboardData(text: text));
          copiedToClipboard = true;
        } catch (_) {
          copiedToClipboard = false;
        }
      }
      if (!mounted) return;
      final label = format == 'json' ? 'JSON' : 'Markdown';
      if (savedPath == null && !copiedToClipboard) {
        ref.read(xToastProvider.notifier).show(
              text.length > 500000
                  ? '导出内容过大无法复制剪贴板，且本地文件写入失败'
                  : '导出 $label 失败：无法保存文件或写入剪贴板',
              kind: XToastKind.error,
            );
      } else if (savedPath != null && copiedToClipboard) {
        ref.read(xToastProvider.notifier).show(
              '已导出 $label 并复制剪贴板（${p.basename(savedPath)}）',
              kind: XToastKind.success,
            );
      } else if (savedPath != null) {
        ref.read(xToastProvider.notifier).show(
              '已导出 $label 到本地文件（${p.basename(savedPath)}）',
              kind: XToastKind.success,
            );
      } else {
        ref.read(xToastProvider.notifier).show(
              '已导出 $label 到剪贴板',
              kind: XToastKind.success,
            );
      }
    } on FuckUestcApiException catch (err) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              err.message,
              kind: XToastKind.error,
            );
      }
    } catch (_) {
      if (mounted) {
        ref.read(xToastProvider.notifier).show(
              '导出收藏失败',
              kind: XToastKind.error,
            );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }
}
