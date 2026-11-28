import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'chat_models.dart';

class ChatApiException implements Exception {
  const ChatApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
}

class ChatDelta {
  const ChatDelta({this.text = '', this.reasoning = ''});
  final String text;
  final String reasoning;
}

class ModelApiClient {
  ModelApiClient(this._http);

  final http.Client _http;
  static const _connectTimeout = Duration(seconds: 30);
  static const _idleTimeout = Duration(seconds: 90);

  Map<String, String> _authorization(ModelEndpoint endpoint, String key) =>
      endpoint.protocol == ModelProtocol.anthropic
      ? {'x-api-key': key, 'anthropic-version': '2023-06-01'}
      : {'Authorization': 'Bearer $key'};

  Future<List<ModelOption>> listModels(
    String key, {
    ModelEndpoint endpoint = ModelEndpoint.deepSeek,
    List<ModelOption> catalog = const [],
  }) async {
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      'GET',
      endpoint.isOpenCodeGo
          ? Uri.https('opencode.ai', '/inference/go/v1/models')
          : endpoint.url('models'),
      abortTrigger: abort.future,
    )..followRedirects = false;
    if (!endpoint.isOpenCodeGo) {
      request.headers.addAll(_authorization(endpoint, key));
    }
    final String body;
    try {
      final response = await _http.send(request).timeout(_connectTimeout);
      _checkStatus(response, endpoint.name);
      body = await response.stream.bytesToString().timeout(_connectTimeout);
    } finally {
      abort.complete();
    }
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic> || decoded['data'] is! List) {
      throw const ChatApiException('供应商返回的模型列表格式有误。');
    }
    final metadata = {for (final model in catalog) model.id: model};
    final models = <String, ModelOption>{};
    for (final entry in decoded['data'] as List) {
      if (entry is! Map<String, dynamic> || entry['id'] is! String) continue;
      if (endpoint.isOpenCodeGo &&
          entry['type'] is String &&
          entry['type'] != 'chat') {
        continue;
      }
      final id = entry['id'] as String;
      final name = entry['name'] ?? entry['display_name'];
      final effort = entry['effort'];
      final capabilities = entry['capabilities'];
      final reasoning = capabilities is Map ? capabilities['reasoning'] : null;
      final levels = reasoning is Map
          ? reasoning['effort']
          : effort is Map
          ? effort['supported_levels']
          : null;
      final limits = entry['limit'];
      final context =
          entry['context_window'] ?? (limits is Map ? limits['context'] : null);
      models[id] = ModelOption(
        id,
        name is String && name.isNotEmpty ? name : metadata[id]?.name ?? id,
        levels is! List
            ? metadata[id]?.efforts ?? const [ThinkingEffort.none]
            : [
                ThinkingEffort.none,
                for (final value in ThinkingEffort.values.skip(1))
                  if (levels.contains(value.name)) value,
              ],
        contextSize: context is int ? context : metadata[id]?.contextSize,
      );
    }
    if (models.isEmpty) throw const ChatApiException('该 API Key 未返回可用模型。');
    return models.values.toList(growable: false);
  }

  Stream<ChatDelta> streamReply({
    required String key,
    required String modelId,
    required ThinkingEffort effort,
    required List<ChatMessage> messages,
    required Future<void> abort,
    ModelEndpoint endpoint = ModelEndpoint.deepSeek,
    String? sessionId,
    String? searchEvidence,
  }) async* {
    final anthropic = endpoint.protocol == ModelProtocol.anthropic;
    final deepseek = endpoint.id == 'deepseek';
    if (endpoint.isOpenCodeGo && (sessionId == null || sessionId.isEmpty)) {
      throw const ChatApiException('无法获取 OpenCode Go 会话标识。');
    }
    final request =
        http.AbortableRequest(
            'POST',
            endpoint.url(anthropic ? 'messages' : 'chat/completions'),
            abortTrigger: abort,
          )
          ..followRedirects = false
          ..headers.addAll({
            ..._authorization(endpoint, key),
            'Content-Type': 'application/json; charset=utf-8',
            'Accept': 'text/event-stream',
            if (endpoint.isOpenCodeGo) ...{
              'User-Agent': 'Deeplink/0.2',
              'x-opencode-session': sessionId!,
            },
          })
          ..body = jsonEncode({
            'model': modelId,
            'messages': [
              if (!anthropic && searchEvidence != null)
                {'role': 'system', 'content': searchEvidence},
              for (final message in messages)
                {'role': message.role.name, 'content': message.text},
            ],
            'stream': true,
            if (anthropic && searchEvidence != null) 'system': searchEvidence,
            if (anthropic) 'max_tokens': 8192,
            if (anthropic && effort != ThinkingEffort.none) ...{
              'thinking': {'type': 'adaptive'},
              'output_config': {'effort': effort.name},
            },
            if (!anthropic &&
                endpoint.catalogId == 'openrouter' &&
                effort != ThinkingEffort.none)
              'reasoning': {'effort': effort.name},
            if (!anthropic &&
                endpoint.catalogId != 'openrouter' &&
                (deepseek || effort != ThinkingEffort.none))
              'reasoning_effort': effort.name,
          });
    final response = await _http.send(request).timeout(_connectTimeout);
    _checkStatus(response, endpoint.name);
    if (!(response.headers['content-type'] ?? '').toLowerCase().startsWith(
      'text/event-stream',
    )) {
      await response.stream.listen(null).cancel();
      throw const ChatApiException('供应商没有返回流式回复。');
    }
    final lines = response.stream
        .timeout(_idleTimeout)
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    var finished = false;
    await for (final event in _dataEvents(lines)) {
      if (event == '[DONE]') return;
      final frame = jsonDecode(event);
      if (frame is! Map<String, dynamic>) {
        throw const ChatApiException('供应商返回了无效的消息。');
      }
      if (frame.containsKey('error') || frame['type'] == 'error') {
        throw const ChatApiException('供应商中断了生成，请重试。');
      }
      if (anthropic) {
        if (frame['type'] == 'message_stop') return;
        final delta = frame['delta'] ?? frame['content_block'];
        if (delta is Map) {
          final text = delta['text'];
          final thinking = delta['thinking'];
          if (text is String || thinking is String) {
            yield ChatDelta(
              text: text is String ? text : '',
              reasoning: thinking is String ? thinking : '',
            );
          }
        }
        continue;
      }
      final choices = frame['choices'];
      if (choices is! List || choices.isEmpty || choices.first is! Map) {
        continue;
      }
      final choice = choices.first as Map;
      if (choice['finish_reason'] is String) finished = true;
      final delta = choice['delta'];
      if (delta is! Map) continue;
      final text = delta['content'];
      final reasoning = delta['reasoning_content'] ?? delta['reasoning'];
      if (text is String || reasoning is String) {
        yield ChatDelta(
          text: text is String ? text : '',
          reasoning: reasoning is String ? reasoning : '',
        );
      }
    }
    if (!finished) throw const ChatApiException('连接提前结束，已收到的内容已保留。');
  }

  Stream<String> _dataEvents(Stream<String> lines) async* {
    final data = <String>[];
    await for (final line in lines) {
      if (line.isEmpty) {
        if (data.isNotEmpty) {
          yield data.join('\n');
          data.clear();
        }
      } else if (line == 'data' || line.startsWith('data:')) {
        final value = line.length <= 5 ? '' : line.substring(5);
        data.add(value.startsWith(' ') ? value.substring(1) : value);
      }
    }
  }

  void _checkStatus(http.StreamedResponse response, String provider) {
    final status = response.statusCode;
    if (status >= 200 && status < 300) return;
    unawaited(response.stream.listen(null, onError: (Object _) {}).cancel());
    throw ChatApiException(switch (status) {
      401 || 403 => '$provider 拒绝了此 API Key。请在设置中核对。',
      402 => '$provider 账户余额不足。',
      429 => '发送过于频繁，请稍后重试。',
      400 || 422 => '$provider 无法处理请求。请检查模型或参数后重试。',
      >= 500 => '$provider 服务暂时不可用（HTTP $status）。',
      _ => '$provider 请求失败（HTTP $status）。',
    }, statusCode: status);
  }
}
