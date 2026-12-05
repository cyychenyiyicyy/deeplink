import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:characters/characters.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/notification_settings.dart';
import '../../platform/app_foreground.dart';
import '../../platform/app_notifications.dart';

import '../../data/app_services.dart';
import '../models/model_catalog.dart';
import '../search/web_search.dart';
import 'chat_models.dart';
import 'model_api_client.dart';
import 'model_search_turn.dart';

class ChatState {
  const ChatState({
    required this.sessions,
    required this.activeId,
    this.connections = const {},
    this.storageError = false,
  });

  final List<ChatSession> sessions;
  final String activeId;
  final Map<String, ModelConnection> connections;
  final bool storageError;

  ChatSession get active =>
      sessions.firstWhere((session) => session.id == activeId);

  bool get hasKey => connections.containsKey(active.providerId);
  List<ModelOption> get models =>
      connections[active.providerId]?.models ??
      (active.providerId == 'deepseek' ? ModelOption.defaults : const []);

  bool get generating => sessions.any(
    (session) => session.messages.lastOrNull?.status == ReplyStatus.generating,
  );

  ChatState copyWith({
    List<ChatSession>? sessions,
    String? activeId,
    Map<String, ModelConnection>? connections,
    bool? storageError,
  }) => ChatState(
    sessions: sessions ?? this.sessions,
    activeId: activeId ?? this.activeId,
    connections: connections ?? this.connections,
    storageError: storageError ?? this.storageError,
  );
}

final chatProvider = AsyncNotifierProvider<ChatController, ChatState>(
  ChatController.new,
);

class ChatController extends AsyncNotifier<ChatState> {
  static const _legacySecretKey = 'deepseek.api-key';
  static const _accountsKey = 'deeplink.model-accounts.v1';
  Map<String, ({ModelConnection connection, String key})> _accounts = {};
  final _random = Random.secure();
  final _draftImages = <String>[];
  Completer<void>? _abort;

  /// 还在输入框里、没发出去的图片（应用私有目录路径）。
  List<String> get draftImages => List.unmodifiable(_draftImages);

  void addImages(List<String> paths) {
    if (paths.isEmpty) return;
    _draftImages.addAll(paths.take(6 - _draftImages.length));
    if (_draftImages.length > 6) {
      _draftImages.removeRange(6, _draftImages.length);
    }
    if (state.value case final current?) {
      state = AsyncData(current.copyWith());
    }
  }

  void removeImage(String path) {
    if (!_draftImages.remove(path)) return;
    if (state.value case final current?) {
      state = AsyncData(current.copyWith());
    }
  }

  void clearImages() {
    if (_draftImages.isEmpty) return;
    _draftImages.clear();
    if (state.value case final current?) {
      state = AsyncData(current.copyWith());
    }
  }

  @override
  Future<ChatState> build() async {
    final store = ref.watch(sessionStoreProvider);
    final secrets = ref.watch(secretsProvider);
    ref.onDispose(stop);
    final saved = await store.readSessions();
    final stored = await secrets.read(key: _accountsKey);
    _accounts = {};
    if (stored == null) {
      final legacy = await secrets.read(key: _legacySecretKey);
      if (legacy != null && legacy.isNotEmpty) {
        _accounts['deepseek'] = (
          connection: const ModelConnection(
            ModelEndpoint.deepSeek,
            ModelOption.defaults,
          ),
          key: legacy,
        );
      }
    } else {
      for (final data
          in (jsonDecode(stored) as List).cast<Map<String, dynamic>>()) {
        final endpoint = ModelEndpoint.fromJson(
          data['endpoint'] as Map<String, dynamic>,
        );
        final models = (data['models'] as List)
            .cast<Map<String, dynamic>>()
            .map(ModelOption.fromJson)
            .toList(growable: false);
        _accounts[endpoint.id] = (
          connection: ModelConnection(endpoint, models),
          key: data['key'] as String,
        );
      }
    }
    final sessions = saved.isEmpty ? [_newSession()] : saved;
    return ChatState(
      sessions: sessions,
      activeId: sessions.first.id,
      connections: _connections,
    );
  }

  Map<String, ModelConnection> get _connections => {
    for (final entry in _accounts.entries) entry.key: entry.value.connection,
  };

  ChatSession _newSession({
    String modelId = 'deepseek-flash',
    String providerId = 'deepseek',
  }) {
    final id = List.generate(
      16,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return ChatSession(
      id: id,
      updatedAt: DateTime.now(),
      modelId: modelId,
      providerId: providerId,
    );
  }

  void newSession() {
    final current = state.requireValue;
    if (current.active.messages.isEmpty && current.active.draft.isEmpty) return;
    final session = _newSession(
      modelId: current.active.modelId,
      providerId: current.active.providerId,
    );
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

  void setModel(String providerId, ModelOption model) {
    final session = state.requireValue.active;
    if (session.providerId == providerId && session.modelId == model.id) return;
    unawaited(
      _update(
        session.copyWith(
          providerId: providerId,
          modelId: model.id,
          effort: ThinkingEffort.none,
        ),
      ),
    );
  }

  void setEffort(ThinkingEffort effort) {
    final session = state.requireValue.active;
    if (session.effort == effort) return;
    unawaited(_update(session.copyWith(effort: effort)));
  }

  void toggleWebSearch() {
    final session = state.requireValue.active;
    unawaited(_update(session.copyWith(searchEnabled: !session.searchEnabled)));
  }

  Future<bool> saveProvider(ModelEndpoint endpoint, String input) async {
    final previous = _accounts[endpoint.id];
    final key =
        input.trim().isEmpty &&
            previous?.connection.endpoint.baseUrl == endpoint.baseUrl &&
            previous?.connection.endpoint.protocol == endpoint.protocol
        ? previous!.key
        : input.trim();
    if (key.isEmpty || key.contains(RegExp(r'\s'))) {
      throw const ChatApiException('请输入有效的 API Key。');
    }
    endpoint.url('models');
    final client = ref.read(modelApiClientProvider);
    final catalog = await ref.read(modelCatalogProvider.future);
    final known = catalog.forEndpoint(endpoint);
    List<ModelOption> models;
    var verified = !endpoint.isOpenCodeGo;
    try {
      models = await client.listModels(key, endpoint: endpoint, catalog: known);
    } on ChatApiException catch (error) {
      if (known.isEmpty || ![404, 405, 501].contains(error.statusCode)) rethrow;
      models = known;
      verified = false;
    }
    if (endpoint.manualModel.isNotEmpty &&
        !models.any((model) => model.id == endpoint.manualModel)) {
      models = [
        ...models,
        known.firstWhere((model) => model.id == endpoint.manualModel),
      ];
    }
    await _saveAccounts({
      ..._accounts,
      endpoint.id: (connection: ModelConnection(endpoint, models), key: key),
    });
    if (ref.mounted) {
      final active = state.requireValue.active;
      if (!state.requireValue.hasKey ||
          (active.providerId == endpoint.id &&
              !models.any((model) => model.id == active.modelId))) {
        setModel(endpoint.id, models.first);
      }
    }
    return verified;
  }

  Future<void> removeProvider(String id) =>
      _saveAccounts({..._accounts}..remove(id));

  Future<void> refreshOpenCodeGoModels() async {
    final account = _accounts[ModelEndpoint.openCodeGo.id];
    if (account == null || !account.connection.endpoint.isOpenCodeGo) return;
    final endpoint = account.connection.endpoint;
    final models = await ref
        .read(modelApiClientProvider)
        .listModels(
          account.key,
          endpoint: endpoint,
          catalog: account.connection.models,
        );
    if (!ref.mounted || _accounts[endpoint.id] != account) return;
    final manual = endpoint.manualModel;
    _accounts = {
      ..._accounts,
      endpoint.id: (
        connection: ModelConnection(endpoint, [
          ...models,
          if (manual.isNotEmpty && !models.any((model) => model.id == manual))
            ModelOption(manual, manual, const [ThinkingEffort.none]),
        ]),
        key: account.key,
      ),
    };
    state = AsyncData(state.requireValue.copyWith(connections: _connections));
  }

  Future<void> _saveAccounts(
    Map<String, ({ModelConnection connection, String key})> accounts,
  ) async {
    await ref
        .read(secretsProvider)
        .write(
          key: _accountsKey,
          value: jsonEncode([
            for (final account in accounts.values)
              {
                'endpoint': account.connection.endpoint.toJson(),
                'models': account.connection.models
                    .map((model) => model.toJson())
                    .toList(),
                'key': account.key,
              },
          ]),
        );
    if (!ref.mounted) return;
    _accounts = accounts;
    state = AsyncData(state.requireValue.copyWith(connections: _connections));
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
            ChatMessage(
              role: MessageRole.user,
              text: draft,
              images: [..._draftImages],
            ),
          ];
    final abort = Completer<void>();
    _abort = abort;
    final client = ref.read(modelApiClientProvider);
    final account = _accounts[session.providerId];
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
      _draftImages.clear();
      if (account == null) {
        throw const ChatApiException('请先在设置中连接模型供应商。');
      }
      if (!abort.isCompleted) {
        Future<ModelSearchResult> lookup(String query) async {
          if (abort.isCompleted || !ref.mounted) {
            return const ModelSearchResult('搜索已停止。', failed: true);
          }
          final backend = await ref.read(searchPreferencesProvider.future);
          if (abort.isCompleted || !ref.mounted) {
            return const ModelSearchResult('搜索已停止。', failed: true);
          }
          final earlier = reply.searches;
          void show(SearchActivity search) {
            reply = reply.copyWith(searches: [...earlier, search]);
            if (ref.mounted) {
              liveSession = _sessionById(session.id)
                  .copyWith(messages: [...requestMessages, reply]);
              unawaited(_update(liveSession, persist: false));
            }
          }

          show(SearchActivity(backend: backend, query: query, running: true));
          try {
            final searchKey = await switch (backend) {
              SearchBackend.exa => Future<String?>.value(),
              SearchBackend.tavily =>
                ref.read(searchPreferencesProvider.notifier).tavilyKey(),
              SearchBackend.deepseek => Future.value(
                _accounts['deepseek']?.key,
              ),
            };
            if (abort.isCompleted || !ref.mounted) {
              show(
                SearchActivity(backend: backend, query: query, error: '搜索已停止'),
              );
              return const ModelSearchResult('搜索已停止。', failed: true);
            }
            final sources = await ref
                .read(webSearchProvider)
                .search(backend, query, key: searchKey, abort: abort.future);
            show(
              SearchActivity(backend: backend, query: query, sources: sources),
            );
            return ModelSearchResult(
              sources.isEmpty ? '没有找到相关结果。' : formatSearchEvidence(sources),
            );
          } catch (error) {
            final message = abort.isCompleted
                ? '搜索已停止'
                : error is SearchException
                ? error.message
                : '搜索暂时不可用';
            show(
              SearchActivity(backend: backend, query: query, error: message),
            );
            return ModelSearchResult(message, failed: true);
          }
        }

        final model = current.models
            .where((item) => item.id == session.modelId)
            .firstOrNull;
        final effort = model != null && !model.efforts.contains(session.effort)
            ? ThinkingEffort.none
            : session.effort;
        var lastSave = DateTime.now();
        var lastPaint = DateTime.fromMillisecondsSinceEpoch(0);
        final stream = abort.isCompleted
            ? const Stream<ChatDelta>.empty()
            : client.streamReply(
                key: account.key,
                endpoint: account.connection.endpoint,
                sessionId: session.id,
                webSearch: session.searchEnabled ? lookup : null,
                modelId: session.modelId,
                effort: effort,
                messages: _context(requestMessages),
                abort: abort.future,
              );
        await for (final delta in stream) {
          if (!ref.mounted || abort.isCompleted) break;
          reply = reply.copyWith(
            text: reply.text + delta.text,
            reasoning: reply.reasoning + delta.reasoning,
          );
          final now = DateTime.now();
          final checkpoint =
              now.difference(lastSave) >= const Duration(milliseconds: 550);
          if (checkpoint) lastSave = now;
          // token 级增量不逐条刷整页：合并到 ~45ms 一次，Markdown 不会每几
          // 毫秒就重排一遍（那是「输出动画不流畅」的主要来源）。
          if (now.difference(lastPaint) < const Duration(milliseconds: 45) &&
              !checkpoint) {
            continue;
          }
          lastPaint = now;
          liveSession = _sessionById(session.id)
              .copyWith(messages: [...requestMessages, reply]);
          unawaited(_update(liveSession, persist: checkpoint));
        }
      }
      reply = reply.copyWith(
        status: abort.isCompleted ? ReplyStatus.stopped : ReplyStatus.complete,
      );
      if (!abort.isCompleted) unawaited(_notifyReplyDone(liveSession));
    } catch (error) {
      reply = abort.isCompleted
          ? reply.copyWith(status: ReplyStatus.stopped)
          : reply.copyWith(
              status: ReplyStatus.failed,
              error: switch (error) {
                ChatApiException() => error.message,
                TimeoutException() => '模型响应超时，已收到的内容已保留。',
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

  /// 本地对话跑完一轮时，如果人在别的 App 里就发一条通知。
  Future<void> _notifyReplyDone(ChatSession session) async {
    if (appInForeground.value) return;
    var enabled = true;
    try {
      enabled = ref.read(notificationSettingsProvider).value?.finished ?? true;
    } catch (_) {}
    if (!enabled) return;
    await AppNotifications.showFinished(title: session.title, body: '回答已完成');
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
