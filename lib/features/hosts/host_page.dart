import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'dsh_client.dart';
import 'dsh_conversation_page.dart';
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(hostProvider.notifier).restoreLast());
    });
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
              leading: const Icon(Icons.dns_outlined),
              title: Text(link.transport),
              subtitle: Text(link.origin.host),
            ),
            for (final (id, name, icon) in const [
              ('workspace', '工作区', Icons.folder_outlined),
              ('schedules', '定时任务', Icons.schedule),
              ('plugins', '主机插件', Icons.extension_outlined),
              ('change', '切换主机', Icons.swap_horiz),
              ('disconnect', '断开连接', Icons.link_off),
            ])
              ListTile(
                leading: Icon(icon),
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

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(hostProvider);
    final controller = ref.read(hostProvider.notifier);
    final theme = Theme.of(context);
    final link = host.connection;
    if (link == null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('远程主机', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 16),
              if (host.busy) const LinearProgressIndicator(),
              if (host.error case final message?)
                Text(message, style: TextStyle(color: theme.colorScheme.error)),
              _ConnectionOptions(onChoose: host.busy ? null : _choose),
            ],
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final session = host.active;
        final sidebar = Material(
          color: theme.colorScheme.surfaceContainerLow,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: IconButton(
                    tooltip: '返回主导航',
                    onPressed: () => context.go('/'),
                    icon: const Icon(Icons.arrow_back),
                  ),
                  title: const Text('远程会话'),
                  subtitle: Text(
                    link.transport,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    tooltip: '主机设置',
                    onPressed: () => _manage(link, host),
                    icon: const Icon(Icons.more_vert),
                  ),
                ),
              ),
              if (host.reconnecting)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.sync),
                  title: Text('正在重连（${host.retry}/5）'),
                )
              else if (host.error case final _?)
                ListTile(
                  dense: true,
                  title: const Text('无法连接主机'),
                  trailing: TextButton(
                    onPressed: controller.reconnect,
                    child: const Text('重连'),
                  ),
                ),
              Expanded(
                child: _SessionBrowser(
                  connection: link,
                  host: host,
                  refresh: controller.refresh,
                  open: controller.select,
                ),
              ),
            ],
          ),
        );
        final detail = session == null
            ? const Center(child: Text('选择或新建远程会话'))
            : DshConversationPage(
                key: ValueKey((link, session.id)),
                connection: link,
                session: session,
                embedded: true,
                onSessions: wide ? null : () => controller.select(null),
              );
        return wide
            ? Row(
                children: [
                  SizedBox(
                    width: constraints.maxWidth >= 1050 ? 320 : 284,
                    child: sidebar,
                  ),
                  Expanded(child: detail),
                ],
              )
            : session == null
            ? SafeArea(top: false, child: sidebar)
            : PopScope(
                canPop: false,
                onPopInvokedWithResult: (didPop, _) {
                  if (!didPop) controller.select(null);
                },
                child: detail,
              );
      },
    );
  }
}

class _ConnectionOptions extends StatelessWidget {
  const _ConnectionOptions({required this.onChoose});
  final ValueChanged<HostConnectionKind>? onChoose;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final kind in HostConnectionKind.values)
        Card(
          child: ListTile(
            leading: Icon(kind.icon),
            title: Text(kind.label),
            subtitle: Text(kind.subtitle),
            trailing: const Icon(Icons.chevron_right),
            onTap: onChoose == null ? null : () => onChoose!(kind),
          ),
        ),
    ],
  );
}

class _SessionBrowser extends StatefulWidget {
  const _SessionBrowser({
    required this.connection,
    required this.host,
    required this.refresh,
    required this.open,
  });
  final DshHostConnection connection;
  final HostState host;
  final Future<void> Function() refresh;
  final ValueChanged<DshSession> open;

  @override
  State<_SessionBrowser> createState() => _SessionBrowserState();
}

class _SessionBrowserState extends State<_SessionBrowser> {
  String _filter = '';
  bool _mutating = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_mutating) return;
    setState(() => _mutating = true);
    try {
      await action();
    } catch (error) {
      if (mounted) showHostError(context, error);
    } finally {
      if (mounted) setState(() => _mutating = false);
    }
  }

  Future<void> _create() => _run(() async {
    final cwd = await hostInput(context, '新建会话', '工作目录（可留空）', allowEmpty: true);
    if (cwd == null || !mounted) return;
    final result = await widget.connection.call('session/create', {
      'request': {if (cwd.isNotEmpty) 'cwd': cwd},
    });
    if (result case {'sessionId': final String id}) {
      if (mounted) {
        widget.open(
          DshSession(id: id, title: '新会话', cwd: cwd.isEmpty ? null : cwd),
        );
      }
    } else {
      throw const DshException('主机没有返回新会话 ID。');
    }
  });

  Future<void> _handle(String action, DshSession session) => _run(() async {
    switch (action) {
      case 'rename':
        final title = await hostInput(
          context,
          '重命名会话',
          '标题',
          initial: session.title,
        );
        if (title == null || !mounted || title == session.title) return;
        await widget.connection.rename(session, title);
      case 'fork':
        await widget.connection.fork(session);
      case 'pin':
        await widget.connection.call('workspace/pinSession', {
          'request': {'sessionId': session.id},
        });
      case 'unpin':
        await widget.connection.call('workspace/unpinSession', {
          'request': {'sessionId': session.id},
        });
      case 'archive':
        await widget.connection.call('workspace/archiveSession', {
          'request': {'sessionId': session.id},
        });
      case 'unarchive':
        await widget.connection.call('workspace/unarchiveSession', {
          'request': {'sessionId': session.id},
        });
    }
    if (mounted) await widget.refresh();
  });

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    final sessions = host.sessions
        .where((session) => session.title.toLowerCase().contains(_filter))
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: '搜索远程会话',
                    isDense: true,
                  ),
                  onChanged: (value) =>
                      setState(() => _filter = value.trim().toLowerCase()),
                ),
              ),
              IconButton(
                tooltip: '刷新会话',
                onPressed: host.busy || host.reconnecting
                    ? null
                    : widget.refresh,
                icon: const Icon(Icons.refresh),
              ),
              IconButton.filledTonal(
                tooltip: '新建远程会话',
                onPressed:
                    _mutating ||
                        host.busy ||
                        host.reconnecting ||
                        host.error != null
                    ? null
                    : _create,
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ),
        if (host.busy || _mutating) const LinearProgressIndicator(),
        if (host.error case final error?)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              error,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Expanded(
          child: sessions.isEmpty
              ? Center(child: Text(_filter.isEmpty ? '主机暂时没有会话' : '没有匹配的会话'))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: sessions.length,
                  itemBuilder: (context, index) {
                    final session = sessions[index];
                    return Material(
                      type: MaterialType.transparency,
                      child: ListTile(
                        leading: Icon(
                          session.running
                              ? Icons.play_circle_outline
                              : Icons.chat_bubble_outline,
                        ),
                        title: Text(session.title),
                        subtitle: session.workspace == null
                            ? null
                            : Text(session.workspace!),
                        selected: host.activeId == session.id,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        selectedTileColor: Theme.of(context)
                            .colorScheme
                            .secondaryContainer,
                        onTap: () => widget.open(session),
                        trailing: PopupMenuButton<String>(
                          tooltip: '会话操作',
                          enabled:
                              !_mutating &&
                              !host.reconnecting &&
                              host.error == null,
                          onSelected: (value) => _handle(value, session),
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'rename', child: Text('重命名')),
                            PopupMenuItem(value: 'fork', child: Text('派生会话')),
                            PopupMenuItem(value: 'pin', child: Text('置顶')),
                            PopupMenuItem(value: 'unpin', child: Text('取消置顶')),
                            PopupMenuItem(value: 'archive', child: Text('归档')),
                            PopupMenuItem(
                              value: 'unarchive',
                              child: Text('取消归档'),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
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
    builder: (context, snapshot) => ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          children: [
            const Expanded(child: Text('主机工作区')),
            IconButton(
              tooltip: '刷新工作区',
              onPressed: _refresh,
              icon: const Icon(Icons.refresh),
            ),
            IconButton.filledTonal(
              tooltip: '添加工作区',
              onPressed: _add,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        if (snapshot.connectionState != ConnectionState.done)
          const LinearProgressIndicator(),
        if (snapshot.hasError) Text(hostError(snapshot.error!)),
        if (snapshot.data case final items?) ...[
          if (items.isEmpty) const ListTile(title: Text('主机暂时没有工作区')),
          for (final workspace in items)
            ExpansionTile(
              leading: const Icon(Icons.folder_outlined),
              title: Text(workspace.name),
              subtitle: Text(workspace.path),
              children: [
                for (final session in widget.sessions.where(
                  (session) => session.workspace == workspace.id,
                ))
                  ListTile(
                    title: Text(session.title),
                    trailing: const Icon(Icons.chevron_right),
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
                  ),
              ],
            ),
        ],
      ],
    ),
  );
}
