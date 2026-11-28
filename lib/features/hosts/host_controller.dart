import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_services.dart';
import 'dsh_client.dart';
import 'host_cache.dart';

class HostState {
  const HostState({
    this.connection,
    this.sessions = const [],
    this.activeId,
    this.busy = false,
    this.reconnecting = false,
    this.retry = 0,
    this.error,
    this.composing = false,
  });

  final DshHostConnection? connection;
  final List<DshSession> sessions;
  final String? activeId;
  final bool busy;
  final bool reconnecting;
  final int retry;
  final String? error;

  /// 「新对话」：还没建会话，会话页显示空态，发出去才创建。
  final bool composing;

  DshSession? get active =>
      sessions.where((item) => item.id == activeId).firstOrNull;

  HostState copyWith({
    DshHostConnection? connection,
    List<DshSession>? sessions,
    String? activeId,
    bool clearActive = false,
    bool busy = false,
    bool reconnecting = false,
    int retry = 0,
    String? error,
    bool? composing,
  }) => HostState(
    connection: connection ?? this.connection,
    sessions: sessions ?? this.sessions,
    activeId: clearActive ? null : activeId ?? this.activeId,
    busy: busy,
    reconnecting: reconnecting,
    retry: retry,
    error: error,
    composing: composing ?? this.composing,
  );
}

final hostProvider = NotifierProvider<HostController, HostState>(
  HostController.new,
);

class HostController extends Notifier<HostState> with WidgetsBindingObserver {
  int _generation = 0;
  bool _restoreStarted = false;
  Timer? _gatewayCheck;

  @override
  HostState build() {
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() {
      _generation++;
      _gatewayCheck?.cancel();
      WidgetsBinding.instance.removeObserver(this);
    });
    return const HostState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final host = this.state;
    if (state == AppLifecycleState.resumed && host.connection != null) {
      if (host.error != null || host.connection!.cachedOnly) {
        unawaited(reconnect());
      } else {
        unawaited(refresh(recover: true));
      }
    }
  }

  Future<void> restoreLast() async {
    if (_restoreStarted || state.connection != null || state.busy) return;
    _restoreStarted = true;
    final generation = ++_generation;
    final relay = ref.read(relayDshProvider);
    final cache = ref.read(hostCacheProvider);
    state = const HostState(busy: true);
    try {
      final saved = await relay.lastCachedHost();
      if (!_current(generation)) return;
      if (saved == null) {
        state = const HostState();
        return;
      }
      final cached = await cache.read(saved.cacheScope, 'sessions');
      if (!_current(generation)) return;
      state = HostState(connection: saved, sessions: _loadCachedList(cached));
      await reconnect();
    } catch (error) {
      if (_current(generation)) {
        state = HostState(error: '无法恢复上次连接。${_describe(error)}');
      }
    }
  }

  Future<void> attach(DshHostConnection connection) async {
    final generation = ++_generation;
    final previous = state.connection;
    _gatewayCheck?.cancel();
    final cache = ref.read(hostCacheProvider);
    final client = ref.read(dshClientProvider);
    if (!connection.cacheIdentity.startsWith('relay:')) {
      unawaited(
        ref.read(relayDshProvider).forgetLastHost().catchError((Object _) {}),
      );
    }
    state = const HostState(busy: true);
    if (previous != null && previous != connection) unawaited(_close(previous));
    final cached = await cache.read(connection.cacheScope, 'sessions');
    if (!_current(generation)) {
      await _close(connection);
      return;
    }
    state = HostState(
      connection: connection,
      sessions: _loadCachedList(cached),
      busy: true,
    );
    _observe(connection);
    try {
      final sessions = await client.listSessions(connection);
      if (!_current(generation)) return;
      state = state.copyWith(sessions: sessions);
      unawaited(_saveList(cache, connection, sessions));
    } catch (error) {
      if (_current(generation)) {
        state = state.copyWith(error: _describe(error));
        unawaited(reconnect());
      }
    }
  }

  Future<void> refresh({bool recover = false}) async {
    final connection = state.connection;
    if (state.busy || state.reconnecting || connection == null) return;
    final generation = _generation;
    final cache = ref.read(hostCacheProvider);
    state = state.copyWith(
      busy: true,
      composing: state.composing,
      reconnecting: state.reconnecting,
      retry: state.retry,
      error: state.error,
    );
    try {
      final sessions = await ref
          .read(dshClientProvider)
          .listSessions(connection);
      if (!_current(generation)) return;
      state = state.copyWith(sessions: sessions);
      unawaited(_saveList(cache, connection, sessions));
    } catch (error) {
      if (!_current(generation)) return;
      state = state.copyWith(error: _describe(error));
      if (recover) unawaited(reconnect());
    }
  }

  Future<void> reconnect({DshHostConnection? source}) async {
    final old = state.connection;
    final connect = old?.reconnect;
    if (old == null ||
        connect == null ||
        state.reconnecting ||
        (source != null && source != old)) {
      return;
    }
    final generation = ++_generation;
    final client = ref.read(dshClientProvider);
    final cache = ref.read(hostCacheProvider);
    Object? failure;
    for (var attempt = 0; attempt < 5; attempt++) {
      state = state.copyWith(
        reconnecting: true,
        retry: attempt + 1,
        composing: state.composing,
        busy: state.busy,
        error: state.error,
      );
      await Future<void>.delayed(Duration(seconds: 1 << attempt));
      if (!_current(generation)) return;
      DshHostConnection? replacement;
      try {
        replacement = await connect();
        final sessions = await client.listSessions(replacement);
        if (!_current(generation)) {
          await _close(replacement);
          return;
        }
        state = state.copyWith(connection: replacement, sessions: sessions);
        _observe(replacement);
        unawaited(_close(old));
        unawaited(_saveList(cache, replacement, sessions));
        return;
      } catch (error) {
        if (replacement != null) await _close(replacement);
        if (!_current(generation)) return;
        failure = error;
        if (error is DshException && !error.retryable) break;
      }
    }
    state = state.copyWith(error: '重连失败。${_describe(failure)}');
  }

  void select(DshSession? session) {
    final sessions = state.sessions;
    final selected =
        session != null && !sessions.any((item) => item.id == session.id)
        ? [session, ...sessions]
        : sessions;
    state = state.copyWith(
      sessions: selected,
      activeId: session?.id,
      clearActive: session == null,
      busy: state.busy,
      reconnecting: state.reconnecting,
      retry: state.retry,
      error: state.error,
      composing: false,
    );
  }

  /// 「新对话」：清空选中，会话页切到空态；真正建会话发生在第一条消息发出时。
  void startCompose() {
    state = state.copyWith(
      clearActive: true,
      busy: state.busy,
      reconnecting: state.reconnecting,
      retry: state.retry,
      error: state.error,
      composing: true,
    );
  }

  void disconnect() {
    final connection = state.connection;
    _generation++;
    _gatewayCheck?.cancel();
    state = const HostState();
    unawaited(
      ref.read(relayDshProvider).forgetLastHost().catchError((Object _) {}),
    );
    if (connection != null) unawaited(_close(connection));
  }

  bool _current(int generation) => ref.mounted && generation == _generation;

  List<DshSession> _loadCachedList(Map? cache) {
    final rows = cache?['sessions'];
    return rows is List
        ? rows.map(DshSession.parse).nonNulls.toList()
        : const [];
  }

  void _observe(DshHostConnection connection) {
    _gatewayCheck?.cancel();
    final closed = connection.closed;
    if (closed == null) {
      _gatewayCheck = Timer.periodic(const Duration(seconds: 40), (_) {
        if (ref.mounted &&
            state.connection == connection &&
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed) {
          unawaited(refresh(recover: true));
        }
      });
      return;
    }
    void lost() {
      if (ref.mounted && state.connection == connection) {
        unawaited(reconnect(source: connection));
      }
    }

    unawaited(
      closed.then<void>(
        (_) => lost(),
        onError: (Object _, StackTrace _) => lost(),
      ),
    );
  }

  Future<void> _close(DshHostConnection connection) async {
    try {
      await connection.close();
    } catch (_) {}
  }

  Future<void> _saveList(
    HostCache cache,
    DshHostConnection link,
    List<DshSession> sessions,
  ) => cache.save(link.cacheScope, 'sessions', {
    'sessions': [for (final item in sessions) item.toCache()],
  });

  String _describe(Object? error) => switch (error) {
    DshException() => error.message,
    TimeoutException() => '主机响应超时。',
    _ => '无法读取 DSH 主机，请检查网络和主机状态。',
  };
}
