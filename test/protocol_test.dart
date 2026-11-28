import 'dart:async';
import 'dart:convert';

import 'package:deeplink/features/chat/chat_models.dart';
import 'package:deeplink/features/chat/deepseek_client.dart';
import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test(
    'DeepSeek keeps UTF-8 text and reasoning intact across split chunks',
    () async {
      final frames = utf8.encode(
        ': keepalive\r\n\r\n'
        'data: {"choices":[{"delta":{"reasoning_content":"核对"}}]}\r\n\r\n'
        'data: {"choices":[{"delta":{"content":"你好🌙"}}]}\n\n'
        'data: [DONE]\n\n',
      );
      final client = DeepSeekClient(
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
      final client = DeepSeekClient(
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
