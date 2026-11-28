import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../messages/message_content.dart';
import 'dsh_client.dart';
import 'dsh_timeline.dart';
import 'host_cache.dart';
import 'host_controller.dart';
import 'host_tools_page.dart';
import 'host_ui.dart';
import 'workspace_files.dart';

class DshConversationPage extends ConsumerStatefulWidget {
  const DshConversationPage({
    super.key,
    required this.connection,
    required this.session,
    this.onSessions,
    this.embedded = false,
  });

  final DshHostConnection connection;
  final DshSession session;
  final VoidCallback? onSessions;
  final bool embedded;

  @override
  ConsumerState<DshConversationPage> createState() =>
      _DshConversationPageState();
}

class _DshConversationPageState extends ConsumerState<DshConversationPage> {
  final _draft = TextEditingController();
  final _timeline = DshTimeline();
  late final HostCache _cache;
  Timer? _cacheWrite;
  StreamSubscription<Object?>? _subscription;
  Timer? _snapshotTimeout;
  bool _loading = true;
  bool _sending = false;
  bool _paging = false;
  int _generation = 0;
  String? _error;
  bool _cached = false;
  bool _changed = false;

  String get _entry => 'timeline:${widget.session.id}';
  bool get _running => _timeline.running;

  @override
  void initState() {
    super.initState();
    _cache = ref.read(hostCacheProvider);
    _timeline.running = widget.session.running;
    unawaited(_start());
  }

  Future<void> _start() async {
    final cached = await _cache.read(widget.connection.cacheScope, _entry);
    if (!mounted) return;
    if (cached?['draft'] case final String draft when _draft.text.isEmpty) {
      _draft.text = draft;
    }
    if (cached case {'records': final List records} when records.isNotEmpty) {
      setState(() {
        _timeline.snapshot(records, hasMore: cached['hasMore'] == true);
        _timeline.running = false;
        _cached = true;
      });
    }
    if (!widget.connection.cachedOnly) {
      _follow();
    } else {
      setState(() => _loading = false);
    }
  }

  void _follow() {
    final generation = ++_generation;
    unawaited(_subscription?.cancel());
    _snapshotTimeout?.cancel();
    _snapshotTimeout = Timer(const Duration(seconds: 15), () {
      if (!mounted || generation != _generation || !_loading) return;
      _generation++;
      unawaited(_subscription?.cancel());
      setState(() {
        _loading = false;
        _error = '主机没有返回会话记录。';
      });
      _reconnectHost();
    });
    _subscription = widget.connection
        .follow(widget.session)
        .listen(
          (frame) {
            if (mounted && generation == _generation) {
              setState(() {
                if (frame case {
                  'type': 'snapshot',
                  'records': final List records,
                }) {
                  _snapshotTimeout?.cancel();
                  final data = frame as Map;
                  _timeline.snapshot(records, hasMore: data['hasMore'] == true);
                  _cached = false;
                  _loading = false;
                  _error = null;
                  _queueCache();
                } else {
                  final old = _timeline.latestSequence;
                  _timeline.accept(frame);
                  if (_timeline.latestSequence != old) _queueCache();
                }
              });
            }
          },
          onError: (Object error) {
            if (mounted && generation == _generation) {
              _snapshotTimeout?.cancel();
              setState(() {
                _loading = false;
                _error = hostError(error);
              });
              _reconnectHost();
            }
          },
          onDone: () {
            if (mounted && generation == _generation) {
              _snapshotTimeout?.cancel();
              setState(() {
                _loading = false;
                _error ??= '会话连接已关闭。';
              });
              _reconnectHost();
            }
          },
        );
  }

  void _reconnectHost() {
    if (widget.embedded && mounted) {
      unawaited(
        ref.read(hostProvider.notifier).reconnect(source: widget.connection),
      );
    }
  }

  void _queueCache() {
    _changed = true;
    _cacheWrite ??= Timer(const Duration(milliseconds: 700), _flushCache);
  }

  void _flushCache() {
    _cacheWrite?.cancel();
    _cacheWrite = null;
    if (!_changed) return;
    _changed = false;
    unawaited(
      _cache.save(widget.connection.cacheScope, _entry, {
        ..._timeline.toCache(),
        'draft': _draft.text,
      }),
    );
  }

  Future<void> _loadOlder() async {
    final seq = _timeline.firstSequence;
    if (seq == null || _paging) return;
    setState(() => _paging = true);
    try {
      final result = await widget.connection.call('session/page', {
        'request': {
          'address': widget.session.address,
          'beforeSeq': seq,
          'throughSeq': _timeline.latestSequence,
          'maxMessages': 60,
        },
      });
      if (!mounted) return;
      if (result case {'records': final List records}) {
        setState(() {
          _timeline.prepend(records, hasMore: result['hasMore'] == true);
          _queueCache();
        });
      } else {
        throw const DshException('主机没有返回历史记录。');
      }
    } catch (error) {
      if (mounted) showHostError(context, error);
    } finally {
      if (mounted) setState(() => _paging = false);
    }
  }

  Future<void> _send({bool stop = false}) async {
    final text = _draft.text.trim();
    if (_sending || (!stop && text.isEmpty)) return;
    setState(() => _sending = true);
    try {
      if (stop) {
        await widget.connection.stop(widget.session);
      } else {
        await widget.connection.prompt(widget.session, text);
        if (mounted && _draft.text.trim() == text) {
          _draft.clear();
          _queueCache();
        }
      }
    } catch (error) {
      if (mounted) showHostError(context, error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  void dispose() {
    _generation++;
    _flushCache();
    _snapshotTimeout?.cancel();
    unawaited(_subscription?.cancel());
    _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lines = _timeline.rows.toList().reversed.toList();
    final host = widget.embedded ? ref.watch(hostProvider) : null;
    final offline =
        widget.connection.cachedOnly ||
        host?.reconnecting == true ||
        host?.error != null ||
        _error != null;
    final more = _timeline.hasMore && _timeline.firstSequence != null;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.embedded,
        leading: widget.onSessions == null
            ? null
            : IconButton(
                tooltip: '返回会话列表',
                onPressed: widget.onSessions,
                icon: const Icon(Icons.arrow_back),
              ),
        title: Text(
          widget.session.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: '后台任务',
            icon: const Icon(Icons.receipt_long_outlined),
            onPressed: offline
                ? null
                : () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => HostJobsPage(
                        connection: widget.connection,
                        session: widget.session,
                      ),
                    ),
                  ),
          ),
          IconButton(
            tooltip: '工作区文件',
            icon: const Icon(Icons.folder_outlined),
            onPressed: offline
                ? null
                : () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => DshFilesPage(
                        connection: widget.connection,
                        session: widget.session,
                      ),
                    ),
                  ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: Column(
              children: [
                if (_loading || host?.reconnecting == true)
                  const LinearProgressIndicator(),
                if (_cached)
                  const ListTile(dense: true, title: Text('正在显示本地历史')),
                if (host?.reconnecting == true)
                  ListTile(
                    dense: true,
                    title: Text('连接中断，正在重连（${host!.retry}/5）'),
                  )
                else if ((host?.error ?? _error) case final value?)
                  ListTile(
                    title: Text(value),
                    trailing: TextButton(
                      onPressed: () {
                        if (widget.embedded) {
                          _reconnectHost();
                        } else {
                          setState(() {
                            _loading = true;
                            _error = null;
                          });
                          _follow();
                        }
                      },
                      child: const Text('重连'),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: lines.length + (more ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == lines.length) {
                        return TextButton(
                          onPressed: _paging || offline ? null : _loadOlder,
                          child: const Text('加载更早消息'),
                        );
                      }
                      final line = lines[index];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        key: ValueKey(line.id),
                        child: _TimelineItem(
                          line: line,
                          connection: widget.connection,
                          session: widget.session,
                          offline: offline,
                        ),
                      );
                    },
                  ),
                ),
                if (_running && !offline)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: LinearProgressIndicator(),
                  ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _draft,
                          onChanged: (_) => _queueCache(),
                          enabled: !offline,
                          minLines: 1,
                          maxLines: 4,
                          decoration: const InputDecoration(
                            hintText: '发送给远程主机',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (_running)
                        IconButton(
                          tooltip: '停止生成',
                          onPressed: _sending || offline
                              ? null
                              : () => _send(stop: true),
                          icon: const Icon(Icons.stop),
                        ),
                      IconButton.filled(
                        tooltip: _running ? '排队发送' : '发送',
                        onPressed: _sending || offline ? null : _send,
                        icon: const Icon(Icons.arrow_upward),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TimelineItem extends StatelessWidget {
  const _TimelineItem({
    required this.line,
    required this.connection,
    required this.session,
    required this.offline,
  });
  final DshTimelineRow line;
  final DshHostConnection connection;
  final DshSession session;
  final bool offline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    switch (line.kind) {
      case DshRowKind.user:
        return Align(
          alignment: Alignment.centerRight,
          child: Container(
            margin: const EdgeInsets.only(left: 24),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              borderRadius: BorderRadius.circular(18),
            ),
            child: MessageContent(
              line.text,
              color: scheme.onSecondaryContainer,
            ),
          ),
        );
      case DshRowKind.assistant:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (line.reasoning.isNotEmpty)
              MessageReasoning(
                line.reasoning,
                streaming: line.state == 'streaming' && line.text.isEmpty,
              ),
            if (line.text.isNotEmpty)
              MessageContent(line.text, streaming: line.state == 'streaming'),
          ],
        );
      case DshRowKind.delivery:
        return MessageActivity(
          icon: Icons.inventory_2_outlined,
          title: '交付文件',
          initiallyExpanded: true,
          status: '${line.files.length} 项',
          children: [
            for (final file in line.files)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.insert_drive_file_outlined, size: 20),
                title: Text(file.path.split(RegExp(r'[/\\]')).last),
                subtitle: file.description.isEmpty
                    ? null
                    : Text(file.description),
                trailing: const Icon(Icons.chevron_right),
                onTap: offline
                    ? null
                    : () => openWorkspaceFile(
                        context,
                        connection,
                        session,
                        file.path,
                      ),
              ),
          ],
        );
      case DshRowKind.tool:
        final (icon, label) = _toolLabel(line.title);
        return MessageActivity(
          icon: icon,
          title: line.title,
          detail: line.detail.isEmpty ? label : line.detail,
          status: switch (line.state) {
            'complete' => '完成',
            'failed' => '失败',
            'interrupted' => '未返回结果',
            _ => '运行中',
          },
          failed: line.state == 'failed',
          children: [
            if (line.input.isNotEmpty) _ToolDetail('参数', line.input),
            if (line.text.isNotEmpty) _ToolDetail('结果', line.text),
          ],
        );
      case DshRowKind.context:
      case DshRowKind.notice:
        return MessageActivity(
          icon: line.kind == DshRowKind.context
              ? Icons.layers_outlined
              : Icons.info_outline,
          title: line.title,
          detail: line.detail.isEmpty ? null : line.detail,
          children: [
            if (line.text.isNotEmpty)
              MessageContent(line.text, secondary: true),
          ],
        );
    }
  }
}

(IconData, String) _toolLabel(String name) {
  final value = name.toLowerCase();
  if (RegExp(r'bash|shell|command|terminal|exec').hasMatch(value)) {
    return (Icons.terminal, '命令');
  }
  if (RegExp(r'search|browse|web|fetch').hasMatch(value)) {
    return (Icons.travel_explore, '检索');
  }
  if (RegExp(r'edit|patch|write|replace').hasMatch(value)) {
    return (Icons.edit_outlined, '修改');
  }
  if (RegExp(r'read|file|glob|list').hasMatch(value)) {
    return (Icons.description_outlined, '读取');
  }
  if (RegExp(r'subagent|delegate|task').hasMatch(value)) {
    return (Icons.account_tree_outlined, '任务');
  }
  if (RegExp(r'plan|todo').hasMatch(value)) return (Icons.checklist, '计划');
  return (Icons.extension_outlined, '工具调用');
}

class _ToolDetail extends StatelessWidget {
  const _ToolDetail(this.label, this.payload);
  final String label;
  final String payload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelMedium),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: SelectableText(
              payload,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class DshFilesPage extends StatefulWidget {
  const DshFilesPage({
    super.key,
    required this.connection,
    required this.session,
  });

  final DshHostConnection connection;
  final DshSession session;

  @override
  State<DshFilesPage> createState() => _DshFilesPageState();
}

class _DshFilesPageState extends State<DshFilesPage> {
  final _folders = <String>[];
  String get _path => _folders.isEmpty ? '.' : _folders.join('/');
  late Future<Object?> _loading = _list();

  Future<Object?> _list() => widget.connection.call('workspaceFiles/list', {
    'workspaceFileScopeId': widget.session.id,
    'path': _path,
  });

  Future<void> _open(String name, bool directory) async {
    if (name.isEmpty ||
        name == '.' ||
        name == '..' ||
        name.contains('/') ||
        name.contains('\\')) {
      return;
    }
    if (directory) {
      setState(() {
        _folders.add(name);
        _loading = _list();
      });
      return;
    }
    final path = _folders.isEmpty ? name : '$_path/$name';
    await openWorkspaceFile(context, widget.connection, widget.session, path);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('工作区文件'),
      actions: [
        IconButton(
          tooltip: '刷新目录',
          icon: const Icon(Icons.refresh),
          onPressed: () => setState(() => _loading = _list()),
        ),
      ],
    ),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: _folders.isEmpty
              ? const Icon(Icons.folder_outlined)
              : IconButton(
                  tooltip: '上一级',
                  icon: const Icon(Icons.arrow_upward),
                  onPressed: () => setState(() {
                    _folders.removeLast();
                    _loading = _list();
                  }),
                ),
          title: Text(_path),
        ),
        Expanded(
          child: FutureBuilder<Object?>(
            future: _loading,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(child: Text(hostError(snapshot.error!)));
              }
              if (snapshot.data case {'entries': final List entries}) {
                if (entries.isEmpty) return const Center(child: Text('此目录为空'));
                return ListView(
                  children: [
                    for (final entry in entries)
                      if (entry case {
                        'name': final String name,
                        'type': final String type,
                      })
                        ListTile(
                          leading: Icon(
                            type == 'directory'
                                ? Icons.folder_outlined
                                : Icons.description_outlined,
                          ),
                          title: Text(name),
                          onTap: () => _open(name, type == 'directory'),
                        ),
                  ],
                );
              }
              return snapshot.connectionState == ConnectionState.done
                  ? const Center(child: Text('主机未返回目录内容'))
                  : const Center(child: CircularProgressIndicator());
            },
          ),
        ),
      ],
    ),
  );
}
