import 'dart:async';

import 'package:deeplink/data/session_store.dart';
import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:deeplink/features/hosts/host_cache.dart';
import 'package:deeplink/features/hosts/host_controller.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

DshHostConnection _link() => DshHostConnection(
  origin: Uri.https('example.test'),
  transport: '示例主机',
  call: (endpoint, args) async => switch (endpoint) {
    'session/list' => {
      'items': [
        {'sessionId': 's1', 'title': '会话一'},
      ],
    },
    _ => null,
  },
  watch: (endpoint, args) async* {
    if (endpoint == r'$events') await Completer<void>().future;
    if (endpoint == 'workspace/follow') {
      yield {
        'type': 'baseline',
        'value': {'items': <Object?>[]},
      };
      await Completer<void>().future;
    }
  },
  close: () async {},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('静默刷新不抬 busy，手动刷新才会', () async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = SessionStore(executor: NativeDatabase.memory());
    addTearDown(store.close);
    final container = ProviderContainer(
      overrides: [
        hostCacheProvider.overrideWithValue(
          HostCache(store, const FlutterSecureStorage()),
        ),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(hostProvider.notifier);
    await controller.attach(_link());
    expect(container.read(hostProvider).busy, isFalse);
    expect(container.read(hostProvider).sessions.single.title, '会话一');

    final busyStates = <bool>[];
    container.listen(hostProvider, (_, next) => busyStates.add(next.busy));

    await controller.refresh(silent: true);
    expect(busyStates, isNot(contains(true)), reason: '定时静默刷新不该闪进度条');

    await controller.refresh();
    expect(busyStates, contains(true), reason: '用户手动刷新该有进度条');
    expect(container.read(hostProvider).busy, isFalse);
  });
}
