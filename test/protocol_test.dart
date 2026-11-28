import 'dart:async';
import 'dart:convert';

import 'package:deeplink/features/chat/chat_models.dart';
import 'package:deeplink/features/chat/model_api_client.dart';
import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('OpenCode Go loads all public chat models and routes by conversation', () async {
    const go = ModelEndpoint(
      'opencode-go',
      'OpenCode Go',
      'https://opencode.ai/zen/go/v1',
      ModelProtocol.openai,
      catalogId: 'opencode-go',
    );
    final sessions = <String>[];
    final client = ModelApiClient(
      MockClient((request) async {
        if (request.method == 'GET') {
          expect(request.url.path, '/inference/go/v1/models');
          expect(request.headers['authorization'], isNull);
          return http.Response(
            jsonEncode({
              'data': [
                {'id': 'glm-test', 'name': 'GLM', 'type': 'chat'},
                {
                  'id': 'kimi-test',
                  'type': 'chat',
                  'limit': {'context': 200000},
                  'capabilities': {
                    'reasoning': {
                      'effort': ['low', 'high'],
                    },
                  },
                },
                {'id': 'embedding', 'type': 'embedding'},
                {'id': 'decision', 'type': 'decision'},
              ],
            }),
            200,
          );
        }
        expect(request.url.path, '/inference/go/openai/v1/chat/completions');
        expect(request.headers['user-agent'], startsWith('Deeplink/'));
        expect(request.headers['authorization'], 'Bearer example-key');
        sessions.add(request.headers['x-opencode-session']!);
        return http.Response(
          'data: {"choices":[{"delta":{"content":"ok"}}]}\n\ndata: [DONE]\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }),
    );
    final models = await client.listModels('example-key', endpoint: go);
    expect(models.map((model) => model.id), ['glm-test', 'kimi-test']);
    expect(models.last.contextSize, 200000);
    expect(models.last.efforts, [
      ThinkingEffort.none,
      ThinkingEffort.low,
      ThinkingEffort.high,
    ]);
    for (final id in ['conversation-a', 'conversation-a', 'conversation-b']) {
      await client
          .streamReply(
            key: 'example-key',
            endpoint: go,
            modelId: models.first.id,
            sessionId: id,
            effort: ThinkingEffort.none,
            messages: const [
              ChatMessage(role: MessageRole.user, text: 'Hello'),
            ],
            abort: Completer<void>().future,
          )
          .drain<void>();
    }
    expect(sessions, ['conversation-a', 'conversation-a', 'conversation-b']);
  });

  test(
    'Anthropic-compatible APIs retain the configured path and stream thinking',
    () async {
      const endpoint = ModelEndpoint(
        'custom-claude',
        'Messages proxy',
        'https://provider.example.test/tenant/v1/messages',
        ModelProtocol.anthropic,
      );
      final methods = <String>[];
      final client = ModelApiClient(
        MockClient((request) async {
          methods.add(request.method);
          expect(request.headers['x-api-key'], 'test-key');
          expect(request.headers['anthropic-version'], '2023-06-01');
          expect(request.headers['authorization'], isNull);
          expect(request.followRedirects, isFalse);
          if (request.method == 'GET') {
            expect(request.url.path, '/tenant/v1/models');
            return http.Response(
              '{"data":[{"id":"claude-test","display_name":"Claude Test"}]}',
              200,
            );
          }
          expect(request.url.path, '/tenant/v1/messages');
          final body = jsonDecode(request.body) as Map;
          expect(body['thinking'], {'type': 'adaptive'});
          expect(body['output_config'], {'effort': 'high'});
          expect(body['max_tokens'], greaterThan(0));
          return http.Response(
            'event: content_block_delta\n'
            'data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"checking"}}\n\n'
            'data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"ready"}}\n\n'
            'data: {"type":"message_stop"}\n\n',
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );
      final models = await client.listModels(
        'test-key',
        endpoint: endpoint,
        catalog: const [
          ModelOption('claude-test', 'Claude', [
            ThinkingEffort.none,
            ThinkingEffort.high,
          ], contextSize: 1000),
        ],
      );
      expect(models.single.name, 'Claude Test');
      expect(models.single.contextSize, 1000);
      expect(models.single.efforts.last, ThinkingEffort.high);
      final deltas = await client
          .streamReply(
            key: 'test-key',
            endpoint: endpoint,
            modelId: models.single.id,
            effort: models.single.efforts.last,
            messages: const [
              ChatMessage(role: MessageRole.user, text: 'Hello'),
            ],
            abort: Completer<void>().future,
          )
          .toList();
      expect(methods, ['GET', 'POST']);
      expect(deltas.first.reasoning, 'checking');
      expect(deltas.last.text, 'ready');
    },
  );

  test(
    'Custom OpenAI endpoints send a bearer key and omit the default effort',
    () async {
      final client = ModelApiClient(
        MockClient((request) async {
          expect(request.url.path, '/api/v1/chat/completions');
          expect(request.headers['authorization'], 'Bearer custom-key');
          final body = jsonDecode(request.body) as Map;
          expect(body['model'], 'custom-model');
          expect(body.containsKey('reasoning_effort'), isFalse);
          return http.Response(
            'data: {"choices":[{"delta":{"content":"answer"},"finish_reason":"stop"}]}\n\n',
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }),
      );
      final reply = await client
          .streamReply(
            key: 'custom-key',
            endpoint: const ModelEndpoint(
              'test',
              'Custom',
              'https://provider.example.test/api/v1/',
              ModelProtocol.openai,
            ),
            modelId: 'custom-model',
            effort: ThinkingEffort.none,
            messages: const [
              ChatMessage(role: MessageRole.user, text: 'Hello'),
            ],
            abort: Completer<void>().future,
          )
          .single;
      expect(reply.text, 'answer');
    },
  );

  test(
    'DeepSeek keeps UTF-8 text and reasoning intact across split chunks',
    () async {
      final frames = utf8.encode(
        ': keepalive\r\n\r\n'
        'data: {"choices":[{"delta":{"reasoning_content":"核对"}}]}\r\n\r\n'
        'data: {"choices":[{"delta":{"content":"你好🌙"}}]}\n\n'
        'data: [DONE]\n\n',
      );
      final client = ModelApiClient(
        MockClient.streaming((request, bytes) async {
          expect(
            request.url,
            Uri.parse('https://api.deepseek.com/chat/completions'),
          );
          expect(request.followRedirects, isFalse);
          final body = jsonDecode(await utf8.decoder.bind(bytes).join()) as Map;
          expect(body['reasoning_effort'], 'high');
          expect(body['messages'], [
            {'role': 'user', 'content': '你好'},
          ]);
          return http.StreamedResponse(
            Stream.fromIterable(frames.map((byte) => [byte])),
            200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'},
          );
        }),
      );

      final result = await client
          .streamReply(
            key: 'mock-key',
            modelId: 'deepseek-flash',
            effort: ThinkingEffort.high,
            messages: const [ChatMessage(role: MessageRole.user, text: '你好')],
            abort: Completer<void>().future,
          )
          .toList();
      expect(result.map((delta) => delta.reasoning).join(), '核对');
      expect(result.map((delta) => delta.text).join(), '你好🌙');
    },
  );

  test(
    'DeepSeek signals a truncated stream after preserving received text',
    () async {
      final client = ModelApiClient(
        MockClient(
          (request) async => http.Response(
            'data: {"choices":[{"delta":{"content":"partial"}}]}\n\n',
            200,
            headers: {'content-type': 'text/event-stream'},
          ),
        ),
      );
      final stream = client.streamReply(
        key: 'mock-key',
        modelId: 'deepseek-flash',
        effort: ThinkingEffort.none,
        messages: const [ChatMessage(role: MessageRole.user, text: '继续')],
        abort: Completer<void>().future,
      );
      await expectLater(
        stream,
        emitsInOrder([
          isA<ChatDelta>().having((delta) => delta.text, 'text', 'partial'),
          emitsError(isA<ChatApiException>()),
          emitsDone,
        ]),
      );
    },
  );

  test('DSH exchanges a launch token and uses the gateway envelope on the same origin', () async {
    final client = DshClient(
      MockClient((request) async {
        expect(request.url.host, 'dsh.example.test');
        expect(request.followRedirects, isFalse);
        if (request.method == 'GET') {
          expect(request.url.queryParameters, {'token': 'sample-token'});
          return http.Response(
            '',
            303,
            headers: {
              'location': 'https://other.example.test/',
              'set-cookie': 'dsh-auth-test=mock-cookie; HttpOnly; Path=/',
            },
          );
        }
        expect(request.url.path, '/api/session/list');
        expect(request.headers['cookie'], 'dsh-auth-test=mock-cookie');
        expect(request.url.hasQuery, isFalse);
        final message = jsonDecode(request.body) as Map;
        expect(message['payload'], {
          'args': {'_request': {}},
        });
        return http.Response(
          jsonEncode({
            'type': 'server-response',
            'rpcId': message['rpcId'],
            'result': {
              'ok': true,
              'value': {
                'items': [
                  {
                    'sessionId': 's1',
                    'running': true,
                    'projections': {
                      'values': {'title': '来自主机', 'workspaceId': 'w1'},
                    },
                  },
                  {'sessionId': ''},
                ],
              },
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    final connection = await client.connect(
      address: 'https://dsh.example.test',
      launchToken: 'sample-token',
    );
    final sessions = await client.listSessions(connection);
    expect(sessions.single.title, '来自主机');
    expect(sessions.single.workspace, 'w1');
    expect(sessions.single.running, isTrue);
  });

  test(
    'DSH requires an HTTPS origin before sending the launch token',
    () async {
      final client = DshClient(
        MockClient((_) => throw StateError('Unexpected network request')),
      );
      await expectLater(
        client.connect(
          address: 'http://dsh.example.test',
          launchToken: 'sample-token',
        ),
        throwsA(isA<DshException>()),
      );
    },
  );
}
