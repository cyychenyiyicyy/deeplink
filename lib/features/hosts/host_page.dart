import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/sidebar_settings.dart';
import '../../ui/deeplink_ui.dart';
import 'dsh_client.dart';
import 'dsh_conversation_page.dart';
import 'dsh_session_list.dart';
import 'host_connection_page.dart';
import 'host_controller.dart';
import 'host_tools_page.dart';
import 'host_ui.dart';

class HostPage extends ConsumerStatefulWidget {
  const HostPage({super.key});

  @override
  ConsumerState<HostPage> createState() => _HostPageState();
}

class _HostPageState extends ConsumerState<HostPage> {
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(hostProvider.notifier).restoreLast());
    });
    // 主机不会推会话状态，列表里的「运行中」靠这个定时刷新才不会一直是旧的。
    // 静默刷新：不抬 busy，列表顶部那条进度条就不会每 15 秒闪一下。
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted) return;
      final host = ref.read(hostProvider);
      if (host.connection == null ||
          host.busy ||
          host.reconnecting ||
          host.connection!.cachedOnly) {
        return;
      }
      unawaited(ref.read(hostProvider.notifier).refresh(silent: true));
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _choose(HostConnectionKind kind) async {
    final link = await Navigator.of(context, rootNavigator: true)
        .push<DshHostConnection>(
          MaterialPageRoute(builder: (_) => HostConnectionPage(kind: kind)),
        );
    if (link == null) return;
    if (mounted) {
      await ref.read(hostProvider.notifier).attach(link);
    } else {
      await link.close();
    }
  }

  Future<void> _changeHost() async {
    final kind = await showModalBottomSheet<HostConnectionKind>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: _ConnectionOptions(
          onChoose: (value) => Navigator.of(sheet).pop(value),
        ),
      ),
    );
    if (kind != null && mounted) await _choose(kind);
  }

  Future<void> _manage(DshHostConnection link, HostState host) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.dns_outlined, size: 20),
              title: Text(
                link.transport,
                style: Theme.of(sheet).textTheme.titleSmall,
              ),
              subtitle: Text(
                link.origin.host,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(height: 1),
            for (final (id, name, icon) in const [
              ('workspace', '工作区', Icons.folder_outlined),
              ('schedules', '定时任务', Icons.schedule),
              ('plugins', '主机插件', Icons.extension_outlined),
              ('change', '切换主机', Icons.swap_horiz),
              ('disconnect', '断开连接', Icons.link_off),
            ])
              ListTile(
                leading: Icon(icon, size: 20),
                title: Text(name),
                enabled:
                    !host.reconnecting || id == 'disconnect' || id == 'change',
                onTap: () => Navigator.of(sheet).pop(id),
              ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    final controller = ref.read(hostProvider.notifier);
    if (choice == 'disconnect') {
      controller.disconnect();
      return;
    }
    if (choice == 'change') {
      await _changeHost();
      return;
    }
    if (ref.read(hostProvider).connection != link) return;
    final page = switch (choice) {
      'workspace' => Scaffold(
        appBar: AppBar(title: const Text('工作区')),
        body: _WorkspaceBrowser(
          connection: link,
          sessions: host.sessions,
          refresh: controller.refresh,
        ),
      ),
      'schedules' => HostSchedulesPage(connection: link),
      _ => HostPluginsPage(connection: link),
    };
    await Navigator.of(
      context,
      rootNavigator: true,
    ).push<void>(MaterialPageRoute(builder: (_) => page));
  }

  Future<void> _action(String action, DshSession session) async {
    final controller = ref.read(hostProvider.notifier);
    final connection = ref.read(hostProvider).connection;
    if (connection == null) return;
    try {
      if (action.startsWith('rename:')) {
        await connection.rename(session, action.substring(7));
      } else {
        switch (action) {
          case 'fork':
            await connection.fork(session);
          case 'pin':
            await connection.call('workspace/pinSession', {
              'request': {'sessionId': session.id},
            });
          case 'unpin':
            await connection.call('workspace/unpinSession', {
              'request': {'sessionId': session.id},
            });
          case 'archive':
            await connection.call('workspace/archiveSession', {
              'request': {'sessionId': session.id},
            });
          case 'unarchive':
            await connection.call('workspace/unarchiveSession', {
              'request': {'sessionId': session.id},
            });
        }
      }
      await controller.refresh();
    } catch (error) {
      if (mounted) showHostError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(hostProvider);
    final controller = ref.read(hostProvider.notifier);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final link = host.connection;
    if (link == null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
            children: [
              Text(
                '远程主机',
                style: theme.textTheme.titleLarge?.copyWith(fontSize: 20),
              ),
              const SizedBox(height: 4),
              Text(
                '连上运行 DSH 的主机，在手机上继续它的会话。',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              if (host.busy) const LinearProgressIndicator(minHeight: 2),
              if (host.error case final message?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    message,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                    ),
                  ),
                ),
              _ConnectionOptions(onChoose: host.busy ? null : _choose),
            ],
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        // 这里是扣掉主导航栏之后的宽度；和本地会话的 770 门槛保持一致。
        final wide = constraints.maxWidth >= 770;
        final session = host.active;
        final composing = host.composing;
        final showDetail = wide || session != null || composing;
        final listOpen = ref.watch(remoteSidebarOpenProvider);
        // 太窄的时候不给收起（收起来就没地方展开回来了）。
        final canCollapse = wide && constraints.maxWidth >= 860;

        Widget sessionList({
          VoidCallback? onCollapse,
          ValueChanged<DshSession>? onOpen,
        }) => DshSessionList(
          transport: link.transport,
          sessions: host.sessions,
          selectedId: host.activeId,
          busy: host.busy,
          reconnecting: host.reconnecting,
          retry: host.retry,
          error: host.error,
          onCollapse: onCollapse,
          onOpen: onOpen ?? controller.select,
          onNew: controller.startCompose,
          onRefresh: controller.refresh,
          onAction: _action,
          onMenu: () => unawaited(_manage(link, host)),
          onReconnect: () => unawaited(controller.reconnect()),
        );

        Widget conversation({
          Widget? drawer,
          VoidCallback? onSessions,
          VoidCallback? onBackToList,
          IconData sessionsIcon = Icons.menu,
        }) => composing
            ? DshConversationPage(
                key: const ValueKey('compose'),
                connection: link,
                embedded: true,
                drawer: drawer,
                onSessions: onSessions,
                onBackToList: onBackToList,
                sessionsIcon: sessionsIcon,
                onCreated: (created) {
                  controller.select(created);
                  unawaited(controller.refresh());
                },
              )
            : session == null
            ? _NoSession(onShowSessions: listOpen ? null : onSessions)
            : DshConversationPage(
                key: ValueKey((link, session.id)),
                connection: link,
                session: session,
                embedded: true,
                drawer: drawer,
                onSessions: onSessions,
                onBackToList: onBackToList,
                sessionsIcon: sessionsIcon,
              );

        final listWidth = constraints.maxWidth >= 1050 ? 320.0 : 284.0;
        if (wide) {
          // 宽度掉到不够收起时，宁可把列表显示出来，也不能让入口消失。
          final showList = listOpen || !canCollapse;
          return Row(
            children: [
              if (showList)
                SizedBox(
                  width: listWidth,
                  child: Material(
                    color: scheme.surfaceContainerLow,
                    child: SafeArea(
                      right: false,
                      child: sessionList(
                        onCollapse: canCollapse
                            ? () => ref
                                  .read(remoteSidebarOpenProvider.notifier)
                                  .setOpen(false)
                            : null,
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: conversation(
                  onSessions: listOpen || !canCollapse
                      ? null
                      : () => ref
                            .read(remoteSidebarOpenProvider.notifier)
                            .setOpen(true),
                  sessionsIcon: Icons.view_sidebar_outlined,
                ),
              ),
            ],
          );
        }

        if (!showDetail) {
          return SafeArea(top: false, child: sessionList());
        }

        // 手机：会话列表放进抽屉（还是「左边那条栏」），不再是一个带返回键的
        // 独立页面；主界面的底部导航也一直留着。
        return conversation(
          onBackToList: () => controller.select(null),
          drawer: Drawer(
            width: (constraints.maxWidth * 0.86).clamp(260.0, 340.0),
            backgroundColor: scheme.surfaceContainerLow,
            child: Builder(
              builder: (drawerContext) => SafeArea(
                child: sessionList(
                  onOpen: (picked) {
                    Scaffold.of(drawerContext).closeDrawer();
                    controller.select(picked);
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _NoSession extends StatelessWidget {
  const _NoSession({this.onShowSessions});

  /// 列表被收起时给一个展开入口，别让人对着空页没处点。
  final VoidCallback? onShowSessions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.forum_outlined,
              size: 26,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 10),
            Text('选择或新建远程会话', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              '左边的列表里选一个，或者点「新对话」。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (onShowSessions case final show?) ...[
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: show,
                icon: const Icon(Icons.view_sidebar_outlined, size: 18),
                label: const Text('展开会话列表'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ConnectionOptions extends StatelessWidget {
  const _ConnectionOptions({required this.onChoose});
  final ValueChanged<HostConnectionKind>? onChoose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final kind in HostConnectionKind.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: scheme.surfaceContainerLow,
              borderRadius: DlShape.radiusMd,
              child: InkWell(
                onTap: onChoose == null ? null : () => onChoose!(kind),
                borderRadius: DlShape.radiusMd,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                  child: Row(
                    children: [
                      Icon(kind.icon, size: 20, color: scheme.onSurfaceVariant),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(kind.label, style: theme.textTheme.titleSmall),
                            const SizedBox(height: 2),
                            Text(
                              kind.subtitle,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _WorkspaceBrowser extends StatefulWidget {
  const _WorkspaceBrowser({
    required this.connection,
    required this.sessions,
    required this.refresh,
  });
  final DshHostConnection connection;
  final List<DshSession> sessions;
  final Future<void> Function() refresh;

  @override
  State<_WorkspaceBrowser> createState() => _WorkspaceBrowserState();
}

class _WorkspaceBrowserState extends State<_WorkspaceBrowser> {
  late Future<List<DshWorkspace>> _loading = widget.connection.workspaces();

  void _refresh() => setState(() => _loading = widget.connection.workspaces());

  Future<void> _add() async {
    final path = await hostInput(context, '添加工作区', '主机上的绝对路径');
    if (path == null || !mounted) return;
    try {
      await widget.connection.call('workspace/create', {
        'request': {'path': path},
      });
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) showHostError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<DshWorkspace>>(
    future: _loading,
    builder: (context, snapshot) {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      return ListView(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 16),
        children: [
          Row(
            children: [
              Expanded(child: Text('主机工作区', style: theme.textTheme.titleSmall)),
              SizedBox.square(
                dimension: 44,
                child: IconButton(
                  tooltip: '刷新工作区',
                  iconSize: 20,
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ),
              SizedBox.square(
                dimension: 44,
                child: IconButton(
                  tooltip: '添加工作区',
                  iconSize: 20,
                  onPressed: _add,
                  icon: const Icon(Icons.create_new_folder_outlined),
                ),
              ),
            ],
          ),
          if (snapshot.connectionState != ConnectionState.done)
            const LinearProgressIndicator(minHeight: 2),
          if (snapshot.hasError)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                hostError(snapshot.error!),
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
              ),
            ),
          if (snapshot.data case final items?) ...[
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  '主机暂时没有工作区',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final workspace in items)
              ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: 10),
                childrenPadding: const EdgeInsets.only(left: 10, bottom: 6),
                leading: Icon(
                  Icons.folder_outlined,
                  size: 19,
                  color: scheme.onSurfaceVariant,
                ),
                title: Text(workspace.name, style: theme.textTheme.titleSmall),
                subtitle: Text(
                  workspace.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                children: [
                  for (final session in widget.sessions.where(
                    (session) => session.workspace == workspace.id,
                  ))
                    DlRow(
                      onTap: () async {
                        await Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => DshConversationPage(
                              connection: widget.connection,
                              session: session,
                            ),
                          ),
                        );
                        if (context.mounted) await widget.refresh();
                      },
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              session.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                          Icon(
                            Icons.chevron_right,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ],
      );
    },
  );
}
