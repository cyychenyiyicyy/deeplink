import 'dart:async';

import 'package:deeplink/data/session_store.dart';
import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:deeplink/features/hosts/dsh_conversation_page.dart';
import 'package:deeplink/features/hosts/host_cache.dart';
import 'package:deeplink/features/pets/pet_prefs.dart';
import 'package:deeplink/features/pets/pet_state.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 这些用例只关心翻页：把宠物关掉，免得它在测试里一直播动画。
class _NoPetPrefs extends PetPrefsNotifier {
  @override
  Future<PetPrefs> build() async =>
      const PetPrefs(petId: noPetId, loaded: true);
}

/// 页面上还有不定进度条之类永远在动的东西，`pumpAndSettle` 等不到静止；
/// 发送/翻页路径上又有真的异步（会话缓存写 SQLite），所以给固定步进 + runAsync。
Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  });
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _Recorder {
  final calls = <({String endpoint, Map<String, Object?> args})>[];

  Iterable<({String endpoint, Map<String, Object?> args})> of(
    String endpoint,
  ) => calls.where((call) => call.endpoint == endpoint);
}

Map<String, Object?> _frame(int seq, String type, Map<String, Object?> data) =>
    {
      'type': 'event',
      'event': {'seq': seq, 'type': type, 'data': data},
    };

DshHostConnection _connection(
  _Recorder recorder, {
  required List<Map<String, Object?>> records,
  bool hasMore = false,
  List<Map<String, Object?>> older = const [],
}) => DshHostConnection(
  origin: Uri.https('example.test'),
  transport: '示例主机',
  call: (endpoint, args) async {
    recorder.calls.add((endpoint: endpoint, args: args));
    return switch (endpoint) {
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
      'fileUploads/upload' => {'receiptId': 'receipt-1'},
      'session/prompt' => {'requestId': 'r1'},
      'session/page' => {'records': older, 'hasMore': hasMore},
      _ => null,
    };
  },
  watch: (endpoint, args) async* {
    if (endpoint == 'session/follow') {
      yield {'type': 'snapshot', 'records': records, 'hasMore': hasMore};
      // 真主机的流不会自己结束；结束了页面会当成断线。
      await Completer<void>().future;
    }
  },
  close: () async {},
);

void main() {
  testWidgets('滑到更早那端会自动翻页，不用点按钮', (tester) async {
    FlutterSecureStorage.setMockInitialValues({
      'deeplink.remote.cache.enabled': 'false',
    });
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = SessionStore(executor: NativeDatabase.memory());
    addTearDown(store.close);

    final recorder = _Recorder();
    final records = [
      for (var i = 1; i <= 24; i++)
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
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hostCacheProvider.overrideWithValue(
            HostCache(store, const FlutterSecureStorage()),
          ),
          petPrefsProvider.overrideWith(_NoPetPrefs.new),
        ],
        child: MaterialApp(
          home: DshConversationPage(
            connection: _connection(
              recorder,
              records: records,
              hasMore: true,
              older: [
                _frame(0, 'user/message', {
                  'message': {
                    'id': 'u0',
                    'role': 'user',
                    'content': [
                      {'type': 'text', 'text': '更早的一条'},
                    ],
                  },
                }),
              ],
            ),
            session: const DshSession(id: 's1', title: '翻页测试'),
          ),
        ),
      ),
    );
    await _settle(tester);

    expect(recorder.of('session/page'), isEmpty, reason: '还没滑到顶，不该翻页');
    // 不再有「加载更早消息」的按钮。
    expect(find.text('加载更早消息'), findsNothing);

    // 页面里还有横向滚动的胶囊排，只认竖着的那个（消息列表）。
    final position = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .map((state) => state.position)
        .firstWhere((position) => position.axis == Axis.vertical);
    position.jumpTo(position.maxScrollExtent);
    await _settle(tester);

    expect(recorder.of('session/page'), isNotEmpty, reason: '滑到更早那端应当自动翻页');
    expect(find.text('更早的一条'), findsOneWidget, reason: '翻上来的消息要显示');
  });
}
