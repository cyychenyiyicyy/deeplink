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
  testWidgets('remote workspace replaces the rail and offers new sessions', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({
      'deeplink.remote.cache.enabled': 'false',
    });
    final store = SessionStore(executor: NativeDatabase.memory());
    addTearDown(store.close);
    final traffic = StreamController<Object?>.broadcast();
    addTearDown(traffic.close);
    final link = DshHostConnection(
      origin: Uri.https('example.test'),
      transport: '示例主机',
      call: (endpoint, payload) async {
        expect(endpoint, 'session/create');
        expect(payload, {'request': {}});
        return {'sessionId': 'created'};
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
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byTooltip('返回主导航'), findsOneWidget);
    expect(find.text('旧远程会话'), findsOneWidget);
    await tester.tap(find.byTooltip('新建远程会话'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(find.text('新会话'), findsWidgets);
    await tester.binding.setSurfaceSize(const Size(390, 740));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回会话列表'));
    await tester.pumpAndSettle();
    expect(find.text('旧远程会话'), findsOneWidget);
    await tester.tap(find.byTooltip('返回主导航'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
