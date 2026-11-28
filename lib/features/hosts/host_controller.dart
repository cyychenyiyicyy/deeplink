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

  Future<void> attach(DshHostConnection connection) async {
    if (state.busy) {
      await connection.close();
      return;
    }
    final previous = state;
    state = HostState(
      connection: previous.connection,
      sessions: previous.sessions,
      busy: true,
    );
    try {
      final client = ref.read(dshClientProvider);
      final sessions = await client.listSessions(connection);
      if (ref.mounted) {
        state = HostState(connection: connection, sessions: sessions);
        unawaited(previous.connection?.close());
      } else {
        await connection.close();
      }
    } catch (error) {
      await connection.close();
      if (ref.mounted) {
        state = HostState(
          connection: previous.connection,
          sessions: previous.sessions,
          error: _describe(error),
        );
      }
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

  void disconnect() {
    final connection = state.connection;
    state = const HostState();
    unawaited(connection?.close());
  }

  String _describe(Object error) => switch (error) {
    DshException() => error.message,
    TimeoutException() => '连接主机超时，请检查网络和主机地址。',
    _ => '无法读取 DSH 主机，请检查连接状态后重试。',
  };
}
