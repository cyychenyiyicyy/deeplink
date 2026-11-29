import 'dart:collection';
import 'dart:convert';

enum DshRowKind { user, assistant, context, tool, delivery, notice }

class DshTimelineRow {
  const DshTimelineRow({
    required this.id,
    required this.kind,
    this.title = '',
    this.text = '',
    this.reasoning = '',
    this.detail = '',
    this.input = '',
    this.turn = '',
    this.state = '',
    this.files = const [],
    this.images = const [],
  });
  final String id;
  final DshRowKind kind;
  final String title;
  final String text;
  final String reasoning;
  final String detail;
  final String input;
  final String turn;
  final String state;
  final List<DshDeliveredFile> files;
  final List<DshImage> images;

  DshTimelineRow copyWith({
    String? title,
    String? text,
    String? input,
    String? reasoning,
    String? detail,
    String? state,
    List<DshImage>? images,
  }) => DshTimelineRow(
    id: id,
    kind: kind,
    turn: turn,
    files: files,
    title: title ?? this.title,
    text: text ?? this.text,
    detail: detail ?? this.detail,
    input: input ?? this.input,
    reasoning: reasoning ?? this.reasoning,
    state: state ?? this.state,
    images: images ?? this.images,
  );
}

class DshDeliveredFile {
  const DshDeliveredFile(this.path, this.description);
  final String path;
  final String description;
}

/// 远程消息里的一张图片（要再走 session/attachment 取字节）。
class DshImage {
  const DshImage(this.attachmentId, this.mediaType, this.name, this.raw);
  final String attachmentId;
  final String mediaType;
  final String name;
  final Map raw;

  static DshImage? parse(Object? part) {
    if (part is! Map || part['type'] != 'image') return null;
    final attachment = part['attachment'];
    if (attachment is! Map) return null;
    final id = attachment['attachmentId'];
    if (id is! String || id.isEmpty) return null;
    final media = attachment['mediaType'];
    final name = attachment['name'];
    return DshImage(
      id,
      media is String && media.isNotEmpty ? media : 'image/png',
      name is String ? name : '',
      attachment,
    );
  }
}

/// 一条排队中的消息（还没被这一轮消化）。
class DshQueued {
  const DshQueued(this.id, this.text, this.target);
  final String id;
  final String text;
  final String target;

  static DshQueued? parse(Object? value, String target) {
    if (value is! Map) return null;
    final id = value['id'];
    if (id is! String || id.isEmpty) return null;
    final content = value['content'];
    final text = content is List
        ? [
            for (final part in content.whereType<Map>())
              if (part['text'] is String) part['text'] as String,
          ].join(' ')
        : '';
    return DshQueued(id, text.trim(), target);
  }
}

/// 一条计划（todo）。
class DshTodo {
  const DshTodo(this.text, this.done);
  final String text;
  final bool done;

  static DshTodo? parse(Object? value) {
    if (value is String) {
      return value.trim().isEmpty ? null : DshTodo(value.trim(), false);
    }
    if (value is! Map) return null;
    final text =
        value['text'] ?? value['title'] ?? value['content'] ?? value['task'];
    if (text is! String || text.trim().isEmpty) return null;
    final status = value['status'] ?? value['state'];
    final done =
        value['done'] == true ||
        value['completed'] == true ||
        status == 'completed' ||
        status == 'done' ||
        status == 'success';
    return DshTodo(text.trim(), done);
  }
}

class DshTimeline {
  final _journal = SplayTreeMap<int, Map>();
  final _rows = <String, DshTimelineRow>{};
  bool running = false;
  bool hasMore = false;

  /// 主机在会话里设的目标（goal）与计划（plan / todo），显示在输入框上方。
  String? goal;
  bool planMode = false;
  List<DshTodo> todos = const [];

  /// 排队中（还没进这一轮）的消息；顺序就是主机队列的顺序。
  List<DshQueued> queued = const [];
  List<DshQueued> _seededQueued = const [];

  /// 每一轮的开始/结束时间（毫秒），用来算「工作了多久」。
  final turnStarts = <String, int>{};
  final turnEnds = <String, int>{};

  String? _attempt;
  String _turn = '';

  /// 这一轮用了多久；没有开始/结束时间时返回 null。
  Duration? turnDuration(String turn) {
    final start = turnStarts[turn];
    final end = turnEnds[turn];
    if (start == null || end == null || end <= start) return null;
    return Duration(milliseconds: end - start);
  }

  bool isTurnFinished(String turn) => turnEnds.containsKey(turn);

  Iterable<DshTimelineRow> get rows => _rows.values;
  int? get firstSequence => _journal.isEmpty ? null : _journal.firstKey();
  int get latestSequence => _journal.isEmpty ? 0 : _journal.lastKey()!;

  /// 快照里带 projections（主机折叠好的当前值），目标与待办优先从这里读。
  void snapshot(
    List<dynamic> records, {
    required bool hasMore,
    Object? projections,
  }) {
    _seedProjections(projections);
    final incoming = _journalEntries(records);
    if (!hasMore) {
      _journal.clear();
    } else if (incoming.isNotEmpty) {
      final first = incoming.firstKey()!;
      _journal.removeWhere((seq, _) => seq >= first);
    }
    _journal.addAll(incoming);
    this.hasMore = hasMore;
    _replay();
  }

  void prepend(List<dynamic> records, {required bool hasMore}) {
    final older = _journalEntries(records);
    final added = older.entries
        .where((entry) => !_journal.containsKey(entry.key))
        .toList();
    this.hasMore = hasMore && added.isNotEmpty;
    if (added.isEmpty) return;
    final transient = _rows.entries
        .where(
          (item) =>
              item.key.startsWith('stream:') || item.value.state == 'streaming',
        )
        .toList();
    final priorRunning = running;
    final priorAttempt = _attempt;
    _journal.addEntries(added);
    _replay();
    for (final entry in transient) {
      _rows.putIfAbsent(entry.key, () => entry.value);
    }
    running = priorRunning;
    _attempt = priorAttempt;
  }

  Map<String, Object?> toCache() {
    var remaining = 1300000;
    final selected = <Map>[];
    final entries = _journal.values.toList(growable: false);
    for (final item in entries.reversed.take(350)) {
      final size = jsonEncode(item).length;
      if (size > remaining) break;
      selected.add(item);
      remaining -= size;
    }
    return {
      'records': selected.reversed.toList(),
      'hasMore': hasMore || selected.length < entries.length,
    };
  }

  void accept(Object? frame) {
    if (frame is! Map) return;
    if (frame case {'type': 'assistant-stream', 'frame': final Map stream}) {
      switch (stream['type']) {
        case 'start':
          _turn = '${stream['turn'] ?? _turn}';
          _attempt = _step(stream);
          running = true;
        case 'chunk':
          if (_attempt case final attempt?) _chunk(attempt, stream['chunk']);
        case 'end':
          if (stream['outcome'] case {'kind': 'abandoned'}) {
            _discardAttempt(_attempt);
          }
      }
      return;
    }
    final sequence = _event(frame)['seq'];
    if (sequence is! int) return;
    if (_journal.containsKey(sequence)) return;
    _journal[sequence] = frame;
    _reduce(frame);
  }

  void _replay() {
    _rows.clear();
    running = false;
    goal = null;
    planMode = false;
    todos = const [];
    queued = _seededQueued;
    turnStarts.clear();
    turnEnds.clear();
    _attempt = null;
    _turn = '';
    for (final frame in _journal.values) {
      _reduce(frame);
    }
  }

  /// gent/inbox/spliced：排队消息插入/移除。
  void _spliceQueue(Map data) {
    final target = '${data['target'] ?? 'next-turn'}';
    final start = data['start'] is int ? data['start'] as int : 0;
    final removed = data['removedCount'] is int
        ? data['removedCount'] as int
        : 0;
    final list = [...queued];
    if (removed > 0 && list.isNotEmpty) {
      final from = start.clamp(0, list.length);
      final to = (start + removed).clamp(from, list.length);
      list.removeRange(from, to);
    }
    final inserted = data['inserted'];
    if (inserted is List) {
      final at = start.clamp(0, list.length);
      final items = [for (final item in inserted) DshQueued.parse(item, target)]
          .nonNulls;
      list.insertAll(at, items);
    }
    queued = list;
  }

  void _seedProjections(Object? raw) {
    if (raw is! Map) return;
    final values = raw['values'];
    if (values is! Map) return;
    final seededGoal = _goalText({'goal': values['goal']});
    if (seededGoal != null) goal = seededGoal;
    final todosRaw = values['todos'];
    if (todosRaw is List) {
      todos = todosRaw.map(DshTodo.parse).nonNulls.toList(growable: false);
    }
    final inbox = values['inbox'];
    if (inbox is Map) {
      _seededQueued = [];
      for (final target in const ['next-turn', 'next-step']) {
        final list = inbox[target];
        if (list is! List) continue;
        for (final item in list) {
          final queuedItem = DshQueued.parse(item, target);
          if (queuedItem != null) _seededQueued.add(queuedItem);
        }
      }
      queued = _seededQueued;
    }
    final plan = values['plan'];
    if (plan is Map && plan['active'] is bool) {
      planMode = plan['active'] as bool;
    }
  }

  void _reduce(Map frame) {
    final event = _event(frame);
    final data = _map(event['data']) ?? event;
    final view = _map(_map(frame['view'])?['view']);
    final turn = '${data['turn'] ?? _turn}';
    final step = _step(data);
    final seq = event['seq'];
    switch (event['type']) {
      case 'turn/start':
        _turn = turn;
        running = true;
        if (event['time'] case final int time) turnStarts[turn] = time;
      case 'turn/end':
        running = false;
        if (event['time'] case final int time) turnEnds[turn] = time;
        for (final entry in _rows.entries.toList()) {
          if (entry.value.turn != turn) continue;
          if (entry.value.kind == DshRowKind.delivery) {
            _rows.remove(entry.key);
            _rows[entry.key] = entry.value;
          } else if (['running', 'streaming'].contains(entry.value.state)) {
            _rows[entry.key] = entry.value.copyWith(
              state: entry.value.kind == DshRowKind.tool ? 'interrupted' : '',
            );
          }
        }
        if (data['reason']
            case {'kind': 'failed' || 'error'} && final Map reason) {
          final id = 'notice:$seq';
          _rows[id] = DshTimelineRow(
            id: id,
            kind: DshRowKind.notice,
            title: '会话执行失败',
            text: _detail(reason),
          );
        }
      case 'assistant/chunk':
        _chunk(step, data['chunk']);
      case 'assistant/attempt-abandoned':
        _discardAttempt(step);
      case 'user/message' ||
          'assistant/message' ||
          'system/message' ||
          'developer/message':
        final message = _map(data['message']) ?? data;
        final source = _map(message['source']);
        final sourceKind = source?['kind'];
        final kind = switch (event['type']) {
          'assistant/message' => DshRowKind.assistant,
          'user/message' when sourceKind == null || sourceKind == 'user' =>
            DshRowKind.user,
          _ => DshRowKind.context,
        };
        final id = _text(message['id']) ?? 'message:$seq';
        final previous = kind == DshRowKind.assistant
            ? _rows.remove('stream:$step')
            : null;
        final raw = message['content'];
        final text = _content(raw);
        final reasoning = _content(raw, reasoning: true);
        if (text.isEmpty && reasoning.isEmpty && previous == null) {
          // 只有工具调用的助手消息也要把工具行建出来，下面统一处理。
        } else {
          _rows[id] = DshTimelineRow(
            id: id,
            kind: kind,
            turn: turn,
            title: kind == DshRowKind.context
                ? (event['type'] == 'system/message' ? '系统上下文' : '上下文注入')
                : '',
            detail:
                _text(source?['pluginId'] ?? source?['name'] ?? sourceKind) ??
                '',
            text: text.isEmpty ? previous?.text ?? '' : text,
            reasoning: reasoning.isEmpty
                ? previous?.reasoning ?? ''
                : reasoning,
            images: _imagesOf(raw),
          );
        }
        // assistant/message 里的 tool-call part 是工具行的第三个入口：
        // 有些主机的工具调用只出现在这条消息里，不发 tool/call。
        if (event['type'] == 'assistant/message' && raw is List) {
          for (final part in raw.whereType<Map>()) {
            if (!const {
              'tool-call',
              'tool_use',
              'tool_call',
              'toolCall',
            }.contains(part['type'])) {
              continue;
            }
            _tool(
              {
                'callId': part['id'] ?? part['toolCallId'],
                'name': part['name'],
                'arguments': part['input'] ?? part['arguments'],
                'turn': turn,
                'step': step,
              },
              null,
              finished: false,
              turn: turn,
              step: step,
              fallback: '$seq',
            );
          }
        }
      case 'tool/call' || 'tool/result':
        _tool(
          data,
          view,
          finished: event['type'] == 'tool/result',
          turn: turn,
          step: step,
          fallback: '$seq',
        );
      case 'agent/inbox/spliced':
        _spliceQueue(data);
      case 'goal/change':
        goal = _goalText(data);
      case 'plan/mode':
        planMode = data['active'] == true;
      case 'todo/write':
        final raw = data['todos'] ?? data['items'];
        if (raw is List) {
          todos = raw.map(DshTodo.parse).nonNulls.toList(growable: false);
        }
      case 'deliverables/presented':
        _deliveries(data, turn, '$seq');
      case 'context/inject' ||
          'context/injection' ||
          'session/context' ||
          'context/compacted':
        final id = 'context:$seq';
        _rows[id] = DshTimelineRow(
          id: id,
          kind: DshRowKind.context,
          title: '上下文注入',
          text: _content(data['content']).isEmpty
              ? _detail(data)
              : _content(data['content']),
        );
    }
  }

  void _discardAttempt(String? step) {
    if (step == null) return;
    _rows.remove('stream:$step');
    _rows.removeWhere(
      (key, row) =>
          key.startsWith('pending:$step:') && row.state == 'streaming',
    );
  }

  void _chunk(String step, Object? input) {
    if (input is! Map) return;
    final type = input['type'];
    if (type == 'block-end') {
      final block = _map(input['block']);
      if (block == null) return;
      if (const {
        'tool-call',
        'tool_use',
        'tool_call',
      }.contains(block['type'])) {
        final id = _text(block['id'] ?? block['toolCallId']);
        final pending = 'pending:$step:${input['index'] ?? 0}';
        final key = id == null ? pending : 'tool:$id';
        final row = _rows[key] ?? _rows.remove(pending);
        final arguments = block['input'] ?? block['arguments'];
        _rows[key] = DshTimelineRow(
          id: key,
          kind: DshRowKind.tool,
          turn: _turn,
          title: _text(block['name']) ?? row?.title ?? '工具',
          input: arguments == null
              ? row?.input ?? ''
              : _detail(_map(arguments) ?? _parseMap(arguments) ?? arguments),
          state: 'running',
        );
      }
      return;
    }
    if (const {
      'tool-call-delta',
      'tool_call_delta',
      'tool-input-delta',
    }.contains(type)) {
      final id = _text(input['callId'] ?? input['id'] ?? input['toolCallId']);
      final pending = 'pending:$step:${input['index'] ?? 0}';
      final key = id == null ? pending : 'tool:$id';
      final row = _rows[key] ?? (key == pending ? null : _rows.remove(pending));
      if (row != null && row.state != 'streaming') return;
      final fragment =
          input['argumentsDelta'] ??
          input['delta'] ??
          input['text'] ??
          input['arguments'] ??
          input['partialJson'] ??
          '';
      _rows[key] = DshTimelineRow(
        id: key,
        kind: DshRowKind.tool,
        turn: _turn,
        title: _text(input['name'] ?? input['toolName']) ?? row?.title ?? '工具',
        input: '${row?.input ?? ''}$fragment',
        state: 'streaming',
      );
      return;
    }
    final text = input['text'];
    if (text is! String || !['text-delta', 'reasoning-delta'].contains(type)) {
      return;
    }
    final id = 'stream:$step';
    final previous =
        _rows[id] ??
        DshTimelineRow(
          id: id,
          kind: DshRowKind.assistant,
          turn: _turn,
          state: 'streaming',
        );
    _rows[id] = type == 'text-delta'
        ? previous.copyWith(text: previous.text + text)
        : previous.copyWith(reasoning: previous.reasoning + text);
  }

  void _tool(
    Map data,
    Map? view, {
    required bool finished,
    required String turn,
    required String step,
    required String fallback,
  }) {
    final message = _map(data['message']);
    final source = _map(message?['source']);
    final content = message?['content'];
    final blocks = content is List
        ? content.whereType<Map>().toList(growable: false)
        : const <Map>[];
    // 主机可能把工具调用包在 message.content 里（tool-call / tool_use 块），
    // 也可能直接摊在 data 上。两种都要认，认不出来也不能丢行。
    final call = blocks
        .where(
          (block) => const {
            'tool-call',
            'tool_use',
            'tool_call',
            'toolCall',
          }.contains(block['type']),
        )
        .firstOrNull;
    final result = blocks
        .where(
          (block) => const {
            'tool-result',
            'tool_result',
            'toolResult',
          }.contains(block['type']),
        )
        .firstOrNull;
    final id =
        _text(message?['toolCallId']) ??
        _text(source?['callId']) ??
        _text(call?['id']) ??
        _text(result?['toolCallId']) ??
        _text(result?['tool_use_id']) ??
        _text(data['callId'] ?? data['toolCallId'] ?? data['id']);
    final key = 'tool:${id ?? fallback}';
    final name =
        _text(data['name']) ??
        _text(data['toolName']) ??
        _text(call?['name']) ??
        _text(source?['name']);
    final title = name ?? _text(view?['title']) ?? _text(source?['pluginId']);
    final pending = _rows.entries
        .where(
          (entry) =>
              entry.key.startsWith('pending:$step:') &&
              (entry.value.title == title || entry.value.title == '工具'),
        )
        .firstOrNull;
    final previous =
        _rows[key] ?? (pending == null ? null : _rows.remove(pending.key));
    final arguments =
        data['arguments'] ??
        data['input'] ??
        call?['input'] ??
        call?['arguments'] ??
        result?['input'];
    final failure =
        data['isError'] == true ||
        data['error'] != null ||
        message?['isError'] == true ||
        result?['isError'] == true ||
        result?['is_error'] == true ||
        blocks.any((item) => item['isError'] == true);
    final output = finished ? _toolOutput(view, content, data) : '';
    // 参数在线上是 JSON 字符串（tool/call 和 assistant/message 的 tool-call part
    // 都是），能解析就按对象缩进显示。
    final shownArguments = arguments is String
        ? (_parseMap(arguments) ?? arguments)
        : arguments;
    _rows[key] = DshTimelineRow(
      id: key,
      kind: DshRowKind.tool,
      turn: turn,
      title: title ?? previous?.title ?? '工具',
      input: shownArguments == null
          ? previous?.input ?? ''
          : _detail(shownArguments),
      text: finished ? output : previous?.text ?? '',
      images: finished ? _imagesOf(content) : previous?.images ?? const [],
      detail:
          _text(view?['description'] ?? view?['cwd'] ?? data['summary']) ??
          previous?.detail ??
          '',
      state: finished
          ? (failure ? 'failed' : 'complete')
          : (previous?.state == 'complete' || previous?.state == 'failed'
                ? previous!.state
                : 'running'),
    );
    // tool/result 不带工具名，得沿用 tool/call 那一行记下的标题。
    final resolvedName = name ?? previous?.title;
    final toolName = (resolvedName ?? '').toLowerCase();
    if (_looksLikeDelivery(toolName)) {
      final decoded =
          _map(arguments) ??
          _parseMap(arguments) ??
          _map(view?['content']) ??
          _map(result?['output']);
      if (decoded != null) {
        _deliveries({'callId': id, ...decoded}, turn, fallback);
      }
    }
    if (finished && _looksLikeDelivery(toolName)) {
      final fromResult =
          _map(data['result']) ??
          _map(data['output']) ??
          _map(result?['output']);
      if (fromResult != null) {
        _deliveries({'callId': id, ...fromResult}, turn, fallback);
      }
    }
    // write / str_replace_editor create 成功出来的文件也算交付（模型不一定调 present）。
    if (finished && !failure) {
      final created = _createdPath(resolvedName, data, arguments);
      if (created != null) {
        _deliveries(
          {
            'callId': id,
            'files': [
              {'path': created},
            ],
          },
          turn,
          fallback,
        );
      }
    }
    if (finished && failure && id != null) _rows.remove('delivery:$id');
  }

  /// `write`（新建）与 `str_replace_editor create` 成功时新建的文件。
  String? _createdPath(String? name, Map data, Object? arguments) {
    if (name == null) return null;
    final meta = _map(data['meta']);
    final args = _map(arguments) ?? _parseMap(arguments);
    if (name == 'write') {
      if (meta?['operation'] != 'create') return null;
    } else if (name == 'str_replace_editor') {
      if (args?['command'] != 'create') return null;
    } else {
      return null;
    }
    final recorded = meta?['path'];
    final path = recorded is String && recorded.trim().isNotEmpty
        ? recorded
        : args?['file_path'] ?? args?['path'];
    if (path is! String || path.trim().isEmpty) return null;
    return _artifactPath(path) ? path : null;
  }

  /// 名字里带这几个词的工具，参数/结果里的 `files` 当成交付文件。
  bool _looksLikeDelivery(String name) =>
      RegExp(r'present|deliver|artifact|write_file|save_file').hasMatch(name);

  void _deliveries(Map data, String turn, String fallback) {
    final raw =
        data['files'] ?? data['items'] ?? data['paths'] ?? data['artifacts'];
    if (raw is! List) return;
    final files = <String, DshDeliveredFile>{};
    for (final value in raw) {
      final path = value is Map
          ? _text(
              value['path'] ?? value['url'] ?? value['name'] ?? value['file'],
            )
          : _text(value);
      if (path == null) continue;
      files[path] = DshDeliveredFile(
        path,
        value is Map
            ? _text(value['description'] ?? value['summary']) ?? ''
            : '',
      );
    }
    if (files.isEmpty) return;
    final key = 'delivery:${data['callId'] ?? fallback}';
    _rows[key] = DshTimelineRow(
      id: key,
      kind: DshRowKind.delivery,
      title: '交付文件',
      turn: turn,
      files: files.values.toList(),
    );
  }
}

SplayTreeMap<int, Map> _journalEntries(List<dynamic> records) =>
    SplayTreeMap.of({
      for (final record in records.whereType<Map>())
        if (_event(record)['seq'] case final int seq) seq: record,
    });

Map _event(Map frame) => _map(frame['event']) ?? frame;
Map? _map(Object? value) => value is Map ? value : null;
Map? _parseMap(Object? value) {
  if (value is! String) return null;
  try {
    return _map(jsonDecode(value));
  } on FormatException {
    return null;
  }
}

String? _goalText(Map data) {
  if (data['active'] == false || data['removed'] == true) return null;
  final raw = data['goal'] ?? data['text'] ?? data['value'];
  if (raw is String) {
    final text = raw.trim();
    return text.isEmpty ? null : text;
  }
  if (raw is Map) {
    // `goal/change` 带 {goal:{objective,...}}；projections 里是 {goal:{goal:{objective}}}。
    final text =
        raw['objective'] ??
        raw['text'] ??
        raw['title'] ??
        raw['description'] ??
        raw['goal'];
    if (text is String && text.trim().isNotEmpty) return text.trim();
    return null;
  }
  return null;
}

String _step(Map data) => '${data['turn'] ?? '?'}/${data['step'] ?? '?'}';
String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

List<DshImage> _imagesOf(Object? value) {
  if (value is! List) return const [];
  return [for (final part in value) ?DshImage.parse(part)];
}

String _content(Object? value, {bool reasoning = false}) {
  if (value is String) return reasoning ? '' : value;
  if (value is! List) return '';
  return [
    for (final item in value.whereType<Map>())
      if (reasoning && item['type'] == 'reasoning' && item['text'] is String)
        item['text'] as String
      else if (!reasoning)
        switch (item['type']) {
          'text' => _text(item['text']) ?? '',
          'tool-result' ||
          'tool_result' => _content(item['content'] ?? item['text']),
          'tool-call' || 'tool_use' || 'tool_call' => '',
          'file' => '[附件] ${item['name'] ?? item['path'] ?? ''}',
          'image' => '[图片]',
          'reasoning' => '',
          _ => _detail(item),
        },
  ].where((part) => part.isNotEmpty).join('\n\n');
}

String _toolOutput(Map? view, Object? content, Map data) {
  final body = _content(content);
  if (body.isNotEmpty) return body;
  final shown = _content(view?['content']);
  if (shown.isNotEmpty) return shown;
  return _detail(
    data['result'] ?? data['output'] ?? data['error'] ?? view?['output'],
  );
}

String _detail(Object? value) {
  if (value == null) return '';
  final String text;
  if (value is String) {
    text = value;
  } else {
    text = const JsonEncoder.withIndent('  ').convert(value);
  }
  return text.length > 24000 ? '${text.substring(0, 24000)}\n…余下内容已省略' : text;
}

/// 交付文件的扩展名（文档 / 表格 / 图片 / 压缩包 / 音视频 / 网页）。
/// 代码、配置、Markdown、纯文本不算 —— 那些是过程，不是交付物。
const _artifactExtensions = {
  'pdf',
  'doc',
  'docx',
  'xls',
  'xlsx',
  'csv',
  'ppt',
  'pptx',
  'odt',
  'ods',
  'odp',
  'png',
  'jpg',
  'jpeg',
  'gif',
  'webp',
  'bmp',
  'svg',
  'heic',
  'zip',
  'tar',
  'gz',
  '7z',
  'rar',
  'mp3',
  'wav',
  'm4a',
  'mp4',
  'mov',
  'webm',
  'mkv',
  'html',
  'htm',
};

bool _artifactPath(String path) {
  final name = path.split(RegExp(r'[/\\]')).last;
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return false;
  return _artifactExtensions.contains(name.substring(dot + 1).toLowerCase());
}
