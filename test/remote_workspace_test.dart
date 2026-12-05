import 'dart:async';

import 'package:deeplink/data/session_store.dart';
import 'package:deeplink/features/chat/chat_controller.dart';
import 'package:deeplink/features/chat/chat_models.dart';
import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:deeplink/features/hosts/host_cache.dart';
import 'package:deeplink/features/hosts/host_controller.dart';
import 'package:deeplink/main.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _LocalChat extends ChatController {
  @override
  Future<ChatState> build() async => ChatState(
    sessions: [ChatSession(id: 'local', updatedAt: DateTime(2026))],
    activeId: 'local',
  );
}

class _RemoteHost extends HostController {
  _RemoteHost(this.link);
  final DshHostConnection link;

  @override
  HostState build() => HostState(
    connection: link,
    sessions: const [DshSession(id: 'remote', title: '旧远程会话')],
  );
}

void main() {
  testWidgets('远程会话留在主界面里：宽屏保留侧栏，手机用抽屉', (tester) async {
    FlutterSecureStorage.setMockInitialValues({
      'deeplink.remote.cache.enabled': 'false',
    });
    final store = SessionStore(executor: NativeDatabase.memory());
    addTearDown(store.close);
    final traffic = StreamController<Object?>.broadcast();
    addTearDown(traffic.close);
    final calls = <String>[];
    final link = DshHostConnection(
      origin: Uri.https('example.test'),
      transport: '示例主机',
      call: (endpoint, payload) async {
        calls.add(endpoint);
        switch (endpoint) {
          case 'session/modelCatalog':
            return {'groups': <Object?>[], 'default': <String, Object?>{}};
          case 'permissionPresets/catalog':
            return {'options': <Object?>[], 'defaultPreset': ''};
          case 'agentPresets/list':
          case 'agent-preset/list':
            return <Object?>[];
          case 'session/create':
            expect(payload, {'request': {}});
            return {'sessionId': 'created'};
          case 'session/prompt':
            expect(payload['request'], containsPair('sessionId', 'created'));
            return null;
          case 'session/list':
            return {
              'items': [
                {'sessionId': 'created', 'title': '新会话'},
                {'sessionId': 'remote', 'title': '旧远程会话'},
              ],
            };
        }
        throw StateError('unexpected $endpoint');
      },
      watch: (_, _) async* {
        yield {'type': 'snapshot', 'records': [], 'hasMore': false};
        yield* traffic.stream;
      },
      close: () async {},
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(1120, 740));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          chatProvider.overrideWith(_LocalChat.new),
          hostProvider.overrideWith(() => _RemoteHost(link)),
          hostCacheProvider.overrideWithValue(
            HostCache(store, const FlutterSecureStorage()),
          ),
        ],
        child: const DeeplinkApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsOneWidget);
    await tester.tap(find.text('主机'));
    await tester.pumpAndSettle();
    // 远程会话不再把主导航（侧栏）顶掉，也不再靠「返回主导航」回去。
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byTooltip('返回主导航'), findsNothing);
    expect(find.byTooltip('返回会话列表'), findsNothing);
    expect(find.text('旧远程会话'), findsOneWidget);
    // 新对话不再问工作目录、也不预建会话。
    await tester.tap(find.widgetWithText(FilledButton, '新对话'));
    await tester.pumpAndSettle();
    expect(find.text('还没有创建会话'), findsOneWidget);
    expect(calls.where((call) => call == 'session/create'), isEmpty);
    await tester.enterText(find.byType(TextField).last, '你好');
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();
    expect(
      calls
          .where((call) => call == 'session/create' || call == 'session/prompt')
          .toList(),
      ['session/create', 'session/prompt'],
    );
    // 手机：没有返回键，会话列表走抽屉；底部导航仍然在。
    await tester.binding.setSurfaceSize(const Size(390, 740));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byTooltip('返回会话列表'), findsNothing);
    await tester.tap(find.byTooltip('会话列表'));
    await tester.pumpAndSettle();
    expect(find.text('旧远程会话'), findsOneWidget);
    await tester.tap(find.text('旧远程会话'));
    await tester.pumpAndSettle();
    expect(find.text('旧远程会话'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
