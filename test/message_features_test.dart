import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:deeplink/data/session_store.dart';
import 'package:deeplink/features/chat/chat_models.dart';
import 'package:deeplink/features/chat/model_api_client.dart';
import 'package:deeplink/features/chat/model_search_turn.dart';
import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:deeplink/features/hosts/dsh_timeline.dart';
import 'package:deeplink/features/hosts/workspace_files.dart';
import 'package:deeplink/features/messages/message_content.dart';
import 'package:deeplink/features/search/web_search.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

Map<String, Object?> dshEvent(
  int seq,
  String type,
  Map<String, Object?> data,
) => {
  'type': 'event',
  'event': {'seq': seq, 'type': type, 'data': data},
};

String sseFrames(List<Map<String, Object?>> frames) => [
  for (final frame in frames) 'data: ${jsonEncode(frame)}\n\n',
  'data: [DONE]\n\n',
].join();

void main() {
  test('remote timeline groups tool results, context, delivery and replay', () {
    final timeline = DshTimeline();
    timeline.accept(dshEvent(1, 'turn/start', {'turn': 1}));
    timeline.accept(
      dshEvent(2, 'user/message', {
        'message': {
          'id': 'context',
          'source': {'kind': 'plugin', 'pluginId': 'example'},
          'content': [
            {'type': 'text', 'text': '**Context**'},
          ],
        },
      }),
    );
    timeline.accept(
      dshEvent(3, 'assistant/chunk', {
        'turn': 1,
        'step': 1,
        'chunk': {
          'type': 'tool-call-delta',
          'id': 'tool-1',
          'name': 'custom_mcp_tool',
          'argumentsDelta': '{',
        },
      }),
    );
    timeline.accept(
      dshEvent(4, 'tool/call', {
        'turn': 1,
        'step': 1,
        'callId': 'tool-1',
        'name': 'custom_mcp_tool',
        'arguments': {'path': 'report.md'},
      }),
    );
    timeline.accept(
      dshEvent(5, 'tool/result', {
        'turn': 1,
        'step': 1,
        'message': {
          'source': {'callId': 'tool-1'},
          'content': [
            {
              'type': 'tool-result',
              'isError': true,
              'content': [
                {'type': 'text', 'text': 'permission denied'},
              ],
            },
          ],
        },
      }),
    );
    timeline.accept(
      dshEvent(6, 'deliverables/presented', {
        'turn': 1,
        'callId': 'delivery-1',
        'files': [
          {'path': 'report.md', 'description': 'Report'},
        ],
      }),
    );
    expect(
      timeline.rows
          .where((row) => row.kind == DshRowKind.delivery)
          .single
          .files
          .single
          .path,
      'report.md',
    );
    timeline.accept(
      dshEvent(7, 'assistant/message', {
        'turn': 1,
        'step': 2,
        'message': {
          'id': 'answer',
          'content': [
            {'type': 'text', 'text': 'Done'},
          ],
        },
      }),
    );
    timeline.accept(dshEvent(8, 'turn/end', {'turn': 1}));
    final tools = timeline.rows.where((row) => row.kind == DshRowKind.tool);
    expect(tools.single.title, 'custom_mcp_tool');
    expect(tools.single.state, 'failed');
    expect(tools.single.input, contains('report.md'));
    expect(tools.single.text, 'permission denied');
    expect(timeline.rows.first.kind, DshRowKind.context);
    expect(timeline.rows.last.files.single.path, 'report.md');
    final saved = timeline.toCache();
    final loaded = DshTimeline()
      ..snapshot(saved['records'] as List, hasMore: false);
    loaded.snapshot([
      dshEvent(7, 'assistant/message', {
        'turn': 1,
        'step': 2,
        'message': {
          'id': 'answer',
          'content': [
            {'type': 'text', 'text': 'Done'},
          ],
        },
      }),
      dshEvent(8, 'turn/end', {'turn': 1}),
    ], hasMore: true);
    expect(
      loaded.rows.map((row) => row.id),
      timeline.rows.map((row) => row.id),
    );
  });

  test(
    'search activity and remote host buckets survive a cache replay',
    () async {
      final store = SessionStore(executor: NativeDatabase.memory());
      addTearDown(store.close);
      final session = ChatSession(
        id: 's',
        updatedAt: DateTime(2026),
        searchEnabled: true,
        messages: const [
          ChatMessage(
            role: MessageRole.assistant,
            searches: [
              SearchActivity(
                backend: SearchBackend.tavily,
                query: 'Test',
                sources: [
                  SearchSource('Source', 'https://example.test', 'summary'),
                ],
              ),
            ],
          ),
        ],
      );
      await store.saveSession(session);
      await store.saveRemoteCache('host-a', 'sessions', {
        'sessions': ['only A'],
      });
      expect((await store.readSessions()).single.searchEnabled, isTrue);
      expect(
        (await store.readSessions())
            .single
            .messages
            .single
            .searches
            .single
            .sources
            .single
            .title,
        'Source',
      );
      expect(await store.readRemoteCache('host-b', 'sessions'), isNull);
      expect(await store.remoteCacheCount(), 1);
      await store.clearRemoteCache();
      expect(await store.remoteCacheCount(), 0);
      expect((await store.readSessions()).single.id, 's');
    },
  );

  test(
    'local search parses Exa SSE and sends Tavily and DeepSeek scoped keys',
    () async {
      final client = WebSearchClient(
        MockClient((request) async {
          expect(request.followRedirects, isFalse);
          final body = jsonDecode(request.body) as Map;
          if (request.url.host == 'mcp.exa.ai') {
            expect(request.headers['authorization'], isNull);
            expect(body['method'], 'tools/call');
            final result = jsonEncode({
              'result': {
                'content': [
                  {
                    'type': 'text',
                    'text': 'Title: Example\nURL: https://example.test\nHighlights: Summary',
                  },
                ],
              },
            });
            return http.Response('data: $result\n\n', 200);
          }
          expect(request.headers['authorization'], 'Bearer mock-search-key');
          expect(body['query'], 'sample');
          expect(
            request.url.path,
            request.url.host.startsWith('api.tavily')
                ? '/search'
                : '/v1/tools/search',
          );
          return http.Response(
            '{"results":[{"url":"https://example.test","title":"Example","content":"Summary"}]}',
            200,
          );
        }),
      );
      for (final backend in SearchBackend.values) {
        final sources = await client.search(
          backend,
          'sample',
          abort: Completer<void>().future,
          key: backend == SearchBackend.exa ? null : 'mock-search-key',
        );
        expect(sources.single.snippet, 'Summary');
      }
    },
  );

  testWidgets('Markdown and LaTeX render with collapsed secondary reasoning', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                MessageReasoning('内部 **小字**', streaming: false),
                MessageContent(
                  r'# 正文'
                  '\n\n'
                  r'方程 $x^2 + y^2$',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('正文', findRichText: true), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == 'Math',
      ),
      findsOneWidget,
    );
    expect(find.text('内部 小字', findRichText: true), findsNothing);
    await tester.tap(find.text('思考过程', findRichText: true));
    await tester.pump();
    expect(find.text('内部 小字', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
    'search stays off unless the model asks, and runs once it does',
    () async {
      final bodies = <Map<String, dynamic>>[];
      final queries = <String>[];
      ModelApiClient build({required bool answerDirectly}) => ModelApiClient(
        MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          bodies.add(body);
          if (answerDirectly || bodies.length > 1) {
            return http.Response(
              sseFrames([
                {
                  'choices': [
                    {
                      'index': 0,
                      'delta': {'content': answerDirectly ? '直接回答。' : '检索后回答。'},
                      'finish_reason': 'stop',
                    },
                  ],
                },
              ]),
              200,
              headers: {'content-type': 'text/event-stream; charset=utf-8'},
            );
          }
          return http.Response(
            sseFrames([
              {
                'choices': [
                  {
                    'index': 0,
                    'delta': {
                      'tool_calls': [
                        {
                          'index': 0,
                          'id': 'call_a',
                          'type': 'function',
                          'function': {
                            'name': 'web_search',
                            'arguments': '{"query":',
                          },
                        },
                      ],
                    },
                  },
                ],
              },
              {
                'choices': [
                  {
                    'index': 0,
                    'delta': {
                      'tool_calls': [
                        {
                          'index': 0,
                          'function': {'arguments': '"flutter 3.50 发布"}'},
                        },
                      ],
                    },
                  },
                ],
              },
              {
                'choices': [
                  {'index': 0, 'delta': {}, 'finish_reason': 'tool_calls'},
                ],
              },
            ]),
            200,
            headers: {'content-type': 'text/event-stream; charset=utf-8'},
          );
        }),
      );

      Future<String> run(ModelApiClient client, {required bool search}) async {
        final text = StringBuffer();
        await for (final delta in client.streamReply(
          key: 'k',
          modelId: 'deepseek-chat',
          effort: ThinkingEffort.none,
          messages: const [ChatMessage(role: MessageRole.user, text: '今天几号')],
          abort: Completer<void>().future,
          webSearch: search
              ? (query) async {
                  queries.add(query);
                  return const ModelSearchResult('来源：https://example.test');
                }
              : null,
        )) {
          text.write(delta.text);
        }
        return text.toString();
      }

      expect(await run(build(answerDirectly: true), search: false), '直接回答。');
      expect(bodies.single['tools'], isNull);
      expect(queries, isEmpty);

      bodies.clear();
      expect(await run(build(answerDirectly: true), search: true), '直接回答。');
      expect(
        (bodies.single['tools'] as List).single,
        containsPair('type', 'function'),
      );
      expect(queries, isEmpty, reason: '模型没调用工具就不该搜索');

      bodies.clear();
      expect(await run(build(answerDirectly: false), search: true), '检索后回答。');
      expect(queries, ['flutter 3.50 发布']);
      expect(bodies, hasLength(2));
      final messages = bodies.last['messages'] as List;
      final assistant = messages[messages.length - 2] as Map;
      final tool = messages.last as Map;
      expect(
        (assistant['tool_calls'] as List).single,
        containsPair('id', 'call_a'),
      );
      expect(tool['role'], 'tool');
      expect(tool['tool_call_id'], 'call_a');
      expect(tool['content'], contains('https://example.test'));
    },
  );

  test('Anthropic tool_use blocks fold into a continuation', () {
    final turn = ModelSearchTurn()
      ..anthropicEvent({
        'type': 'content_block_start',
        'index': 0,
        'content_block': {'type': 'text', 'text': ''},
      })
      ..anthropicEvent({
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': '让我查一下'},
      })
      ..anthropicEvent({
        'type': 'content_block_start',
        'index': 1,
        'content_block': {
          'type': 'tool_use',
          'id': 'toolu_1',
          'name': 'web_search',
          'input': {},
        },
      })
      ..anthropicEvent({
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'input_json_delta', 'partial_json': '{"query":'},
      })
      ..anthropicEvent({
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'input_json_delta', 'partial_json': '"深圳 天气"}'},
      })
      ..anthropicEvent({
        'type': 'message_delta',
        'delta': {'stop_reason': 'tool_use'},
      });

    expect(turn.stopReason, 'tool_use');
    expect(turn.calls.single.query, '深圳 天气');
    final continuation = turn.continuation(
      [const ModelSearchResult('晴，26 度', failed: true)],
      anthropic: true,
      preserveReasoning: false,
    );
    final assistant = continuation.first;
    final blocks = assistant['content'] as List;
    expect((blocks[0] as Map)['text'], '让我查一下');
    expect((blocks[1] as Map)['name'], 'web_search');
    expect(((blocks[1] as Map)['input'] as Map)['query'], '深圳 天气');
    final result = (continuation.last['content'] as List).single as Map;
    expect(result['tool_use_id'], 'toolu_1');
    expect(result['is_error'], isTrue);
    expect(result['content'], '晴，26 度');
  });

  test('tool calls wrapped in message content still pair up', () {
    final timeline = DshTimeline();
    timeline.accept(dshEvent(1, 'turn/start', {'turn': 1}));
    timeline.accept(
      dshEvent(2, 'tool/call', {
        'turn': 1,
        'step': 1,
        'message': {
          'source': {'kind': 'assistant'},
          'content': [
            {
              'type': 'tool-call',
              'id': 'c1',
              'name': 'mcp__fs__read',
              'input': {'path': 'a.md'},
            },
          ],
        },
      }),
    );
    timeline.accept(
      dshEvent(3, 'tool/result', {
        'turn': 1,
        'step': 1,
        'message': {
          'content': [
            {
              'type': 'tool-result',
              'toolCallId': 'c1',
              'content': [
                {'type': 'text', 'text': 'hello'},
              ],
            },
          ],
        },
      }),
    );
    final tool = timeline.rows.single;
    expect(tool.title, 'mcp__fs__read');
    expect(tool.input, contains('a.md'));
    expect(tool.text, 'hello');
    expect(tool.state, 'complete');
  });

  test('present-like tools surface their files as deliveries', () {
    final timeline = DshTimeline();
    timeline.accept(dshEvent(1, 'turn/start', {'turn': 1}));
    timeline.accept(
      dshEvent(2, 'tool/call', {
        'turn': 1,
        'step': 1,
        'callId': 'p1',
        'name': 'present_files',
        'arguments': {
          'files': [
            {'path': 'out/a.pdf', 'description': '报告'},
            'out/b.csv',
          ],
        },
      }),
    );
    final delivery = timeline.rows
        .where((row) => row.kind == DshRowKind.delivery)
        .single;
    expect(delivery.files.map((file) => file.path), ['out/a.pdf', 'out/b.csv']);
    expect(delivery.files.first.description, '报告');
  });

  test('tool results pair through message.toolCallId', () {
    final timeline = DshTimeline();
    timeline.accept(dshEvent(1, 'turn/start', {'turn': 1}));
    timeline.accept(
      dshEvent(2, 'tool/call', {
        'turn': 1,
        'step': 1,
        'callId': 'call-9',
        'name': 'bash',
        'arguments': '{"command":"ls"}',
      }),
    );
    timeline.accept(
      dshEvent(3, 'tool/result', {
        'turn': 1,
        'step': 1,
        'message': {
          'toolCallId': 'call-9',
          'isError': false,
          'content': [
            {'type': 'text', 'text': 'a.md'},
          ],
        },
      }),
    );
    final tool = timeline.rows.single;
    expect(tool.id, 'tool:call-9');
    expect(tool.title, 'bash');
    expect(tool.state, 'complete');
    expect(tool.text, 'a.md');
    expect(tool.input, contains('"command"'));
  });

  test('assistant messages carrying tool-call parts also make rows', () {
    final timeline = DshTimeline();
    timeline.accept(dshEvent(1, 'turn/start', {'turn': 1}));
    timeline.accept(
      dshEvent(2, 'assistant/message', {
        'turn': 1,
        'step': 1,
        'message': {
          'id': 'm1',
          'content': [
            {
              'type': 'tool-call',
              'id': 'c7',
              'name': 'read',
              'arguments': '{"path":"b.md"}',
            },
          ],
        },
      }),
    );
    final tool = timeline.rows.single;
    expect(tool.kind, DshRowKind.tool);
    expect(tool.title, 'read');
    expect(tool.input, contains('b.md'));
    expect(tool.state, 'running');
  });

  test('created documents show up as deliveries without present', () {
    final timeline = DshTimeline();
    timeline.accept(dshEvent(1, 'turn/start', {'turn': 1}));
    timeline.accept(
      dshEvent(2, 'tool/call', {
        'turn': 1,
        'step': 1,
        'callId': 'w1',
        'name': 'write',
        'arguments': '{"file_path":"out/report.pdf"}',
      }),
    );
    timeline.accept(
      dshEvent(3, 'tool/result', {
        'turn': 1,
        'step': 1,
        'message': {
          'toolCallId': 'w1',
          'isError': false,
          'content': [
            {'type': 'text', 'text': 'written'},
          ],
        },
        'meta': {'operation': 'create', 'path': '/w/out/report.pdf'},
      }),
    );
    final delivery = timeline.rows
        .where((row) => row.kind == DshRowKind.delivery)
        .single;
    expect(delivery.files.single.path, '/w/out/report.pdf');
    // 代码/配置不算交付物。
    final timeline2 = DshTimeline()
      ..accept(dshEvent(1, 'turn/start', {'turn': 1}))
      ..accept(
        dshEvent(2, 'tool/call', {
          'turn': 1,
          'step': 1,
          'callId': 'w2',
          'name': 'write',
          'arguments': '{"file_path":"lib/main.dart"}',
        }),
      )
      ..accept(
        dshEvent(3, 'tool/result', {
          'turn': 1,
          'step': 1,
          'message': {
            'toolCallId': 'w2',
            'isError': false,
            'content': [
              {'type': 'text', 'text': 'ok'},
            ],
          },
          'meta': {'operation': 'create'},
        }),
      );
    expect(
      timeline2.rows.where((row) => row.kind == DshRowKind.delivery),
      isEmpty,
    );
  });

  test('workspace download validates offsets and writes full bytes', () async {
    const session = DshSession(id: 's', title: 'Test', cwd: r'C:\workspace');
    expect(
      workspaceRelativePath(session, r'c:\workspace\report.md'),
      'report.md',
    );
    expect(workspaceRelativePath(session, '../private'), isNull);
    final root = await Directory.systemTemp.createTemp(
      'deeplink-download-test-',
    );
    final file = File('${root.path}/data');
    addTearDown(() async {
      if (await file.exists()) await file.delete();
      await root.delete();
    });
    final link = DshHostConnection(
      origin: Uri.https('example.test'),
      transport: 'test',
      call: (method, args) async {
        expect(args['path'], 'report.md');
        expect(args['workspaceFileScopeId'], 's');
        if (method == 'workspaceFiles/stat') {
          return {'bytes': 4, 'version': 'v1'};
        }
        expect(method, 'workspaceFiles/readBytes');
        final offset = (args['range'] as Map)['offset'];
        return {
          'data': offset == 0 ? 'QUI=' : 'Q0Q=',
          'offset': offset,
          'version': 'v1',
          'eof': offset == 2,
        };
      },
      watch: (_, _) => const Stream.empty(),
      close: () async {},
    );
    await WorkspaceFileClient(
      link,
      session,
      'report.md',
    ).downloadTo(file, maxBytes: 8, cancelled: () => false);
    expect(await file.readAsString(), 'ABCD');
  });
}
