import 'dart:convert';

import 'package:deeplink/data/session_store.dart';
import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:deeplink/features/hosts/dsh_conversation_page.dart';
import 'package:deeplink/features/hosts/host_cache.dart';
import 'package:deeplink/features/pets/pet_library.dart';
import 'package:deeplink/features/pets/pet_pack.dart';
import 'package:deeplink/features/pets/pet_perch.dart';
import 'package:deeplink/features/pets/pet_prefs.dart';
import 'package:deeplink/features/pets/pet_sprite.dart';
import 'package:deeplink/features/pets/pet_state.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'zip_builder.dart';

class _Prefs extends PetPrefsNotifier {
  _Prefs(this._value);
  final PetPrefs _value;

  @override
  Future<PetPrefs> build() async => _value;
}

PetPack _pack() => PetPack.parse(
  jsonDecode(jsonEncode(petPackJson())) as Map<String, Object?>,
  assetDir: 'assets/pets/test',
);

/// 一个只会回模型目录和权限目录的主机。
DshHostConnection _connection() => DshHostConnection(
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
      yield {'type': 'snapshot', 'records': const [], 'hasMore': false};
    }
  },
  close: () async {},
);

void main() {
  testWidgets('远程会话页：宠物站在输入框上方胶囊的顶边上', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = SessionStore(executor: NativeDatabase.memory());
    addTearDown(store.close);
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final pack = _pack();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hostCacheProvider.overrideWithValue(
            HostCache(store, const FlutterSecureStorage()),
          ),
          currentPetPackProvider.overrideWith((ref) async => pack),
          petPrefsProvider.overrideWith(
            () => _Prefs(const PetPrefs(loaded: true)),
          ),
        ],
        child: MaterialApp(
          home: DshConversationPage(
            connection: _connection(),
            session: const DshSession(id: 's1', title: '宠物测试'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PetSprite), findsOneWidget);
    // 这一页的落点（输入框、输入框上方那排胶囊），宠物应当站在最靠上的那个上。
    final perchRects = [
      for (var i = 0; i < find.byType(PetPerch).evaluate().length; i++)
        tester.getRect(find.byType(PetPerch).at(i)),
    ];
    expect(perchRects, isNotEmpty);
    final topmost = perchRects.reduce((a, b) => a.top <= b.top ? a : b);
    final sprite = tester.getRect(find.byType(PetSprite));
    final dpr = tester.view.devicePixelRatio;
    final belowFeet =
        (pack.canvas.height - pack.baseline) * pack.scaleFor(30, dpr);
    // 脚 = 画布底边减去脚下留白，应当正好落在那条胶囊的顶边上。
    expect(sprite.bottom - belowFeet, closeTo(topmost.top, 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('选「不显示」时这一页没有宠物', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = SessionStore(executor: NativeDatabase.memory());
    addTearDown(store.close);
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hostCacheProvider.overrideWithValue(
            HostCache(store, const FlutterSecureStorage()),
          ),
          currentPetPackProvider.overrideWith((ref) async => _pack()),
          petPrefsProvider.overrideWith(
            () => _Prefs(const PetPrefs(petId: noPetId, loaded: true)),
          ),
        ],
        child: MaterialApp(
          home: DshConversationPage(
            connection: _connection(),
            session: const DshSession(id: 's1', title: '宠物测试'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PetSprite), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
