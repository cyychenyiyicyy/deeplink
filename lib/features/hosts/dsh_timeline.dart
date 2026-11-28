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

  DshTimelineRow copyWith({
    String? title,
    String? text,
    String? input,
    String? reasoning,
    String? detail,
    String? state,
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
  );
}

class DshDeliveredFile {
  const DshDeliveredFile(this.path, this.description);
  final String path;
  final String description;
}

class DshTimeline {
  final _journal = SplayTreeMap<int, Map>();
  final _rows = <String, DshTimelineRow>{};
  bool running = false;
  bool hasMore = false;
  String? _attempt;
  String _turn = '';

  Iterable<DshTimelineRow> get rows => _rows.values.where(
    (row) => row.kind != DshRowKind.delivery || !running || row.turn != _turn,
  );
  int? get firstSequence => _journal.isEmpty ? null : _journal.firstKey();
  int get latestSequence => _journal.isEmpty ? 0 : _journal.lastKey()!;

  void snapshot(List<dynamic> records, {required bool hasMore}) {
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
    _attempt = null;
    _turn = '';
    for (final frame in _journal.values) {
      _reduce(frame);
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
      case 'turn/end':
        running = false;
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
        if (text.isEmpty && reasoning.isEmpty && previous == null) return;
        _rows[id] = DshTimelineRow(
          id: id,
          kind: kind,
          turn: turn,
          title: kind == DshRowKind.context
              ? (event['type'] == 'system/message' ? '系统上下文' : '上下文注入')
              : '',
          detail:
              _text(source?['pluginId'] ?? source?['name'] ?? sourceKind) ?? '',
          text: text.isEmpty ? previous?.text ?? '' : text,
          reasoning: reasoning.isEmpty ? previous?.reasoning ?? '' : reasoning,
        );
      case 'tool/call' || 'tool/result':
        _tool(
          data,
          view,
          finished: event['type'] == 'tool/result',
          turn: turn,
          step: step,
          fallback: '$seq',
        );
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
    if (type == 'tool-call-delta') {
      final id = _text(input['callId'] ?? input['id']);
      final pending = 'pending:$step:${input['index'] ?? 0}';
      final key = id == null ? pending : 'tool:$id';
      final row = _rows[key] ?? (key == pending ? null : _rows.remove(pending));
      if (row != null && row.state != 'streaming') return;
      _rows[key] = DshTimelineRow(
        id: key,
        kind: DshRowKind.tool,
        turn: _turn,
        title: _text(input['name'] ?? input['toolName']) ?? row?.title ?? '工具',
        input:
            '${row?.input ?? ''}${input['argumentsDelta'] ?? input['delta'] ?? input['text'] ?? ''}',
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
    final id = _text(source?['callId']) ?? _text(data['callId'] ?? data['id']);
    final key = 'tool:${id ?? fallback}';
    final title = _text(view?['title'] ?? data['name'] ?? data['toolName']);
    final pending = _rows.entries
        .where(
          (entry) =>
              entry.key.startsWith('pending:$step:') &&
              (entry.value.title == title || entry.value.title == '工具'),
        )
        .firstOrNull;
    final previous =
        _rows[key] ?? (pending == null ? null : _rows.remove(pending.key));
    final arguments = data['arguments'] ?? data['input'];
    final content = message?['content'];
    final failure =
        data['isError'] == true ||
        data['error'] != null ||
        message?['isError'] == true ||
        content is List &&
            content.whereType<Map>().any((item) => item['isError'] == true);
    final output = finished ? _toolOutput(view, content, data) : '';
    _rows[key] = DshTimelineRow(
      id: key,
      kind: DshRowKind.tool,
      turn: turn,
      title: title ?? previous?.title ?? '工具',
      input: arguments == null ? previous?.input ?? '' : _detail(arguments),
      text: finished ? output : previous?.text ?? '',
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
    final name = _text(data['name'] ?? data['toolName']) ?? '';
    if (!finished && name.split(RegExp(r'[:/._-]+')).last == 'present') {
      final decoded = _map(arguments) ?? _parseMap(arguments);
      if (decoded != null) {
        _deliveries({'callId': id, 'files': decoded['files']}, turn, fallback);
      }
    }
    if (finished && failure && id != null) _rows.remove('delivery:$id');
  }

  void _deliveries(Map data, String turn, String fallback) {
    final raw = data['files'];
    if (raw is! List) return;
    final files = <String, DshDeliveredFile>{};
    for (final value in raw) {
      final path = value is Map
          ? _text(value['path'] ?? value['url'])
          : _text(value);
      if (path == null) continue;
      files[path] = DshDeliveredFile(
        path,
        value is Map ? _text(value['description']) ?? '' : '',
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

String _step(Map data) => '${data['turn'] ?? '?'}/${data['step'] ?? '?'}';
String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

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
          'tool-result' => _content(item['content']),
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
