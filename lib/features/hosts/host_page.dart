import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'dsh_client.dart';
import 'dsh_conversation_page.dart';
import 'host_connection_page.dart';
import 'host_controller.dart';
import 'host_tools_page.dart';
import 'host_ui.dart';

class HostPage extends ConsumerWidget {
  const HostPage({super.key});

  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    HostConnectionKind kind,
  ) async {
    final link = await Navigator.of(context).push<DshHostConnection>(
      MaterialPageRoute(builder: (_) => HostConnectionPage(kind: kind)),
    );
    if (link == null) return;
    if (context.mounted) {
      await ref.read(hostProvider.notifier).attach(link);
    } else {
      await link.close();
    }
  }

  Future<void> _changeHost(BuildContext context, WidgetRef ref) async {
    final kind = await showModalBottomSheet<HostConnectionKind>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: _ConnectionOptions(
          onChoose: (value) => Navigator.of(sheet).pop(value),
        ),
      ),
    );
    if (kind != null && context.mounted) await _choose(context, ref, kind);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final host = ref.watch(hostProvider);
    final controller = ref.read(hostProvider.notifier);
    final theme = Theme.of(context);
    final link = host.connection;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: link == null
            ? ListView(
                padding: const EdgeInsets.all(18),
                children: [
                  Text('远程主机', style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 12),
                  if (host.busy) const LinearProgressIndicator(),
                  if (host.error case final message?)
                    Text(
                      message,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  _ConnectionOptions(
                    onChoose: host.busy
                        ? null
                        : (kind) => _choose(context, ref, kind),
                  ),
                ],
              )
            : DefaultTabController(
                key: ObjectKey(link),
                length: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                      child: ListTile(
                        leading: Icon(
                          Icons.circle,
                          size: 10,
                          color: theme.colorScheme.primary,
                        ),
                        title: Text(
                          link.transport,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(link.origin.host),
                        trailing: IconButton(
                          tooltip: '切换主机',
                          onPressed: host.busy
                              ? null
                              : () => _changeHost(context, ref),
                          icon: const Icon(Icons.swap_horiz),
                        ),
                      ),
                    ),
                    const TabBar(
                      tabs: [
                        Tab(text: '会话'),
                        Tab(text: '工作区'),
                        Tab(text: '连接'),
                      ],
                    ),
                    Expanded(
                      child: TabBarView(
                        children: [
                          _SessionBrowser(
                            connection: link,
                            host: host,
                            refresh: controller.refresh,
                          ),
                          _WorkspaceBrowser(
                            connection: link,
                            sessions: host.sessions,
                            refresh: controller.refresh,
                          ),
                          ListView(
                            padding: const EdgeInsets.all(18),
                            children: [
                              ListTile(
                                leading: const Icon(Icons.dns_outlined),
                                title: Text(link.origin.toString()),
                                subtitle: Text(link.transport),
                              ),
                              ListTile(
                                leading: const Icon(Icons.schedule),
                                title: const Text('定时任务'),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        HostSchedulesPage(connection: link),
                                  ),
                                ),
                              ),
                              ListTile(
                                leading: const Icon(Icons.extension_outlined),
                                title: const Text('主机插件'),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => Navigator.of(context).push<void>(
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        HostPluginsPage(connection: link),
                                  ),
                                ),
                              ),
                              ListTile(
                                leading: const Icon(Icons.swap_horiz),
                                title: const Text('切换主机'),
                                onTap: host.busy
                                    ? null
                                    : () => _changeHost(context, ref),
                              ),
                              ListTile(
                                leading: const Icon(Icons.link_off),
                                title: const Text('断开连接'),
                                onTap: host.busy ? null : controller.disconnect,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
      ),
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
  });
  final DshHostConnection connection;
  final HostState host;
  final Future<void> Function() refresh;

  @override
  State<_SessionBrowser> createState() => _SessionBrowserState();
}

class _SessionBrowserState extends State<_SessionBrowser> {
  String _filter = '';
  bool _mutating = false;

  Future<void> _open(DshSession session) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DshConversationPage(
          connection: widget.connection,
          session: session,
        ),
      ),
    );
    if (mounted) await widget.refresh();
  }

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
      if (mounted) await _open(DshSession(id: id, title: '新会话'));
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
                onPressed: host.busy ? null : widget.refresh,
                icon: const Icon(Icons.refresh),
              ),
              IconButton.filledTonal(
                tooltip: '新建远程会话',
                onPressed: _mutating ? null : _create,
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
                    return ListTile(
                      leading: Icon(
                        session.running
                            ? Icons.play_circle_outline
                            : Icons.chat_bubble_outline,
                      ),
                      title: Text(session.title),
                      subtitle: session.workspace == null
                          ? null
                          : Text(session.workspace!),
                      onTap: () => _open(session),
                      trailing: PopupMenuButton<String>(
                        tooltip: '会话操作',
                        enabled: !_mutating,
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
