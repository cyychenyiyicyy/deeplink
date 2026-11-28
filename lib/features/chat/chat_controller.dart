import 'dart:async';
import 'dart:math';

import 'package:characters/characters.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/app_services.dart';
import 'chat_models.dart';
import 'deepseek_client.dart';

class ChatState {
  const ChatState({
    required this.sessions,
    required this.activeId,
    required this.hasKey,
    this.models = ModelOption.defaults,
    this.storageError = false,
  });

  final List<ChatSession> sessions;
  final String activeId;
  final bool hasKey;
  final List<ModelOption> models;
  final bool storageError;

  ChatSession get active =>
      sessions.firstWhere((session) => session.id == activeId);

  bool get generating => sessions.any(
    (session) => session.messages.lastOrNull?.status == ReplyStatus.generating,
  );

  ChatState copyWith({
    List<ChatSession>? sessions,
    String? activeId,
    bool? hasKey,
    List<ModelOption>? models,
    bool? storageError,
  }) => ChatState(
    sessions: sessions ?? this.sessions,
    activeId: activeId ?? this.activeId,
    hasKey: hasKey ?? this.hasKey,
    models: models ?? this.models,
    storageError: storageError ?? this.storageError,
  );
}

final chatProvider = AsyncNotifierProvider<ChatController, ChatState>(
  ChatController.new,
);

class ChatController extends AsyncNotifier<ChatState> {
  static const _secretKey = 'deepseek.api-key';
  final _random = Random.secure();
  Completer<void>? _abort;

  @override
  Future<ChatState> build() async {
    final store = ref.watch(sessionStoreProvider);
    final secrets = ref.watch(secretsProvider);
    ref.onDispose(stop);
    final saved = await store.readSessions();
    final key = await secrets.read(key: _secretKey);
    final sessions = saved.isEmpty ? [_newSession()] : saved;
    return ChatState(
      sessions: sessions,
      activeId: sessions.first.id,
      hasKey: key?.isNotEmpty ?? false,
    );
  }

  ChatSession _newSession({String modelId = 'deepseek-flash'}) {
    final id = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return ChatSession(id: id, updatedAt: DateTime.now(), modelId: modelId);
  }

  void newSession() {
    final current = state.requireValue;
    if (current.active.messages.isEmpty && current.active.draft.isEmpty) return;
    final session = _newSession(modelId: current.active.modelId);
    state = AsyncData(
      current.copyWith(
        sessions: [session, ...current.sessions],
        activeId: session.id,
      ),
    );
  }

  void select(String id) {
    final current = state.requireValue;
    state = AsyncData(current.copyWith(activeId: id));
  }

  void setDraft(String value) {
    final session = state.requireValue.active;
    if (session.draft == value) return;
    unawaited(_update(session.copyWith(draft: value)));
  }

  void setModel(ModelOption model) {
    final session = state.requireValue.active;
    unawaited(
      _update(session.copyWith(modelId: model.id, effort: ThinkingEffort.none)),
    );
  }

  void setEffort(ThinkingEffort effort) {
    unawaited(_update(state.requireValue.active.copyWith(effort: effort)));
  }

  Future<void> saveKey(String input) async {
    final key = input.trim();
    if (key.isEmpty || key.contains(RegExp(r'\s'))) {
      throw const ChatApiException('请输入有效的 DeepSeek API Key。');
    }
    final client = ref.read(deepSeekClientProvider);
    final secrets = ref.read(secretsProvider);
    final models = await client.listModels(key);
    await secrets.write(key: _secretKey, value: key);
    if (ref.mounted) {
      state = AsyncData(
        state.requireValue.copyWith(hasKey: true, models: models),
      );
    }
  }

  Future<void> clearKey() async {
    await ref.read(secretsProvider).delete(key: _secretKey);
    if (ref.mounted) {
      state = AsyncData(
        state.requireValue.copyWith(
          hasKey: false,
          models: ModelOption.defaults,
        ),
      );
    }
  }

  Future<void> send({bool retry = false}) async {
    final current = state.requireValue;
    if (_abort != null || !current.hasKey) return;
    final session = current.active;
    final draft = session.draft.trim();
    if (retry &&
        (session.messages.length < 2 ||
            session.messages[session.messages.length - 2].role !=
                MessageRole.user)) {
      return;
    }
    if (!retry && draft.isEmpty) return;

    final requestMessages = retry
        ? session.messages.sublist(0, session.messages.length - 1)
        : [
            ...session.messages,
            ChatMessage(role: MessageRole.user, text: draft),
          ];
    final abort = Completer<void>();
    _abort = abort;
    final client = ref.read(deepSeekClientProvider);
    final secrets = ref.read(secretsProvider);
    var reply = const ChatMessage(
      role: MessageRole.assistant,
      status: ReplyStatus.generating,
    );
    final title = session.messages.isEmpty
        ? draft.replaceAll(RegExp(r'\s+'), ' ').characters.take(30).toString()
        : session.title;
    var liveSession = session.copyWith(
      title: title,
      updatedAt: DateTime.now(),
      draft: retry ? session.draft : '',
      messages: [...requestMessages, reply],
    );
    try {
      await _update(liveSession, promote: true);
      final key = await secrets.read(key: _secretKey);
      if (key == null || key.isEmpty) {
        throw const ChatApiException('请先设置 DeepSeek API Key。');
      }
      if (!abort.isCompleted) {
        final model = current.models
            .where((item) => item.id == session.modelId)
            .firstOrNull;
        final effort = model != null && !model.efforts.contains(session.effort)
            ? ThinkingEffort.none
            : session.effort;
        var lastSave = DateTime.now();
        await for (final delta in client.streamReply(
          key: key,
          modelId: session.modelId,
          effort: effort,
          messages: _context(requestMessages),
          abort: abort.future,
        )) {
          if (!ref.mounted || abort.isCompleted) break;
          reply = reply.copyWith(
            text: reply.text + delta.text,
            reasoning: reply.reasoning + delta.reasoning,
          );
          final now = DateTime.now();
          final checkpoint =
              now.difference(lastSave) >= const Duration(milliseconds: 550);
          if (checkpoint) lastSave = now;
          liveSession = _sessionById(session.id)
              .copyWith(messages: [...requestMessages, reply]);
          unawaited(_update(liveSession, persist: checkpoint));
        }
      }
      reply = reply.copyWith(
        status: abort.isCompleted ? ReplyStatus.stopped : ReplyStatus.complete,
      );
    } catch (error) {
      reply = abort.isCompleted
          ? reply.copyWith(status: ReplyStatus.stopped)
          : reply.copyWith(
              status: ReplyStatus.failed,
              error: switch (error) {
                ChatApiException() => error.message,
                TimeoutException() => 'DeepSeek 响应超时，已收到的内容已保留。',
                _ => '连接中断或响应无效，请重试。',
              },
            );
    } finally {
      if (!abort.isCompleted) abort.complete();
      _abort = null;
      if (ref.mounted) {
        await _update(
          _sessionById(session.id)
              .copyWith(messages: [...requestMessages, reply]),
        );
      }
    }
  }

  List<ChatMessage> _context(List<ChatMessage> messages) {
    return [
      for (var i = 0; i + 1 < messages.length; i += 2)
        if (messages[i + 1].status == ReplyStatus.complete &&
            messages[i + 1].text.isNotEmpty) ...[
          messages[i],
          messages[i + 1],
        ],
      messages.last,
    ];
  }

  void stop() {
    final abort = _abort;
    if (abort != null && !abort.isCompleted) abort.complete();
  }

  ChatSession _sessionById(String id) =>
      state.requireValue.sessions.firstWhere((item) => item.id == id);

  Future<void> _update(
    ChatSession session, {
    bool persist = true,
    bool promote = false,
  }) async {
    final current = state.requireValue;
    state = AsyncData(
      current.copyWith(
        sessions: [
          if (promote) session,
          for (final item in current.sessions)
            if (item.id != session.id) item else if (!promote) session,
        ],
      ),
    );
    if (!persist) return;
    try {
      await ref.read(sessionStoreProvider).saveSession(session);
    } catch (_) {
      if (ref.mounted) {
        state = AsyncData(state.requireValue.copyWith(storageError: true));
      }
    }
  }
}
