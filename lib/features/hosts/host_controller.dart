import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/app_services.dart';
import 'dsh_client.dart';

class HostState {
  const HostState({
    this.connection,
    this.sessions = const [],
    this.busy = false,
    this.error,
  });

  final DshHostConnection? connection;
  final List<DshSession> sessions;
  final bool busy;
  final String? error;
}

final hostProvider = NotifierProvider<HostController, HostState>(
  HostController.new,
);

class HostController extends Notifier<HostState> {
  @override
  HostState build() => const HostState();

  Future<void> connect(String address, String token) async {
    if (state.busy) return;
    state = const HostState(busy: true);
    try {
      final client = ref.read(dshClientProvider);
      final connection = await client.connect(
        address: address,
        launchToken: token,
      );
      final sessions = await client.listSessions(connection);
      if (ref.mounted) {
        state = HostState(connection: connection, sessions: sessions);
      }
    } catch (error) {
      if (ref.mounted) state = HostState(error: _describe(error));
    }
  }

  Future<void> refresh() async {
    final connection = state.connection;
    if (state.busy || connection == null) return;
    final previousSessions = state.sessions;
    state = HostState(
      connection: connection,
      sessions: previousSessions,
      busy: true,
    );
    try {
      final sessions = await ref
          .read(dshClientProvider)
          .listSessions(connection);
      if (ref.mounted) {
        state = HostState(connection: connection, sessions: sessions);
      }
    } catch (error) {
      if (ref.mounted) {
        state = HostState(
          connection: connection,
          sessions: previousSessions,
          error: _describe(error),
        );
      }
    }
  }

  void disconnect() => state = const HostState();

  String _describe(Object error) => switch (error) {
    DshException() => error.message,
    TimeoutException() => '连接主机超时，请检查网络和主机地址。',
    _ => '无法读取 DSH 主机，请检查 HTTPS 证书和网关配置。',
  };
}
