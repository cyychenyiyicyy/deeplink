import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'dsh_client.dart';

import 'host_tools_page.dart';
import 'host_ui.dart';

class _RemoteLine {
  const _RemoteLine(this.role, this.text, [this.reasoning = '']);
  final String role;
  final String text;
  final String reasoning;
}

class DshConversationPage extends StatefulWidget {
  const DshConversationPage({
    super.key,
    required this.connection,
    required this.session,
  });

  final DshHostConnection connection;
  final DshSession session;

  @override
  State<DshConversationPage> createState() => _DshConversationPageState();
}

class _DshConversationPageState extends State<DshConversationPage> {
  final _draft = TextEditingController();
  final _lines = <String, _RemoteLine>{};
  final _seen = <int>{};
  StreamSubscription<Object?>? _subscription;
  Timer? _snapshotTimeout;
  bool _loading = true;
  bool _sending = false;
  bool _running = false;
  bool _more = false;
  bool _paging = false;
  int? _firstSeq;
  int _latestSeq = 0;
  int _generation = 0;
  String? _attemptKey;
  String? _error;

  @override
  void initState() {
    super.initState();
    _running = widget.session.running;
    _follow();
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
    });
    _subscription = widget.connection
        .follow(widget.session)
        .listen(
          (frame) {
            if (mounted && generation == _generation) {
              setState(() => _accept(frame));
            }
          },
          onError: (Object error) {
            if (mounted && generation == _generation) {
              _snapshotTimeout?.cancel();
              setState(() {
                _loading = false;
                _error = hostError(error);
              });
            }
          },
          onDone: () {
            if (mounted && generation == _generation) {
              _snapshotTimeout?.cancel();
              setState(() {
                _loading = false;
                _error ??= '会话连接已关闭。';
              });
            }
          },
        );
  }

  void _accept(Object? frame) {
    if (frame is! Map) return;
    if (frame['type'] == 'snapshot') {
      _snapshotTimeout?.cancel();
      _lines.clear();
      _seen.clear();
      _firstSeq = null;
      _latestSeq = 0;
      _attemptKey = null;
      _more = frame['hasMore'] == true;
      final records = frame['records'];
      if (records is List) {
        for (final record in records) {
          _accept(record);
        }
      }
      _loading = false;
      _error = null;
      return;
    }
    if (frame case {'type': 'assistant-stream', 'frame': final Map stream}) {
      if (stream['type'] == 'start') {
        _attemptKey = '${stream['turn'] ?? '?'}/${stream['step'] ?? '?'}';
        _running = true;
      } else if (stream['type'] == 'chunk' && _attemptKey != null) {
        _chunk(_attemptKey!, stream['chunk']);
      } else if (stream['type'] == 'end' &&
          stream['outcome'] is Map &&
          (stream['outcome'] as Map)['kind'] == 'abandoned') {
        _lines.remove('stream:$_attemptKey');
      }
      return;
    }
    final event = frame['event'] is Map ? frame['event'] as Map : frame;
    final seq = event['seq'];
    if (seq is int) {
      if (!_seen.add(seq)) return;
      if (_firstSeq == null || seq < _firstSeq!) _firstSeq = seq;
      if (seq > _latestSeq) _latestSeq = seq;
    }
    final data = event['data'] is Map ? event['data'] as Map : event;
    final key = '${data['turn'] ?? '?'}/${data['step'] ?? '?'}';
    switch (event['type']) {
      case 'turn/start':
        _running = true;
      case 'turn/end':
        _running = false;
      case 'assistant/chunk':
        _chunk(key, data['chunk']);
      case 'assistant/attempt-abandoned':
        _lines.remove('stream:$key');
      case 'user/message' || 'assistant/message':
        final role = event['type'] == 'user/message' ? '用户' : '助手';
        final message = data['message'] is Map ? data['message'] as Map : data;
        final content = message['content'];
        final text = _blocks(content, 'text');
        final reasoning = _blocks(content, 'reasoning');
        final previous = role == '助手' ? _lines.remove('stream:$key') : null;
        final finalText = text.isEmpty ? previous?.text ?? '' : text;
        final finalReasoning = reasoning.isEmpty
            ? previous?.reasoning ?? ''
            : reasoning;
        if (finalText.isNotEmpty || finalReasoning.isNotEmpty) {
          _lines[message['id']?.toString() ?? 'event:$seq:$key:$role'] =
              _RemoteLine(role, finalText, finalReasoning);
        }
      case 'tool/call':
        final name = data['name'] ?? data['toolName'];
        if (name is String) _lines['tool:$seq:$key'] = _RemoteLine('工具', name);
    }
  }

  String _blocks(Object? content, String type) {
    if (content is! List) {
      return content is String && type == 'text' ? content : '';
    }
    return [
      for (final block in content)
        if (block is Map && block['type'] == type && block['text'] is String)
          block['text'] as String,
    ].join('\n');
  }

  void _chunk(String key, Object? chunk) {
    if (chunk is! Map || chunk['text'] is! String) return;
    final text = chunk['text'] as String;
    final id = 'stream:$key';
    final previous = _lines[id] ?? const _RemoteLine('助手', '');
    if (chunk['type'] == 'text-delta') {
      _lines[id] = _RemoteLine('助手', previous.text + text, previous.reasoning);
    }
    if (chunk['type'] == 'reasoning-delta') {
      _lines[id] = _RemoteLine('助手', previous.text, previous.reasoning + text);
    }
  }

  Future<void> _loadOlder() async {
    final seq = _firstSeq;
    if (seq == null || _paging) return;
    setState(() => _paging = true);
    try {
      final result = await widget.connection.call('session/page', {
        'request': {
          'address': widget.session.address,
          'beforeSeq': seq,
          'throughSeq': _latestSeq,
          'maxMessages': 60,
        },
      });
      if (!mounted) return;
      if (result case {'records': final List records}) {
        setState(() {
          final current = Map<String, _RemoteLine>.of(_lines);
          final running = _running;
          _lines.clear();
          for (final record in records) {
            _accept(record);
          }
          _lines.addAll(current);
          _running = running;
          _more = result['hasMore'] == true && records.isNotEmpty;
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
        if (mounted && _draft.text.trim() == text) _draft.clear();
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
    _snapshotTimeout?.cancel();
    unawaited(_subscription?.cancel());
    _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lines = _lines.values.toList().reversed.toList();
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.session.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: '后台任务',
            icon: const Icon(Icons.receipt_long_outlined),
            onPressed: () => Navigator.of(context).push<void>(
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
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => _DshFilesPage(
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
                if (_loading) const LinearProgressIndicator(),
                if (_error case final value?)
                  ListTile(
                    title: Text(value),
                    trailing: TextButton(
                      onPressed: () {
                        setState(() {
                          _loading = true;
                          _error = null;
                        });
                        _follow();
                      },
                      child: const Text('重连'),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    reverse: true,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: lines.length + (_more ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == lines.length) {
                        return TextButton(
                          onPressed: _paging ? null : _loadOlder,
                          child: const Text('加载更早消息'),
                        );
                      }
                      final line = lines[index];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              line.role,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: theme.colorScheme.primary,
                              ),
                            ),
                            if (line.reasoning.isNotEmpty)
                              ExpansionTile(
                                tilePadding: EdgeInsets.zero,
                                title: const Text('思考过程'),
                                children: [SelectableText(line.reasoning)],
                              ),
                            if (line.text.isNotEmpty) SelectableText(line.text),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                if (_running)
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
                          onPressed: _sending ? null : () => _send(stop: true),
                          icon: const Icon(Icons.stop),
                        ),
                      IconButton.filled(
                        tooltip: _running ? '排队发送' : '发送',
                        onPressed: _sending ? null : _send,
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

class _DshFilesPage extends StatefulWidget {
  const _DshFilesPage({required this.connection, required this.session});

  final DshHostConnection connection;
  final DshSession session;

  @override
  State<_DshFilesPage> createState() => _DshFilesPageState();
}

class _DshFilesPageState extends State<_DshFilesPage> {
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
    final future = widget.connection.call('workspaceFiles/read', {
      'workspaceFileScopeId': widget.session.id,
      'path': path,
      'range': {'offset': 1, 'limit': 250},
    });
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(name)),
          body: FutureBuilder<Object?>(
            future: future,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(child: Text(hostError(snapshot.error!)));
              }
              if (snapshot.data case {'text': final String text}) {
                return ListView(
                  padding: const EdgeInsets.all(18),
                  children: [
                    if ((snapshot.data as Map)['eof'] != true)
                      const Text('预览前 250 行'),
                    SelectableText(text),
                  ],
                );
              }
              return snapshot.connectionState == ConnectionState.done
                  ? const Center(child: Text('主机未返回文本内容'))
                  : const Center(child: CircularProgressIndicator());
            },
          ),
        ),
      ),
    );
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
