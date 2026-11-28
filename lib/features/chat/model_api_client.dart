import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'chat_models.dart';
import 'model_search_turn.dart';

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
    Future<ModelSearchResult> Function(String query)? webSearch,
  }) async* {
    final anthropic = endpoint.protocol == ModelProtocol.anthropic;
    final deepseek = endpoint.id == 'deepseek';
    if (endpoint.isOpenCodeGo && (sessionId == null || sessionId.isEmpty)) {
      throw const ChatApiException('无法获取 OpenCode Go 会话标识。');
    }
    var stopped = false;
    unawaited(abort.then((_) => stopped = true));
    final history = <Map<String, Object?>>[];
    for (final message in messages) {
      history.add({
        'role': message.role.name,
        'content': await _contentFor(message, anthropic: anthropic),
      });
    }
    var offersSearch = webSearch != null;
    var round = 0;
    final searches = <String, ModelSearchResult>{};
    while (!stopped) {
      final maySearch = offersSearch && round < 3;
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
              'messages': history,
              'stream': true,
              if (offersSearch) 'tools': [webSearchTool(anthropic)],
              if (offersSearch && !maySearch)
                'tool_choice': anthropic ? {'type': 'none'} : 'none',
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
      if (offersSearch &&
          round == 0 &&
          [400, 422, 501].contains(response.statusCode)) {
        await response.stream.listen(null).cancel();
        offersSearch = false;
        continue;
      }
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
      final toolTurn = ModelSearchTurn();
      var finished = false;
      await for (final event in _dataEvents(lines)) {
        if (stopped) return;
        if (event == '[DONE]') {
          finished = true;
          break;
        }
        final frame = jsonDecode(event);
        if (frame is! Map<String, dynamic>) {
          throw const ChatApiException('供应商返回了无效的消息。');
        }
        if (frame.containsKey('error') || frame['type'] == 'error') {
          throw const ChatApiException('供应商中断了生成，请重试。');
        }
        if (anthropic) {
          if (frame['type'] == 'message_stop') {
            finished = true;
            break;
          }
          if (offersSearch) toolTurn.anthropicEvent(frame);
          final delta = frame['delta'] ?? frame['content_block'];
          if (delta is Map) {
            final output = _chatDelta(delta, anthropic: true);
            if (output.text.isNotEmpty || output.reasoning.isNotEmpty) {
              yield output;
            }
          }
          continue;
        }
        final choices = frame['choices'];
        if (choices is! List || choices.isEmpty || choices.first is! Map) {
          continue;
        }
        final choice = choices.first as Map;
        if (choice['finish_reason'] case final String reason) {
          toolTurn.stopReason = reason;
          finished = true;
        }
        if (choice['delta'] case final Map delta) {
          if (offersSearch) toolTurn.openAiDelta(delta);
          final output = _chatDelta(delta, anthropic: false);
          if (output.text.isNotEmpty || output.reasoning.isNotEmpty) {
            yield output;
          }
        }
      }
      if (stopped) return;
      if (!finished) throw const ChatApiException('连接提前结束，已收到的内容已保留。');
      final calls = toolTurn.calls;
      if (calls.isEmpty || !offersSearch) return;
      final expected = anthropic ? 'tool_use' : 'tool_calls';
      if (!maySearch ||
          (toolTurn.stopReason != null && toolTurn.stopReason != expected)) {
        return;
      }
      if (calls.any((call) => call.id.isEmpty || call.name.isEmpty) ||
          calls.map((call) => call.id).toSet().length != calls.length) {
        throw const ChatApiException('模型返回的工具调用不完整。');
      }
      final results = <ModelSearchResult>[];
      for (final call in calls) {
        if (stopped) return;
        final query = call.query;
        if (query == null ||
            (searches.length >= 6 && !searches.containsKey(query))) {
          results.add(const ModelSearchResult('搜索参数无效或次数已达到上限。', failed: true));
          continue;
        }
        final result = searches[query] ??= await webSearch!(query);
        results.add(result);
      }
      history.addAll(
        toolTurn.continuation(
          results,
          anthropic: anthropic,
          preserveReasoning: deepseek && effort != ThinkingEffort.none,
        ),
      );
      round++;
    }
  }

  /// 有图片时把内容换成多块结构（OpenAI 用 image_url data URI，Anthropic 用 base64）；
  /// 没有图片就还是纯文本，兼容老供应商。
  Future<Object?> _contentFor(
    ChatMessage message, {
    required bool anthropic,
  }) async {
    if (message.images.isEmpty) return message.text;
    final blocks = <Map<String, Object?>>[];
    for (final path in message.images) {
      try {
        final file = File(path);
        if (!await file.exists()) continue;
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty || bytes.length > 6 * 1024 * 1024) continue;
        final media = path.toLowerCase().endsWith('.png')
            ? 'image/png'
            : path.toLowerCase().endsWith('.webp')
            ? 'image/webp'
            : 'image/jpeg';
        final data = base64Encode(bytes);
        blocks.add(
          anthropic
              ? {
                  'type': 'image',
                  'source': {
                    'type': 'base64',
                    'media_type': media,
                    'data': data,
                  },
                }
              : {
                  'type': 'image_url',
                  'image_url': {'url': 'data:$media;base64,$data'},
                },
        );
      } catch (_) {
        continue;
      }
    }
    if (blocks.isEmpty) return message.text;
    return [
      ...blocks,
      {'type': 'text', 'text': message.text},
    ];
  }

  ChatDelta _chatDelta(Map delta, {required bool anthropic}) {
    final text = delta[anthropic ? 'text' : 'content'];
    final reasoning = anthropic
        ? delta['thinking']
        : delta['reasoning_content'] ?? delta['reasoning'];
    return ChatDelta(
      text: text is String ? text : '',
      reasoning: reasoning is String ? reasoning : '',
    );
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
    if (data.isNotEmpty) yield data.join('\n');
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
