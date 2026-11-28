import 'dart:collection';
import 'dart:convert';

const webSearchToolName = 'web_search';

const _description =
    'Search current public web sources when the user asks to search, or when '
    'fresh or verifiable external information is needed. Answer directly for '
    'ordinary conversation and questions that do not need external information.';

const _schema = {
  'type': 'object',
  'properties': {
    'query': {
      'type': 'string',
      'description': 'A concise public web search query',
    },
  },
  'required': ['query'],
};

Map<String, Object> webSearchTool(bool anthropic) => anthropic
    ? {
        'name': webSearchToolName,
        'description': _description,
        'input_schema': _schema,
      }
    : {
        'type': 'function',
        'function': {
          'name': webSearchToolName,
          'description': _description,
          'parameters': _schema,
        },
      };

class ModelSearchResult {
  const ModelSearchResult(this.content, {this.failed = false});
  final String content;
  final bool failed;
}

class ModelToolCall {
  ModelToolCall({this.id = '', this.name = '', Object? input})
    : _initial = input;
  String id;
  String name;
  final Object? _initial;
  final _json = StringBuffer();
  bool _oversized = false;

  void append(Object? fragment) {
    if (fragment is! String || _oversized) return;
    if (_json.length + fragment.length > 16000) {
      _oversized = true;
      return;
    }
    _json.write(fragment);
  }

  Map? get input {
    if (_oversized) return null;
    if (_json.isEmpty && _initial is Map) return _initial;
    try {
      final decoded = jsonDecode(_json.toString());
      return decoded is Map ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  String? get query {
    final value = input?['query'];
    return name == webSearchToolName &&
            value is String &&
            value.trim().isNotEmpty &&
            value.length <= 400
        ? value.trim()
        : null;
  }

  Map<String, Object> get openAi => {
    'id': id,
    'type': 'function',
    'function': {'name': name, 'arguments': jsonEncode(input ?? {})},
  };

  Map<String, Object> get anthropic => {
    'type': 'tool_use',
    'id': id,
    'name': name,
    'input': input ?? {},
  };
}

class ModelSearchTurn {
  final _calls = SplayTreeMap<int, ModelToolCall>();
  final _blocks = SplayTreeMap<int, Map<String, Object?>>();
  final _text = StringBuffer();
  final _reasoning = StringBuffer();
  String? stopReason;

  List<ModelToolCall> get calls => _calls.values.toList(growable: false);

  void openAiDelta(Map delta) {
    if (delta['content'] case final String text) _text.write(text);
    if (delta['reasoning_content'] case final String reasoning) {
      _reasoning.write(reasoning);
    }
    if (delta['tool_calls'] case final List chunks) {
      for (final item in chunks.whereType<Map>()) {
        final index = item['index'];
        if (index is! int || index < 0 || index > 31) continue;
        final call = _calls.putIfAbsent(index, ModelToolCall.new);
        if (item['id'] case final String id) call.id = id;
        if (item['function'] case final Map function) {
          if (function['name'] case final String name) call.name = name;
          call.append(function['arguments']);
        }
      }
    }
  }

  void anthropicEvent(Map frame) {
    final index = frame['index'];
    if (frame case {
      'type': 'message_delta',
      'delta': {'stop_reason': final String reason},
    }) {
      stopReason = reason;
    }
    if (index is! int || index < 0 || index > 127) return;
    if (frame case {
      'type': 'content_block_start',
      'content_block': final Map raw,
    }) {
      final block = Map<String, Object?>.from(raw);
      _blocks[index] = block;
      if (block case {
        'type': 'tool_use',
        'id': final String id,
        'name': final String name,
      }) {
        _calls[index] = ModelToolCall(
          id: id,
          name: name,
          input: block['input'],
        );
      }
    } else if (frame case {
      'type': 'content_block_delta',
      'delta': final Map delta,
    }) {
      final block = _blocks[index];
      if (block == null) return;
      switch (delta['type']) {
        case 'input_json_delta':
          _calls[index]?.append(delta['partial_json']);
        case 'text_delta':
          _append(block, 'text', delta['text']);
        case 'thinking_delta':
          _append(block, 'thinking', delta['thinking']);
        case 'signature_delta':
          _append(block, 'signature', delta['signature']);
      }
    }
  }

  List<Map<String, Object?>> continuation(
    List<ModelSearchResult> results, {
    required bool anthropic,
    required bool preserveReasoning,
  }) {
    final pairs = _calls.values.indexed;
    if (anthropic) {
      return [
        {
          'role': 'assistant',
          'content': [
            for (final entry in _blocks.entries)
              _calls[entry.key]?.anthropic ?? entry.value,
          ],
        },
        {
          'role': 'user',
          'content': [
            for (final (index, call) in pairs)
              {
                'type': 'tool_result',
                'tool_use_id': call.id,
                'content': results[index].content,
                if (results[index].failed) 'is_error': true,
              },
          ],
        },
      ];
    }
    return [
      {
        'role': 'assistant',
        'content': _text.isEmpty ? null : _text.toString(),
        if (preserveReasoning) 'reasoning_content': _reasoning.toString(),
        'tool_calls': [for (final call in _calls.values) call.openAi],
      },
      for (final (index, call) in pairs)
        {
          'role': 'tool',
          'tool_call_id': call.id,
          'content': results[index].content,
        },
    ];
  }

  void _append(Map<String, Object?> block, String field, Object? delta) {
    if (delta is String) block[field] = '${block[field] ?? ''}$delta';
  }
}
