import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:deeplink/data/session_store.dart';
import 'package:deeplink/features/chat/chat_models.dart';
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
      timeline.rows.where((row) => row.kind == DshRowKind.delivery),
      isEmpty,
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
            search: SearchActivity(
              backend: SearchBackend.tavily,
              query: 'Test',
              sources: [
                SearchSource('Source', 'https://example.test', 'summary'),
              ],
            ),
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
            .search
            ?.sources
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
