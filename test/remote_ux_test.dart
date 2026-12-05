import 'dart:async';

import 'package:deeplink/data/session_store.dart';
import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:deeplink/features/hosts/dsh_conversation_page.dart';
import 'package:deeplink/features/hosts/host_cache.dart';
import 'package:deeplink/features/hosts/session_controls.dart';
import 'package:deeplink/features/pets/pet_prefs.dart';
import 'package:deeplink/features/pets/pet_state.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 宠物会一直播动画，`pumpAndSettle` 等不到静止；这些用例把它关掉。
class _NoPetPrefs extends PetPrefsNotifier {
  @override
  Future<PetPrefs> build() async =>
      const PetPrefs(petId: noPetId, loaded: true);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
  });
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 40));
  }
}

Map<String, Object?> _frame(int seq, String type, Map<String, Object?> data) =>
    {
      'type': 'event',
      'event': {'seq': seq, 'type': type, 'data': data},
    };

DshHostConnection _connection(
  List<Map<String, Object?>> records,
  StreamController<Object?> live, {
  bool hasMore = false,
}) => DshHostConnection(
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
    'workspace/initializeDefault' => {
      'workspace': {
        'workspaceId': 'default-ws',
        'title': 'harness workspace',
        'path': r'C:\Users\me\Documents\harness workspace',
      },
    },
    'session/page' => {'records': <Object?>[], 'hasMore': false},
    _ => null,
  },
  watch: (endpoint, args) async* {
    if (endpoint == 'session/follow') {
      yield {'type': 'snapshot', 'records': records, 'hasMore': hasMore};
      yield* live.stream;
    } else if (endpoint == 'workspace/follow') {
      yield {
        'type': 'baseline',
        'value': {'items': <Object?>[]},
      };
      await Completer<void>().future;
    }
  },
  close: () async {},
);

Future<void> _pumpPage(
  WidgetTester tester,
  DshHostConnection link, {
  DshSession? session = const DshSession(id: 's1', title: '测试会话'),
}) async {
  final store = SessionStore(executor: NativeDatabase.memory());
  addTearDown(store.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        hostCacheProvider.overrideWithValue(
          HostCache(store, const FlutterSecureStorage()),
        ),
        petPrefsProvider.overrideWith(_NoPetPrefs.new),
      ],
      child: MaterialApp(
        home: DshConversationPage(connection: link, session: session),
      ),
    ),
  );
  await _settle(tester);
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      'deeplink.remote.cache.enabled': 'false',
    });
  });

  testWidgets('展开的工具调用不会被后来出现的工具调用收起', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final live = StreamController<Object?>.broadcast();
    addTearDown(live.close);
    var seq = 3;
    final records = [
      _frame(1, 'turn/start', {'turn': 1}),
      _frame(2, 'tool/call', {
        'turn': 1,
        'step': 1,
        'callId': 'call-a',
        'name': 'bash',
        'arguments': '{"command":"ls -la"}',
      }),
    ];
    await _pumpPage(tester, _connection(records, live));

    expect(find.text('bash'), findsOneWidget);
    await tester.tap(find.text('bash'));
    await tester.pump();
    expect(find.text('参数'), findsOneWidget, reason: '点开应当看到参数详情');

    // 又来一个新的工具调用：整行是插在列表最前面的，旧行下标会变。
    live.add(
      _frame(seq++, 'tool/call', {
        'turn': 1,
        'step': 1,
        'callId': 'call-b',
        'name': 'bash',
        'arguments': '{"command":"pwd"}',
      }),
    );
    await _settle(tester);

    expect(find.text('bash'), findsNWidgets(2));
    expect(find.text('参数'), findsOneWidget, reason: '新工具调用出现时，已经展开的那一条不能自己收起来');
    expect(tester.takeException(), isNull);
  });

  testWidgets('往上翻时出现「回到底部」，点一下回到最新', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final live = StreamController<Object?>.broadcast();
    addTearDown(live.close);
    final records = [
      for (var i = 1; i <= 40; i++)
        _frame(i, 'user/message', {
          'message': {
            'id': 'u$i',
            'role': 'user',
            'content': [
              {'type': 'text', 'text': '第 $i 条消息'},
            ],
          },
        }),
    ];
    await _pumpPage(tester, _connection(records, live));

    final position = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(ListView).first,
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    expect(position.axis, Axis.vertical);
    expect(position.viewportDimension, greaterThan(200));
    expect(position.pixels, 0, reason: '一开始贴着最新消息');

    position.jumpTo(position.maxScrollExtent);
    await _settle(tester);

    final button = find.byTooltip('回到底部');
    expect(button, findsOneWidget);
    final ignore = find
        .ancestor(of: button, matching: find.byType(IgnorePointer))
        .first;
    expect(tester.widget<IgnorePointer>(ignore).ignoring, isFalse);

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(position.pixels, 0);
    expect(tester.widget<IgnorePointer>(ignore).ignoring, isTrue);
  });

  testWidgets('远程附件面板按官方上限说明图片张数', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final live = StreamController<Object?>.broadcast();
    addTearDown(live.close);
    await _pumpPage(tester, _connection(const [], live), session: null);

    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    expect(find.text('会先压缩，一条消息最多 20 张'), findsOneWidget);
    expect(kRemoteImageLimit, 20);
  });

  test('默认目录和列表重复时，显示列表里的名字并标成默认', () {
    final controls = SessionControls(
      DshHostConnection(
        origin: Uri.https('example.test'),
        transport: '示例主机',
        call: (_, _) async => null,
        watch: (_, _) async* {},
        close: () async {},
      ),
    );
    addTearDown(controls.dispose);

    controls.workspaces = const [
      WorkspaceOption(
        'w1',
        'harness workspace',
        r'C:\Users\me\harness workspace',
      ),
      WorkspaceOption('w2', '另一个', r'C:\Users\me\other'),
    ];
    controls.defaultWorkspace = const DshWorkspace(
      'default-ws',
      'harness workspace',
      'c:/users/me/harness workspace/',
    );

    expect(controls.defaultWorkspaceMatch?.id, 'w1');
    expect(controls.workspaceDisplayLabel, '默认 · harness workspace');

    controls.selectWorkspace('w2');
    expect(controls.workspaceDisplayLabel, '另一个');
  });
}
