import 'package:material_ui/material_ui.dart';

import 'dsh_client.dart';
import 'host_ui.dart';

class HostPluginsPage extends StatelessWidget {
  const HostPluginsPage({super.key, required this.connection});
  final DshHostConnection connection;

  bool _isTransport(Object? name) =>
      name is String &&
      RegExp(r'^(ds-harness-remote|dsh-remote)(/|$)').hasMatch(name);

  Future<List<_Plugin>> _load() async {
    final inventories = await Future.wait([
      connection.call('pluginManager/listBundles', {}),
      connection.call('pluginManager/listPlugins', {}),
    ]);
    final plugins = <_Plugin>[];
    for (var index = 0; index < inventories.length; index++) {
      final rows = inventories[index];
      final bundle = index == 0;
      if (rows is! List) throw const DshException('主机没有返回插件清单。');
      for (final row in rows.whereType<Map>()) {
        final id = row[bundle ? 'name' : 'entryId'];
        final name = row['moduleName'];
        final entries = row['rows'];
        if (id is! String ||
            id.isEmpty ||
            _isTransport(id) ||
            _isTransport(name) ||
            (bundle &&
                entries is List &&
                entries.whereType<Map>().any(
                  (entry) => _isTransport(entry['moduleName']),
                ))) {
          continue;
        }
        plugins.add(
          _Plugin(
            id: id,
            name: name is String && name.isNotEmpty ? name : id,
            bundle: bundle,
            enabled: row['enabled'] == true,
            editable:
                row['enabled'] is bool &&
                !row.containsKey('readOnlyReason') &&
                row['availability'] != 'missing',
          ),
        );
      }
    }
    return plugins;
  }

  @override
  Widget build(BuildContext context) => _HostInventory<_Plugin>(
    title: '主机插件',
    empty: '主机暂时没有可管理的插件',
    load: _load,
    row: (plugin, change) => SwitchListTile(
      title: Text(plugin.name),
      subtitle: Text(plugin.bundle ? '插件包' : '插件'),
      value: plugin.enabled,
      onChanged: !plugin.editable || change == null
          ? null
          : (enabled) => change(() async {
              final result = await connection.call(
                plugin.bundle
                    ? 'pluginManager/setBundleEnabled'
                    : 'pluginManager/setPluginEnabled',
                {
                  (plugin.bundle ? 'name' : 'id'): plugin.id,
                  'enabled': enabled,
                },
              );
              if (result is! Map ||
                  result['application'] is! String ||
                  result['application'] == 'failed') {
                throw const DshException('主机未能更新此插件。');
              }
            }),
    ),
  );
}

class _Plugin {
  const _Plugin({
    required this.id,
    required this.name,
    required this.bundle,
    required this.enabled,
    required this.editable,
  });

  final String id;
  final String name;
  final bool bundle;
  final bool enabled;
  final bool editable;
}

class HostSchedulesPage extends StatelessWidget {
  const HostSchedulesPage({super.key, required this.connection});
  final DshHostConnection connection;

  Future<List<_Schedule>> _load() async {
    final response = await connection.call('schedule/catalog', {});
    final items = response is Map ? response['items'] : response;
    if (items is! List) throw const DshException('主机没有返回定时任务清单。');
    return [
      for (final item in items.whereType<Map>())
        if (item['id'] case final String id when id.isNotEmpty)
          _Schedule(id, item),
    ];
  }

  Future<void> _run(_Schedule task) async {
    if (task.modern) {
      final result = await connection.call('schedule/run', {
        'request': {'id': task.id},
      });
      if (result case {'code': final String code}) {
        throw DshException('${task.title} 运行失败（$code）。');
      }
    } else {
      await connection.prompt(
        DshSession(id: task.sessionId!, title: task.title),
        task.prompt,
      );
    }
  }

  @override
  Widget build(BuildContext context) => _HostInventory<_Schedule>(
    title: '定时任务',
    empty: '主机暂时没有定时任务',
    load: _load,
    row: (task, change) => ListTile(
      leading: const Icon(Icons.schedule),
      title: Text(task.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(task.active ? '已启用' : '已停用'),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _HostInventory<Map>(
            title: task.title,
            empty: '还没有运行记录',
            load: () async {
              final response = await connection.call('schedule/history', {
                'request': {
                  'id': task.id,
                  if (!task.modern && task.sessionId != null)
                    'sessionId': task.sessionId,
                  'limit': 20,
                },
              });
              if (response case {'records': final List records}) {
                return records.whereType<Map>().toList();
              }
              throw const DshException('主机没有返回运行记录。');
            },
            row: (run, _) => ListTile(
              leading: const Icon(Icons.history),
              title: Text(
                (run['deliveredAt'] ?? run['scheduledAt'] ?? '任务记录').toString(),
              ),
              subtitle: run['prompt'] is String
                  ? Text(run['prompt'] as String)
                  : null,
            ),
          ),
        ),
      ),
      trailing: IconButton(
        tooltip: '立即运行',
        icon: const Icon(Icons.play_arrow),
        onPressed: change == null || !task.canRun
            ? null
            : () async {
                final accepted = await _confirm(
                  context,
                  '立即运行「${task.title}」？',
                  '运行',
                );
                if (accepted && context.mounted) await change(() => _run(task));
              },
      ),
    ),
  );
}

class _Schedule {
  const _Schedule(this.id, this.data);
  final String id;
  final Map data;

  String get title {
    final title = data['title'];
    if (title is String && title.trim().isNotEmpty) return title.trim();
    return prompt.trim().isEmpty ? id : prompt.trim().split('\n').first;
  }

  String get prompt => data['prompt'] is String ? data['prompt'] as String : '';
  String? get sessionId =>
      data['sessionId'] is String ? data['sessionId'] as String : null;
  bool get modern => data['target'] is Map;
  bool get active =>
      modern ? data['status'] == 'active' : data['status'] != 'inactive';
  bool get canRun =>
      modern || ((sessionId?.isNotEmpty ?? false) && prompt.trim().isNotEmpty);
}

class HostJobsPage extends StatelessWidget {
  const HostJobsPage({
    super.key,
    required this.connection,
    required this.session,
  });
  final DshHostConnection connection;
  final DshSession session;

  @override
  Widget build(BuildContext context) => _HostInventory<_Job>(
    title: '后台任务',
    empty: '此会话暂时没有后台任务',
    load: () async {
      final response = await connection
          .watch('job/list', {
            'request': {'sessionId': session.id},
          })
          .timeout(const Duration(seconds: 12))
          .firstWhere(
            (frame) =>
                frame is Map &&
                frame['type'] == 'rows' &&
                frame['jobs'] is List,
          );
      final jobs = (response as Map)['jobs'] as List;
      return [
        for (final job in jobs.whereType<Map>())
          if (job['id'] case final String id when id.isNotEmpty) _Job(id, job),
      ];
    },
    row: (job, change) => ListTile(
      leading: Icon(
        job.running ? Icons.timelapse : Icons.receipt_long_outlined,
      ),
      title: Text(job.title),
      subtitle: Text(
        [
          job.status,
          if (job.progress case final String progress) progress,
        ].join(' · '),
      ),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => _JobOutputPage(
            title: job.title,
            frames: connection.watch('job/follow', {
              'request': {'sessionId': session.id, 'jobId': job.id},
            }),
          ),
        ),
      ),
      trailing: job.running
          ? IconButton(
              tooltip: '停止任务',
              icon: const Icon(Icons.stop_circle_outlined),
              onPressed: change == null
                  ? null
                  : () async {
                      final accepted = await _confirm(
                        context,
                        '停止「${job.title}」？',
                        '停止',
                      );
                      if (!accepted || !context.mounted) return;
                      await change(() async {
                        final response = await connection.call('job/kill', {
                          'request': {'sessionId': session.id, 'jobId': job.id},
                        });
                        if (response is! Map ||
                            ![
                              'requested',
                              'already-finished',
                            ].contains(response['outcome'])) {
                          throw const DshException('主机未能停止此任务。');
                        }
                      });
                    },
            )
          : null,
    ),
  );
}

class _Job {
  const _Job(this.id, this.data);
  final String id;
  final Map data;

  String get title => data['label'] is String ? data['label'] as String : id;
  Object? get progress => data['progress'];
  bool get running => data['status'] == 'running';
  String get status => switch (data['status']) {
    'running' => '运行中',
    'stopping' => '正在停止',
    'completed' => '已完成',
    'killed' => '已停止',
    'failed' => '失败',
    _ => '状态未知',
  };
}

class _JobOutputPage extends StatefulWidget {
  const _JobOutputPage({required this.title, required this.frames});
  final String title;
  final Stream<Object?> frames;

  @override
  State<_JobOutputPage> createState() => _JobOutputPageState();
}

class _JobOutputPageState extends State<_JobOutputPage> {
  late final Stream<(String, bool)> _output = _read();

  Stream<(String, bool)> _read() async* {
    var output = '';
    var trimmed = false;
    await for (final frame in widget.frames) {
      if (frame case {'type': 'output', 'chunks': final List chunks}) {
        for (final chunk in chunks.whereType<Map>()) {
          if (chunk['text'] case final String text) output += text;
          trimmed |= chunk['gapBefore'] == true;
        }
        trimmed |= frame['lossy'] == true || output.length > 100000;
        if (output.length > 100000) {
          output = output.substring(output.length - 100000);
        }
        yield (output, trimmed);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: StreamBuilder<(String, bool)>(
      stream: _output,
      builder: (context, snapshot) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (snapshot.hasError) Text(hostError(snapshot.error!)),
          if (!snapshot.hasData && !snapshot.hasError) const Text('暂时没有任务输出'),
          if (snapshot.data case (final output, final trimmed)) ...[
            if (trimmed) const Text('较早的部分输出已省略'),
            SelectableText(
              output,
              style: const TextStyle(fontFamily: 'monospace'),
            ),
          ],
        ],
      ),
    ),
  );
}

typedef _ApplyChange = Future<void> Function(Future<void> Function());

class _HostInventory<T> extends StatefulWidget {
  const _HostInventory({
    required this.title,
    required this.empty,
    required this.load,
    required this.row,
  });
  final String title;
  final String empty;
  final Future<List<T>> Function() load;
  final Widget Function(T row, _ApplyChange? change) row;

  @override
  State<_HostInventory<T>> createState() => _HostInventoryState<T>();
}

class _HostInventoryState<T> extends State<_HostInventory<T>> {
  late Future<List<T>> _loading = widget.load();
  bool _changing = false;

  Future<void> _apply(Future<void> Function() action) async {
    if (_changing) return;
    setState(() => _changing = true);
    try {
      await action();
    } catch (error) {
      if (mounted) showHostError(context, error);
    } finally {
      if (mounted) {
        setState(() {
          _changing = false;
          _loading = widget.load();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title),
      actions: [
        IconButton(
          tooltip: '刷新',
          icon: const Icon(Icons.refresh),
          onPressed: _changing
              ? null
              : () => setState(() => _loading = widget.load()),
        ),
      ],
    ),
    body: FutureBuilder<List<T>>(
      future: _loading,
      builder: (context, snapshot) => ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (_changing || snapshot.connectionState != ConnectionState.done)
            const LinearProgressIndicator(),
          if (snapshot.hasError)
            ListTile(title: Text(hostError(snapshot.error!))),
          if (snapshot.data case final items?) ...[
            if (items.isEmpty) ListTile(title: Text(widget.empty)),
            for (final item in items)
              widget.row(
                item,
                _changing || snapshot.connectionState != ConnectionState.done
                    ? null
                    : _apply,
              ),
          ],
        ],
      ),
    ),
  );
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;
