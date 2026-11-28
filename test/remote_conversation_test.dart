import 'package:deeplink/data/session_store.dart';
import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:deeplink/features/hosts/dsh_conversation_page.dart';
import 'package:deeplink/features/hosts/host_cache.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Map<String, Object?> frame(int seq, String type, Map<String, Object?> data) => {
  'type': 'event',
  'event': {'seq': seq, 'type': type, 'data': data},
};

void main() {
  testWidgets('a presented delivery renders at the end of the turn', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'deeplink.remote.cache.enabled': 'false',
    });
    final store = SessionStore(executor: NativeDatabase.memory());
    addTearDown(store.close);
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final records = [
      frame(1, 'turn/start', {'turn': 1}),
      frame(2, 'user/message', {
        'message': {
          'id': 'u1',
          'role': 'user',
          'content': [
            {'type': 'text', 'text': '导出报告'},
          ],
        },
      }),
      frame(3, 'tool/call', {
        'turn': 1,
        'step': 1,
        'callId': 'call-p',
        'name': 'present',
        'arguments': '{"files":[{"path":"report.pdf","description":"月报"}]}',
      }),
      frame(4, 'tool/result', {
        'turn': 1,
        'step': 1,
        'message': {
          'toolCallId': 'call-p',
          'isError': false,
          'content': [
            {'type': 'text', 'text': 'Presented report.pdf'},
          ],
        },
      }),
      frame(5, 'deliverables/presented', {
        'turn': 1,
        'callId': 'call-p',
        'files': [
          {'path': 'report.pdf', 'description': '月报'},
        ],
      }),
      frame(6, 'assistant/message', {
        'turn': 1,
        'step': 2,
        'message': {
          'id': 'a1',
          'role': 'assistant',
          'content': [
            {'type': 'text', 'text': '报告已生成。'},
          ],
        },
      }),
      frame(7, 'turn/end', {'turn': 1}),
    ];

    final link = DshHostConnection(
      origin: Uri.https('example.test'),
      transport: '示例主机',
      call: (endpoint, args) async => switch (endpoint) {
        'session/modelCatalog' => {
          'groups': [
            {
              'id': 'p',
              'name': 'P',
              'models': [
                {'id': 'm', 'name': 'M'},
              ],
            },
          ],
          'default': {'provider': 'p', 'model': 'm'},
        },
        'permissionPresets/catalog' => {
          'options': [
            {'value': 'workspace-write', 'name': '工作区可写'},
          ],
          'defaultPreset': 'workspace-write',
        },
        _ => null,
      },
      watch: (endpoint, args) async* {
        if (endpoint == 'session/follow') {
          yield {'type': 'snapshot', 'records': records, 'hasMore': false};
        }
      },
      close: () async {},
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hostCacheProvider.overrideWithValue(
            HostCache(store, const FlutterSecureStorage()),
          ),
        ],
        child: MaterialApp(
          home: DshConversationPage(
            connection: link,
            session: const DshSession(id: 's1', title: '交付测试'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('报告已生成。', findRichText: true), findsOneWidget);
    expect(find.text('交付文件'), findsOneWidget);
    // 工具行摘要里也会出现文件名，所以这里至少两个。
    expect(find.text('report.pdf'), findsWidgets);
    expect(find.text('月报'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
