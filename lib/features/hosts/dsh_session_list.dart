import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../ui/deeplink_ui.dart';
import 'dsh_client.dart';

/// 会话列表（手机是整页、平板是侧栏）。
///
/// 版式照 dsh-Go 的抽屉：44 高的行、分组 eyebrow、一行最多一个行尾标记。
/// 不在这里创建会话 —— 「新对话」只是切换到空态会话页，发出去才建会话。
class DshSessionList extends StatefulWidget {
  const DshSessionList({
    super.key,
    required this.transport,
    required this.sessions,
    required this.selectedId,
    required this.onOpen,
    required this.onNew,
    required this.onRefresh,
    required this.onAction,
    required this.onMenu,
    required this.onReconnect,
    this.onCollapse,
    this.busy = false,
    this.reconnecting = false,
    this.retry = 0,
    this.error,
  });

  final String transport;
  final List<DshSession> sessions;
  final String? selectedId;
  final ValueChanged<DshSession> onOpen;
  final VoidCallback onNew;
  final Future<void> Function() onRefresh;
  final Future<void> Function(String action, DshSession session) onAction;
  final VoidCallback onMenu;
  final VoidCallback onReconnect;

  /// 宽屏上把这条栏收起来；为空时不显示收起键（手机抽屉里不需要）。
  final VoidCallback? onCollapse;
  final bool busy;
  final bool reconnecting;
  final int retry;
  final String? error;

  @override
  State<DshSessionList> createState() => _DshSessionListState();
}

enum _Filter {
  all('全部'),
  running('运行中');

  const _Filter(this.label);
  final String label;
}

class _DshSessionListState extends State<DshSessionList> {
  final _search = TextEditingController();
  _Filter _filter = _Filter.all;
  bool _mutating = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<DshSession> get _visible {
    final query = _search.text.trim().toLowerCase();
    return [
      for (final session in widget.sessions)
        if (!session.isSubagent)
          if (query.isEmpty || session.title.toLowerCase().contains(query))
            if (_filter == _Filter.all || session.running) session,
    ];
  }

  Future<void> _rename(DshSession session) async {
    final controller = TextEditingController(text: session.title);
    final title = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('重命名会话'),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: Theme.of(context).textTheme.bodyLarge,
          decoration: const InputDecoration(hintText: '标题'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (title == null || title.isEmpty || title == session.title) return;
    await _run('rename:$title', session);
  }

  Future<void> _run(String action, DshSession session) async {
    if (_mutating) return;
    setState(() => _mutating = true);
    try {
      await widget.onAction(action, session);
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _menu(DshSession session) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              dense: true,
              title: Text(
                session.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            const Divider(height: 1),
            for (final (id, label, icon) in const [
              ('rename', '重命名', Icons.edit_outlined),
              ('fork', '派生会话', Icons.call_split),
              ('pin', '置顶', Icons.push_pin_outlined),
              ('unpin', '取消置顶', Icons.push_pin),
              ('archive', '归档', Icons.archive_outlined),
              ('unarchive', '取消归档', Icons.unarchive_outlined),
            ])
              ListTile(
                leading: Icon(icon, size: 20),
                title: Text(label),
                onTap: () => Navigator.of(sheet).pop(id),
              ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'rename') {
      await _rename(session);
    } else {
      await _run(action, session);
    }
  }

  /// 按最近活动时间分块；主机不返回时间时只显示一块、不带标题。
  List<(String, List<DshSession>)> _blocks(List<DshSession> sessions) {
    final dated = sessions.where((s) => s.updatedAt != null).toList()
      ..sort((a, b) => b.updatedAt!.compareTo(a.updatedAt!));
    final undated = sessions.where((s) => s.updatedAt == null).toList();
    if (dated.length < sessions.length && dated.isEmpty) {
      return [('', sessions)];
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final blocks = <(String, List<DshSession>)>[
      ('今天', []),
      ('昨天', []),
      ('近 7 天', []),
      ('更早', []),
    ];
    for (final session in dated) {
      final at = session.updatedAt!;
      final day = DateTime(at.year, at.month, at.day);
      final delta = today.difference(day).inDays;
      final index = delta <= 0
          ? 0
          : delta == 1
          ? 1
          : delta < 7
          ? 2
          : 3;
      blocks[index].$2.add(session);
    }
    return [
      for (final block in blocks)
        if (block.$2.isNotEmpty) block,
      if (undated.isNotEmpty) ('其他', undated),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sessions = _visible;
    final blocks = _blocks(sessions);
    final runningCount = widget.sessions
        .where((session) => session.running && !session.isSubagent)
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 4, 6, 0),
          child: Row(
            children: [
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '远程会话',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontSize: 15,
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Row(
                      children: [
                        if (widget.reconnecting)
                          const Padding(
                            padding: EdgeInsets.only(right: 5),
                            child: DlStatusDot(size: 6),
                          )
                        else if (widget.error != null)
                          Padding(
                            padding: const EdgeInsets.only(right: 5),
                            child: Icon(
                              Icons.error_outline,
                              size: 11,
                              color: scheme.error,
                            ),
                          ),
                        Flexible(
                          child: Text(
                            widget.reconnecting
                                ? '正在重连（${widget.retry}/5）'
                                : widget.error != null
                                ? '连接中断'
                                : widget.transport,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 11,
                              height: 1.25,
                              color: widget.error != null
                                  ? scheme.error
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              _RoundKey(
                tooltip: '刷新会话',
                icon: Icons.refresh,
                onTap: widget.busy || widget.reconnecting
                    ? null
                    : () => unawaited(widget.onRefresh()),
              ),
              _RoundKey(
                tooltip: '主机设置',
                icon: Icons.tune,
                onTap: widget.onMenu,
              ),
              if (widget.onCollapse case final collapse?)
                _RoundKey(
                  tooltip: '收起会话列表',
                  icon: Icons.chevron_left,
                  onTap: collapse,
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: FilledButton.icon(
            onPressed: widget.error != null || widget.reconnecting
                ? null
                : widget.onNew,
            icon: const Icon(Icons.add, size: 19),
            label: const Text('新对话'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(36),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              textStyle: theme.textTheme.labelLarge,
              shape: const StadiumBorder(),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
          child: SizedBox(
            height: 40,
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              style: theme.textTheme.bodyMedium?.copyWith(fontSize: 14),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: scheme.onSurface.withValues(alpha: 0.05),
                hintText: '搜索会话',
                hintStyle: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 14,
                  color: scheme.onSurfaceVariant,
                ),
                prefixIcon: Icon(
                  Icons.search,
                  size: 19,
                  color: scheme.onSurfaceVariant,
                ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 40,
                  minHeight: 40,
                ),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清除',
                        icon: Icon(Icons.close, size: 17),
                        onPressed: () => setState(_search.clear),
                      ),
                border: const OutlineInputBorder(
                  borderSide: BorderSide.none,
                  borderRadius: BorderRadius.all(Radius.circular(20)),
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final filter in _Filter.values) ...[
                  DlCapsule(
                    label: filter == _Filter.running && runningCount > 0
                        ? '${filter.label} $runningCount'
                        : filter.label,
                    selected: _filter == filter,
                    onTap: () => setState(() => _filter = filter),
                  ),
                  if (filter != _Filter.values.last) const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ),
        if (widget.busy || _mutating)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        if (widget.error case final error?)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    error,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: widget.onReconnect,
                  child: const Text('重连'),
                ),
              ],
            ),
          ),
        Expanded(
          child: blocks.isEmpty
              ? _EmptyList(query: _search.text.trim())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 16),
                  children: [
                    for (final (label, items) in blocks) ...[
                      if (label.isNotEmpty) DlSectionLabel(label),
                      for (final session in items)
                        _SessionRow(
                          key: ValueKey(session.id),
                          session: session,
                          selected: session.id == widget.selectedId,
                          onTap: () => widget.onOpen(session),
                          onLongPress: () => unawaited(_menu(session)),
                        ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({
    super.key,
    required this.session,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
  });

  final DshSession session;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DlFadeIn(
      child: DlRow(
        selected: selected,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Row(
          children: [
            Expanded(
              child: Text(
                session.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontSize: 15,
                  height: 1.4,
                  color: theme.colorScheme.onSurface,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            AnimatedSwitcher(
              duration: DlMotion.of(context, DlMotion.quick),
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerRight,
                children: [...previous, ?current],
              ),
              child: session.running
                  ? const Padding(
                      key: ValueKey('running'),
                      padding: EdgeInsets.only(left: 8),
                      child: DlStatusDot(size: 7),
                    )
                  : const SizedBox.shrink(key: ValueKey('idle')),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyList extends StatelessWidget {
  const _EmptyList({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Align(
      alignment: const Alignment(0, -0.3),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.forum_outlined,
                size: 22,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              query.isEmpty ? '主机还没有会话' : '没有匹配的会话',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              query.isEmpty ? '点上面的「新对话」开始一轮。' : '换个词，或者清空搜索。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 44 的圆键（顶栏那一套）。
class _RoundKey extends StatelessWidget {
  const _RoundKey({required this.icon, required this.onTap, this.tooltip});

  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    final button = SizedBox.square(
      dimension: 44,
      child: IconButton(
        onPressed: onTap,
        iconSize: 21,
        padding: EdgeInsets.zero,
        icon: Icon(
          icon,
          color: onTap == null ? color.withValues(alpha: 0.4) : color,
        ),
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}
