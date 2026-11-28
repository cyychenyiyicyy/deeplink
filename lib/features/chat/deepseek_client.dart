import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'chat_models.dart';

class ChatApiException implements Exception {
  const ChatApiException(this.message);
  final String message;
}

class ChatDelta {
  const ChatDelta({this.text = '', this.reasoning = ''});
  final String text;
  final String reasoning;
}

class DeepSeekClient {
  DeepSeekClient(this._http);

  final http.Client _http;
  static const _host = 'api.deepseek.com';
  static const _connectTimeout = Duration(seconds: 30);
  static const _idleTimeout = Duration(seconds: 90);

  Future<List<ModelOption>> listModels(String key) async {
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(
            'GET',
            Uri.https(_host, '/models'),
            abortTrigger: abort.future,
          )
          ..followRedirects = false
          ..headers['Authorization'] = 'Bearer $key';
    final String body;
    try {
      final response = await _http.send(request).timeout(_connectTimeout);
      _checkStatus(response);
      body = await response.stream.bytesToString().timeout(_connectTimeout);
    } finally {
      abort.complete();
    }
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic> || decoded['data'] is! List) {
      throw const ChatApiException('DeepSeek 返回的模型列表格式有误。');
    }
    final models = <String, ModelOption>{};
    for (final entry in decoded['data'] as List) {
      if (entry is! Map<String, dynamic> || entry['id'] is! String) continue;
      final id = entry['id'] as String;
      final name = entry['name'];
      final effort = entry['effort'];
      final levels = effort is Map ? effort['supported_levels'] : null;
      models[id] = ModelOption(
        id,
        name is String && name.isNotEmpty ? name : id,
        [
          ThinkingEffort.none,
          if (levels is List)
            for (final value in ThinkingEffort.values.skip(1))
              if (levels.contains(value.name)) value,
        ],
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
  }) async* {
    final request =
        http.AbortableRequest(
            'POST',
            Uri.https(_host, '/chat/completions'),
            abortTrigger: abort,
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer $key',
            'Content-Type': 'application/json; charset=utf-8',
            'Accept': 'text/event-stream',
          })
          ..body = jsonEncode({
            'model': modelId,
            'messages': [
              for (final message in messages)
                {'role': message.role.name, 'content': message.text},
            ],
            'stream': true,
            'reasoning_effort': effort.name,
          });
    final response = await _http.send(request).timeout(_connectTimeout);
    _checkStatus(response);
    if (!(response.headers['content-type'] ?? '').toLowerCase().startsWith(
      'text/event-stream',
    )) {
      await response.stream.listen(null).cancel();
      throw const ChatApiException('DeepSeek 没有返回流式回复。');
    }
    final lines = response.stream
        .timeout(_idleTimeout)
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final event in _dataEvents(lines)) {
      if (event == '[DONE]') return;
      final frame = jsonDecode(event);
      if (frame is! Map<String, dynamic>) {
        throw const ChatApiException('DeepSeek 返回了无效的消息。');
      }
      if (frame.containsKey('error')) {
        throw const ChatApiException('DeepSeek 中断了生成，请重试。');
      }
      final choices = frame['choices'];
      if (choices is! List || choices.isEmpty || choices.first is! Map) {
        continue;
      }
      final delta = (choices.first as Map)['delta'];
      if (delta is! Map) continue;
      final text = delta['content'];
      final reasoning = delta['reasoning_content'];
      if (text is String || reasoning is String) {
        yield ChatDelta(
          text: text is String ? text : '',
          reasoning: reasoning is String ? reasoning : '',
        );
      }
    }
    throw const ChatApiException('连接提前结束，已收到的内容已保留。');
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

  void _checkStatus(http.StreamedResponse response) {
    final status = response.statusCode;
    if (status >= 200 && status < 300) return;
    unawaited(response.stream.listen(null, onError: (Object _) {}).cancel());
    throw ChatApiException(switch (status) {
      401 || 403 => 'DeepSeek 拒绝了此 API Key。请在设置中核对。',
      402 => 'DeepSeek 账户余额不足。',
      429 => '发送过于频繁，请稍后重试。',
      400 || 422 => 'DeepSeek 无法处理请求。请检查模型或缩短消息后重试。',
      >= 500 => 'DeepSeek 服务暂时不可用（HTTP $status）。',
      _ => 'DeepSeek 请求失败（HTTP $status）。',
    });
  }
}
