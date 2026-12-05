import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/deeplink_ui.dart';
import '../messages/message_content.dart';
import '../pets/pet_perch.dart';
import '../pets/pet_stage.dart';
import '../pets/pet_state.dart';
import 'dsh_client.dart';
import 'dsh_timeline.dart';
import 'host_cache.dart';
import 'host_controller.dart';
import 'host_tools_page.dart';
import 'host_interactions.dart';
import 'host_ui.dart';
import 'interaction_panel.dart';
import '../../platform/media_picker.dart';
import 'session_control_sheets.dart';
import 'send_attachments.dart';
import 'session_controls.dart';
import 'running_status.dart';
import 'workspace_files.dart';

/// 一条消息最多带多少张图片。
///
/// 对齐远程主机的官方上限：DSH 的 attachment store 默认
/// `maxImagesPerMessage = 20`（单张 50MB、整条消息 200MB 由主机侧压缩与校验，
/// 客户端这边只按张数截断）。
const int kRemoteImageLimit = 20;

/// 远程会话页。
///
/// `session == null` 时是「新对话」空态：输入框就在底部，发出去才建会话
/// （照 dsh-Go：`session/create` → `session/prompt`）。
class DshConversationPage extends ConsumerStatefulWidget {
  const DshConversationPage({
    super.key,
    required this.connection,
    this.session,
    this.onSessions,
    this.sessionsIcon = Icons.arrow_back,
    this.onBackToList,
    this.drawer,
    this.embedded = false,
    this.onCreated,
    this.readOnly = false,
  });

  final DshHostConnection connection;
  final DshSession? session;
  final VoidCallback? onSessions;
  final IconData sessionsIcon;

  /// 手机上系统返回键：回到会话列表（抽屉开着时先关抽屉）。
  final VoidCallback? onBackToList;

  /// 手机上的会话列表抽屉（宽屏不用，列表就在左边）。
  final Widget? drawer;
  final bool embedded;

  /// 会话建好后回调（宿主控制器据此选中并刷新列表）。
  final ValueChanged<DshSession>? onCreated;

  /// 子智能体的会话只读：不给它发消息。
  final bool readOnly;

  @override
  ConsumerState<DshConversationPage> createState() =>
      _DshConversationPageState();
}

class _DshConversationPageState extends ConsumerState<DshConversationPage> {
  final _draft = TextEditingController();
  final _scroll = ScrollController();
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _timeline = DshTimeline();
  final _perches = PetPerchRegistry();
  late final HostCache _cache;
  late final SessionControls _controls = SessionControls(widget.connection);
  late final DshHostInteractions _interactions = DshHostInteractions(
    widget.connection,
  );
  final _pendingApprovals = <HostApproval>[];
  final _pendingQuestions = <HostQuestionRequest>[];
  StreamSubscription<HostApproval>? _approvalSub;
  StreamSubscription<HostQuestionRequest>? _questionSub;
  final _hiddenIds = <String>{};
  Timer? _cacheWrite;
  Timer? _paint;
  StreamSubscription<Object?>? _subscription;
  Timer? _snapshotTimeout;
  bool _loading = true;
  bool _sending = false;
  bool _paging = false;
  bool _applied = false;
  RemoteSendMode _mode = RemoteSendMode.steer;
  final _pickedImages = <PickedMedia>[];
  final _pickedFiles = <PickedMedia>[];
  int _generation = 0;
  String? _error;
  bool _cached = false;
  bool _changed = false;

  /// 消息列表是否贴着底部（反向列表里 offset 0 就是底）。
  bool _pinned = true;
  double _scrollExtent = 0;
  bool _extentKnown = false;

  bool _lastRunning = false;

  bool get _composing => widget.session == null;
  String get _entry => 'timeline:${widget.session?.id ?? 'new'}';
  bool get _running => _timeline.running;

  @override
  void initState() {
    super.initState();
    _cache = ref.read(hostCacheProvider);
    _timeline.running = widget.session?.running ?? false;
    if (!widget.connection.cachedOnly) {
      unawaited(_controls.load().then((_) => _restoreControls()));
      // 新对话：把主机的默认目录名字读回来，工作区胶囊上直接显示「默认 · 名字」。
      if (_composing) unawaited(_controls.loadDefaultWorkspace());
      if (widget.session != null && !widget.readOnly) _listenInteractions();
    }
    unawaited(_start());
  }

  void _listenInteractions() {
    _interactions.start();
    _approvalSub = _interactions.approvals.stream.listen((approval) {
      if (!mounted) return;
      final session = widget.session;
      if (session != null &&
          approval.sessionId.isNotEmpty &&
          approval.sessionId != session.id) {
        return;
      }
      _pendingApprovals.add(approval);
      setState(() {});
    });
    _questionSub = _interactions.questions.stream.listen((request) {
      if (!mounted) return;
      final session = widget.session;
      if (session != null &&
          request.sessionId.isNotEmpty &&
          request.sessionId != session.id) {
        return;
      }
      _pendingQuestions.add(request);
      setState(() {});
    });
  }

  Future<void> _pickAttachments() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: const Text('图片'),
              subtitle: const Text('会先压缩，一条消息最多 $kRemoteImageLimit 张'),
              onTap: () => Navigator.of(sheet).pop('image'),
            ),
            ListTile(
              leading: const Icon(Icons.attach_file),
              title: const Text('文件'),
              subtitle: const Text('主机支持时才可用，超过 20MB 跳过'),
              onTap: () => Navigator.of(sheet).pop('file'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'image') {
      final room = kRemoteImageLimit - _pickedImages.length;
      if (room <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('一条消息最多 $kRemoteImageLimit 张图片。')),
        );
        return;
      }
      final picked = await MediaPicker.pickImages(max: room);
      if (picked.isEmpty || !mounted) return;
      setState(() {
        _pickedImages.addAll(picked.take(room));
      });
      if (picked.length > room && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('一条消息最多 $kRemoteImageLimit 张图片，后面的先没加。')),
        );
      }
    } else {
      final picked = await MediaPicker.pickFiles(max: 3);
      if (picked.isEmpty || !mounted) return;
      setState(() {
        _pickedFiles.addAll(picked.take(3 - _pickedFiles.length));
      });
    }
  }

  /// 把待发附件变成 prompt 的 content 块：图片直接 base64，文件先换回执。
  /// 审批 / 提问都显示在会话页内部（输入框上方），不占全屏。
  Future<void> _answerApproval(bool allow) async {
    final approval = _pendingApprovals.firstOrNull;
    if (approval == null) return;
    setState(() => _pendingApprovals.remove(approval));
    try {
      await _interactions.answerApproval(approval, allow: allow);
    } catch (error) {
      if (mounted) showHostError(context, error);
    }
  }

  Future<void> _answerQuestions(List<HostAnswer> answers) async {
    final request = _pendingQuestions.firstOrNull;
    if (request == null) return;
    setState(() => _pendingQuestions.remove(request));
    try {
      await _interactions.answerQuestions(request, answers);
    } catch (error) {
      if (mounted) showHostError(context, error);
    }
  }

  HostApproval? get _nextApproval => _pendingApprovals
      .where((item) => !_hiddenIds.contains(item.eventId))
      .firstOrNull;

  HostQuestionRequest? get _nextQuestion => _pendingQuestions
      .where((item) => !_hiddenIds.contains(item.eventId))
      .firstOrNull;

  bool get _hasPending => _nextApproval != null || _nextQuestion != null;

  int get _hiddenWaiting => _pendingApprovals.length + _pendingQuestions.length;

  /// 记住这台主机上一次用的权限模式，新会话直接沿用。
  Future<void> _restoreControls() async {
    if (!mounted) return;
    final saved = await _cache.read(widget.connection.cacheScope, 'controls');
    if (!mounted || saved == null) return;
    final permission = saved['permission'];
    if (permission is String && !_composing) {
      _controls.selectPermission(permission, markTouched: false);
    } else if (permission is String) {
      _controls.selectPermission(permission, markTouched: false);
    }
    final model = saved['model'];
    if (model is String) {
      final match = _controls.models
          .where((item) => item.key == model)
          .firstOrNull;
      if (match != null) {
        _controls.selectModel(match, markTouched: false);
        if (saved['effort'] case final String effort) {
          _controls.selectEffort(effort, markTouched: false);
        }
      }
    }
    if (saved['preset'] case final String preset when _composing) {
      _controls.selectPreset(preset, markTouched: false);
    }
    if (saved['workspace'] case final String workspace when _composing) {
      _controls.selectWorkspace(workspace);
    }
    setState(() {});
  }

  Future<void> _rememberControls() async {
    final files = <String, Object?>{
      'permission': ?_controls.permission,
      'model': ?_controls.model?.key,
      'effort': ?_controls.effort,
      'preset': ?_controls.preset,
      'workspace': ?_controls.workspaceId,
    };
    if (files.isEmpty) return;
    await _cache.save(widget.connection.cacheScope, 'controls', files);
  }

  Future<void> _start() async {
    final cached = await _cache.read(widget.connection.cacheScope, _entry);
    if (!mounted) return;
    if (cached?['draft'] case final String draft when _draft.text.isEmpty) {
      _draft.text = draft;
    }
    if (cached case {'records': final List records} when records.isNotEmpty) {
      setState(() {
        _timeline.snapshot(records, hasMore: cached['hasMore'] == true);
        _timeline.running = false;
        _cached = true;
      });
    }
    if (_composing || widget.connection.cachedOnly) {
      setState(() => _loading = false);
      return;
    }
    _follow();
  }

  /// 这个会话派出去的子智能体；点进去只读看它们的对话。
  Future<void> _showSubagents(BuildContext context) async {
    final parent = widget.session;
    if (parent == null) return;
    // 子智能体的「标题」在父会话的 subagentCatalog 投影里（label），
    // session/list 里的 title 往往还是提示词前几个字。
    final labels = <String, String>{};
    try {
      final values = await widget.connection.projectionsOf(parent);
      final catalog = values?['subagentCatalog'];
      if (catalog is List) {
        for (final item in catalog.whereType<Map>()) {
          final id = item['id'];
          final label = item['label'];
          if (id is String && label is String && label.isNotEmpty) {
            labels[id] = label;
          }
        }
      }
    } catch (_) {}
    if (!context.mounted) return;
    final agents = <DshSession>[];
    for (final item in ref.read(hostProvider).sessions) {
      if (!item.isSubagent || item.parent != parent.id) continue;
      final label = labels[item.id];
      agents.add(
        label == null || label == item.title
            ? item
            : item.copyWith(title: label),
      );
    }
    // 主机只给 catalog、不给 session 行时，补上占位行，点进去照样能看。
    for (final entry in labels.entries) {
      if (agents.any((item) => item.id == entry.key)) continue;
      agents.add(
        DshSession(id: entry.key, title: entry.value, parent: parent.id),
      );
    }
    final picked = await showModalBottomSheet<DshSession>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Text('子智能体', style: Theme.of(sheet).textTheme.titleSmall),
            ),
            if (agents.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('这个会话没有派生子智能体。'),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final agent in agents)
                      ListTile(
                        dense: true,
                        leading: Icon(
                          agent.running
                              ? Icons.play_circle_outline
                              : Icons.account_tree_outlined,
                          size: 20,
                        ),
                        title: Text(
                          agent.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: agent.running ? const Text('运行中') : null,
                        trailing: const Icon(Icons.chevron_right, size: 18),
                        onTap: () => Navigator.of(sheet).pop(agent),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked == null || !context.mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => DshConversationPage(
          connection: widget.connection,
          session: picked,
          readOnly: true,
        ),
      ),
    );
  }

  /// 撤回一条还在排队、没被这一轮消化的消息。
  Future<void> _removeQueued(String itemId) async {
    final session = widget.session;
    if (session == null) return;
    try {
      await widget.connection.call('session/updateQueue', {
        'request': {
          'sessionId': session.id,
          'itemId': itemId,
          'action': {'kind': 'remove'},
        },
      });
    } catch (error) {
      if (mounted) showHostError(context, error);
    }
  }

  /// 把「这一轮是否在跑」回报给宿主控制器，列表上的呼吸点才能实时。
  void _syncRunning() {
    final session = widget.session;
    if (session == null || widget.embedded == false) return;
    if (_timeline.running == _lastRunning) return;
    _lastRunning = _timeline.running;
    ref.read(hostProvider.notifier).setRunning(session.id, _lastRunning);
  }

  void _follow() {
    final session = widget.session;
    if (session == null) return;
    final generation = ++_generation;
    unawaited(_subscription?.cancel());
    _snapshotTimeout?.cancel();
    _snapshotTimeout = Timer(const Duration(seconds: 15), () {
      if (!mounted || generation != _generation || !_loading) return;
      _generation++;
      unawaited(_subscription?.cancel());
      setState(() {
        _loading = false;
        _error = '主机没有返回会话记录。';
      });
      _reconnectHost();
    });
    _subscription = widget.connection
        .follow(session)
        .listen(
          (frame) {
            if (!mounted || generation != _generation) return;
            final snapshot =
                frame is Map &&
                frame['type'] == 'snapshot' &&
                frame['records'] is List;
            if (snapshot) {
              _paint?.cancel();
              _paint = null;
              setState(() {
                _snapshotTimeout?.cancel();
                _timeline.snapshot(
                  frame['records'] as List,
                  hasMore: frame['hasMore'] == true,
                  projections: frame['projections'],
                );
                _cached = false;
                _loading = false;
                _error = null;
                _queueCache();
              });
            } else {
              // 事件先落进 timeline（同步、不能丢），界面按 ~40ms 合批刷新：
              // token 级别的帧如果每帧都 setState，整页（含 Markdown）会被拖着
              // 反复重排，看起来一顿一顿的。
              final old = _timeline.latestSequence;
              _timeline.accept(frame);
              if (_timeline.latestSequence != old) _queueCache();
              _schedulePaint();
            }
            _syncRunning();
          },
          onError: (Object error) {
            if (!mounted || generation != _generation) return;
            _snapshotTimeout?.cancel();
            setState(() {
              _loading = false;
              _error = hostError(error);
            });
            _reconnectHost();
          },
          onDone: () {
            if (!mounted || generation != _generation) return;
            _snapshotTimeout?.cancel();
            setState(() {
              _loading = false;
              _error ??= '会话连接已关闭。';
            });
            _reconnectHost();
          },
        );
  }

  /// 流式内容合批：最多 40ms 刷一次。
  void _schedulePaint() {
    if (_paint != null) return;
    _paint = Timer(const Duration(milliseconds: 40), () {
      _paint = null;
      if (mounted) setState(() {});
    });
  }

  void _reconnectHost() {
    if (widget.embedded && mounted) {
      unawaited(
        ref.read(hostProvider.notifier).reconnect(source: widget.connection),
      );
    }
  }

  void _queueCache() {
    _changed = true;
    _cacheWrite ??= Timer(const Duration(milliseconds: 700), _flushCache);
  }

  void _flushCache() {
    _cacheWrite?.cancel();
    _cacheWrite = null;
    if (!_changed) return;
    _changed = false;
    unawaited(
      _cache.save(widget.connection.cacheScope, _entry, {
        ..._timeline.toCache(),
        'draft': _draft.text,
      }),
    );
  }

  /// 反向列表里的「贴底」：只有本来就在底部时才跟随新内容；用户往上翻去读
  /// 旧消息时，新内容长出来不会把他拽回底部。
  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    // 消息正文里的可选文本、输入框内部也有 Scrollable，它们的通知会冒泡上来；
    // 只认消息列表自己的那一个（深度 0）。
    if (notification.depth != 0) return false;
    if (_jumpingToBottom) return false;
    _updatePinned(notification.metrics.pixels <= 24);
    return false;
  }

  /// 正在执行「回到底部」的动画：这段时间别让补偿/翻页打断它。
  bool _jumpingToBottom = false;

  void _updatePinned(bool value) {
    if (value == _pinned) return;
    _pinned = value;
    // 滚动通知可能是在布局/绘制里发出来的，挪到帧后再 setState。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  /// 内容长高时补偿滚动位置：用户在读的位置不动。
  bool _onMetrics(ScrollMetricsNotification notification) {
    if (notification.depth != 0) return false;
    final max = notification.metrics.maxScrollExtent;
    final delta = max - _scrollExtent;
    _scrollExtent = max;
    if (!_extentKnown) {
      _extentKnown = true;
      return false;
    }
    if (delta <= 0 || _pinned || _jumpingToBottom || !_scroll.hasClients) {
      return false;
    }
    final target = (_scroll.offset + delta).clamp(0.0, max);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(target.clamp(0.0, _scroll.position.maxScrollExtent));
    });
    return false;
  }

  void _scrollToBottom() {
    if (!_scroll.hasClients) return;
    _jumpingToBottom = true;
    _updatePinned(true);
    _scroll
        .animateTo(
          0,
          duration: DlMotion.of(context, DlMotion.standard),
          curve: DlMotion.std,
        )
        .whenComplete(() {
          _jumpingToBottom = false;
          if (mounted) _updatePinned(true);
        });
  }

  Future<void> _loadOlder() async {
    final session = widget.session;
    final seq = _timeline.firstSequence;
    if (session == null || seq == null || _paging) return;
    setState(() => _paging = true);
    try {
      final result = await widget.connection.call('session/page', {
        'request': {
          'address': session.address,
          'beforeSeq': seq,
          'throughSeq': _timeline.latestSequence,
          'maxMessages': 60,
        },
      });
      if (!mounted) return;
      if (result case {'records': final List records}) {
        setState(() {
          _timeline.prepend(records, hasMore: result['hasMore'] == true);
          _queueCache();
        });
      } else {
        throw const DshException('主机没有返回历史记录。');
      }
    } catch (error) {
      if (mounted) showHostError(context, error);
    } finally {
      if (mounted) setState(() => _paging = false);
    }
  }

  Future<void> _send({bool stop = false}) async {
    if (_sending) return;
    if (stop) {
      final session = widget.session;
      if (session == null) return;
      setState(() => _sending = true);
      try {
        await widget.connection.stop(session);
      } catch (error) {
        if (mounted) showHostError(context, error);
      } finally {
        if (mounted) setState(() => _sending = false);
      }
      return;
    }
    final text = _draft.text.trim();
    if (text.isEmpty) return;
    final mode = _mode;
    setState(() => _sending = true);
    try {
      // 已经有会话时，先把还没落地的设置补上；新对话在 create 回调里做。
      final existing = widget.session;
      if (existing != null && !_applied) {
        final problems = await _controls.applyTo(existing.id);
        _applied = true;
        await _rememberControls();
        if (problems.isNotEmpty && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('部分设置没有生效：${problems.join('；')}')),
          );
        }
      }
      final running = existing != null && _running;
      if (running && mode == RemoteSendMode.interrupt) {
        await widget.connection.stop(existing);
      }
      // 新对话与已有会话走同一条发送路径：附件（图片内联、文件先传）跟消息一起发。
      final result = await sendPromptWithAttachments(
        connection: widget.connection,
        session: existing,
        create: () async {
          final created = await widget.connection.createSession(
            cwd: _cwd,
            workspaceId: _controls.workspaceId,
            agentPreset: _controls.preset,
          );
          final problems = await _controls.applyTo(created.id, all: true);
          await _rememberControls();
          if (problems.isNotEmpty && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('部分设置没有生效：${problems.join('；')}')),
            );
          }
          return created;
        },
        text: text,
        images: _pickedImages,
        files: _pickedFiles,
        mode: running && mode == RemoteSendMode.steer ? 'steer' : 'queue',
      );
      if (!mounted) return;
      setState(() {
        _pickedImages.clear();
        _pickedFiles.clear();
      });
      if (result.created) widget.onCreated?.call(result.session);
      if (result.imagesAsFiles) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('这个模型读不了图片，已经改成文件发过去了。')));
      }
      if (running && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(switch (mode) {
              RemoteSendMode.steer => '已插话，AI 下一步会看到',
              RemoteSendMode.interrupt => '已打断这一轮并重新发送',
              RemoteSendMode.queue => '已排队，这一轮结束后发送',
            }),
          ),
        );
      }
      if (mounted && _draft.text.trim() == text) {
        _draft.clear();
        _queueCache();
      }
    } catch (error) {
      if (mounted) showHostError(context, error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String? get _cwd => widget.session?.cwd;

  @override
  void dispose() {
    _generation++;
    _paint?.cancel();
    _flushCache();
    _snapshotTimeout?.cancel();
    unawaited(_subscription?.cancel());
    _scroll.dispose();
    _draft.dispose();
    _controls.dispose();
    unawaited(_approvalSub?.cancel());
    unawaited(_questionSub?.cancel());
    _interactions.dispose();
    _perches.dispose();
    super.dispose();
  }

  /// 宠物现在该是什么状态：等人 > 出错 > 正在跑 > 待机。
  PetMood get _petMood {
    if (_hasPending) return PetMood.attention;
    if (_error != null) return PetMood.error;
    if (_running) return PetMood.thinking;
    return PetMood.idle;
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.embedded ? ref.watch(hostProvider) : null;
    final offline =
        widget.connection.cachedOnly ||
        host?.reconnecting == true ||
        host?.error != null ||
        _error != null;
    final theme = Theme.of(context);
    final rows = _timeline.rows.toList();
    return PopScope(
      // 手机（有抽屉）时，返回键先关抽屉、再回列表；推入的独立页面照常返回。
      canPop: widget.drawer == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final scaffold = _scaffoldKey.currentState;
        if (scaffold != null && scaffold.isDrawerOpen) {
          scaffold.closeDrawer();
          return;
        }
        widget.onBackToList?.call();
      },
      child: Scaffold(
        key: _scaffoldKey,
        drawer: widget.drawer,
        appBar: _bar(offline, rows.isNotEmpty),
        body: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: DlSpace.readingWidth),
              // 宠物层盖在上面：落点由下面的 PetPerch 报上来，宠物站在最高的那个
              // 胶囊的顶边上（输入框上方那排设置胶囊）。
              child: PetPerchScope(
                registry: _perches,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Column(
                      children: [
                        if (_loading || host?.reconnecting == true)
                          const LinearProgressIndicator(minHeight: 2),
                        if (_cached)
                          _Banner(
                            text: '正在显示本地历史',
                            trailing: TextButton(
                              onPressed: () {
                                setState(() {
                                  _loading = true;
                                  _error = null;
                                });
                                _follow();
                              },
                              child: const Text('同步'),
                            ),
                          ),
                        if ((host?.error ?? _error) case final value?)
                          _Banner(
                            text: value,
                            error: true,
                            trailing: TextButton(
                              onPressed: () {
                                if (widget.embedded) {
                                  _reconnectHost();
                                } else {
                                  setState(() {
                                    _loading = true;
                                    _error = null;
                                  });
                                  _follow();
                                }
                              },
                              child: const Text('重连'),
                            ),
                          ),
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              NotificationListener<ScrollMetricsNotification>(
                                onNotification: _onMetrics,
                                child: NotificationListener<ScrollNotification>(
                                  onNotification: _onScroll,
                                  child: _composing && rows.isEmpty
                                      ? _NewConversationHint(running: _sending)
                                      : _Messages(
                                          timeline: _timeline,
                                          paging: _paging,
                                          offline: offline,
                                          controller: _scroll,
                                          connection: widget.connection,
                                          session: widget.session,
                                          onOlder: _loadOlder,
                                        ),
                                ),
                              ),
                              Positioned(
                                right: 14,
                                bottom: 10,
                                child: DlScrollToBottom(
                                  visible: !_pinned,
                                  onTap: _scrollToBottom,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (widget.readOnly)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.account_tree_outlined,
                                  size: 15,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    '子智能体会话 · 只读，不能给它发消息',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (!offline && !widget.readOnly)
                          PetPerch(
                            kind: PetPerchKind.capsule,
                            child: AnimatedBuilder(
                              animation: _controls,
                              builder: (context, _) => RemoteControlBar(
                                controls: _controls,
                                composing: _composing,
                                enabled: !_sending,
                              ),
                            ),
                          ),
                        if (!offline && _hiddenWaiting > 0 && !_hasPending)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                            child: Material(
                              color: theme.colorScheme.secondaryContainer,
                              borderRadius: DlShape.radiusSm,
                              child: InkWell(
                                borderRadius: DlShape.radiusSm,
                                onTap: () => setState(_hiddenIds.clear),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    10,
                                    7,
                                    8,
                                    7,
                                  ),
                                  child: Row(
                                    children: [
                                      const DlStatusDot(size: 6),
                                      const SizedBox(width: 7),
                                      Expanded(
                                        child: Text(
                                          _pendingQuestions.isNotEmpty
                                              ? '主机在等你回答（$_hiddenWaiting）'
                                              : '有 $_hiddenWaiting 项等待你确认',
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                                color: theme
                                                    .colorScheme
                                                    .onSecondaryContainer,
                                              ),
                                        ),
                                      ),
                                      Icon(
                                        Icons.chevron_right,
                                        size: 17,
                                        color: theme
                                            .colorScheme
                                            .onSecondaryContainer,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (!offline && _hasPending)
                          InteractionPanel(
                            approval: _nextApproval,
                            question: _nextApproval == null
                                ? _nextQuestion
                                : null,
                            onApproval: (allow) =>
                                unawaited(_answerApproval(allow)),
                            onAnswer: (answers) =>
                                unawaited(_answerQuestions(answers)),
                            onSkip: () => setState(() {
                              final approval = _nextApproval;
                              final question = _nextQuestion;
                              if (approval != null) {
                                _hiddenIds.add(approval.eventId);
                              }
                              if (question != null) {
                                _hiddenIds.add(question.eventId);
                              }
                            }),
                          ),
                        if (!offline &&
                            (_timeline.goal != null ||
                                _timeline.todos.isNotEmpty ||
                                _timeline.planMode))
                          _GoalPlanBars(
                            goal: _timeline.goal,
                            planMode: _timeline.planMode,
                            todos: _timeline.todos,
                          ),
                        if (!offline &&
                            !widget.readOnly &&
                            _timeline.queued.isNotEmpty)
                          _QueuedBar(
                            items: _timeline.queued,
                            onRemove: (id) => unawaited(_removeQueued(id)),
                          ),
                        if (_running && !offline && !_composing)
                          RunningStatusLine(
                            phase: runningPhaseOf(_timeline.rows),
                          ),
                        if (_pickedImages.isNotEmpty || _pickedFiles.isNotEmpty)
                          _AttachmentStrip(
                            images: _pickedImages,
                            files: _pickedFiles,
                            onRemoveImage: (item) =>
                                setState(() => _pickedImages.remove(item)),
                            onRemoveFile: (item) =>
                                setState(() => _pickedFiles.remove(item)),
                          ),
                        if (!widget.readOnly)
                          PetPerch(
                            kind: PetPerchKind.composer,
                            child: _Composer(
                              controller: _draft,
                              enabled: !offline,
                              sending: _sending,
                              running: _running && !_composing,
                              mode: _mode,
                              onModeChanged: (value) =>
                                  setState(() => _mode = value),
                              autofocus: _composing,
                              placeholder: _composing ? '给主机发消息…' : '接着问…',
                              onChanged: () => _queueCache(),
                              onSend: () => unawaited(_send()),
                              onStop: () => unawaited(_send(stop: true)),
                              onAttach: () => unawaited(_pickAttachments()),
                            ),
                          ),
                      ],
                    ),
                    Positioned.fill(
                      child: PetStage(
                        mood: host?.error != null ? PetMood.error : _petMood,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _bar(bool offline, bool hasRows) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final session = widget.session;
    final subtitle = _composing
        ? '还没有创建会话'
        : [
            if (session?.cwd case final cwd? when cwd.isNotEmpty) cwd,
            widget.connection.transport,
          ].join(' · ');
    final showMenu =
        widget.onSessions != null || (widget.embedded && widget.drawer != null);
    return AppBar(
      automaticallyImplyLeading: !widget.embedded && !showMenu,
      leading: !showMenu
          ? null
          : SizedBox(
              width: 44,
              child: IconButton(
                tooltip: '会话列表',
                onPressed:
                    widget.onSessions ??
                    () => _scaffoldKey.currentState?.openDrawer(),
                icon: Icon(widget.sessionsIcon, size: 21),
              ),
            ),
      titleSpacing: showMenu ? 4 : 16,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            session?.title ?? '新对话',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontSize: 15,
              height: 1.3,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 1),
          Row(
            children: [
              if (_running && !_composing) ...[
                const DlStatusDot(size: 5),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 11,
                    height: 1.25,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      actions: [
        if (!widget.readOnly && session != null)
          _AppBarKey(
            tooltip: '子智能体',
            icon: Icons.account_tree_outlined,
            onPressed: () => unawaited(_showSubagents(context)),
          ),
        _AppBarKey(
          tooltip: '后台任务',
          icon: Icons.receipt_long_outlined,
          onPressed: offline || _composing || session == null
              ? null
              : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => HostJobsPage(
                      connection: widget.connection,
                      session: session,
                    ),
                  ),
                ),
        ),
        _AppBarKey(
          tooltip: '工作区文件',
          icon: Icons.folder_outlined,
          onPressed: offline || session == null
              ? null
              : () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => DshFilesPage(
                      connection: widget.connection,
                      session: session,
                    ),
                  ),
                ),
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}

class _AppBarKey extends StatelessWidget {
  const _AppBarKey({
    required this.icon,
    required this.onPressed,
    required this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String tooltip;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 44,
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: 21,
      padding: EdgeInsets.zero,
      icon: Icon(icon),
    ),
  );
}

/// 目标与计划：主机设了才出现，收在输入框上方。
class _GoalPlanBars extends StatefulWidget {
  const _GoalPlanBars({
    required this.goal,
    required this.planMode,
    required this.todos,
  });

  final String? goal;
  final bool planMode;
  final List<DshTodo> todos;

  @override
  State<_GoalPlanBars> createState() => _GoalPlanBarsState();
}

class _GoalPlanBarsState extends State<_GoalPlanBars> {
  bool _goalOpen = false;
  bool _planOpen = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final goal = widget.goal;
    final done = widget.todos.where((todo) => todo.done).length;
    Widget row({
      required IconData icon,
      required String title,
      required String detail,
      VoidCallback? onTap,
      bool expanded = false,
    }) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: DlShape.radiusSm,
        child: InkWell(
          onTap: onTap,
          borderRadius: DlShape.radiusSm,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
            child: Row(
              children: [
                Icon(icon, size: 15, color: scheme.onSurfaceVariant),
                const SizedBox(width: 7),
                Text(
                  title,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    detail,
                    maxLines: expanded ? 12 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                ),
                if (onTap != null)
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (goal != null)
          row(
            icon: Icons.flag_outlined,
            title: '目标',
            detail: goal,
            expanded: _goalOpen,
            onTap: () => setState(() => _goalOpen = !_goalOpen),
          ),
        if (widget.todos.isNotEmpty)
          row(
            icon: Icons.checklist_rtl,
            title: '计划',
            detail: '$done/${widget.todos.length}',
            expanded: _planOpen,
            onTap: () => setState(() => _planOpen = !_planOpen),
          )
        else if (widget.planMode)
          row(icon: Icons.checklist_rtl, title: '计划模式', detail: '已开启'),
        if (_planOpen && widget.todos.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            child: Container(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: DlShape.radiusSm,
              ),
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final todo in widget.todos)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            todo.done
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked,
                            size: 14,
                            color: todo.done
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              todo.text,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: todo.done
                                    ? scheme.onSurfaceVariant
                                    : scheme.onSurface,
                                decoration: todo.done
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// 排队中的消息（还没被这一轮消化），可以逐条撤回。
class _QueuedBar extends StatelessWidget {
  const _QueuedBar({required this.items, required this.onRemove});

  final List<DshQueued> items;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          borderRadius: DlShape.radiusSm,
        ),
        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.hourglass_empty, size: 13, color: scheme.primary),
                const SizedBox(width: 6),
                Text(
                  '排队中 · ${items.length}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 120),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.only(top: 2),
                children: [
                  for (final item in items)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.text.isEmpty ? '（附件消息）' : item.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        SizedBox.square(
                          dimension: 28,
                          child: IconButton(
                            tooltip: '撤回',
                            padding: EdgeInsets.zero,
                            iconSize: 15,
                            onPressed: () => onRemove(item.id),
                            icon: Icon(
                              Icons.close,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 待发附件：图片缩略图 + 文件胶囊，可逐个移除。
class _AttachmentStrip extends StatelessWidget {
  const _AttachmentStrip({
    required this.images,
    required this.files,
    required this.onRemoveImage,
    required this.onRemoveFile,
  });

  final List<PickedMedia> images;
  final List<PickedMedia> files;
  final ValueChanged<PickedMedia> onRemoveImage;
  final ValueChanged<PickedMedia> onRemoveFile;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: SizedBox(
        height: 58,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final image in images)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: _AttachmentChip(
                  onRemove: () => onRemoveImage(image),
                  child: ClipRRect(
                    borderRadius: DlShape.radiusSm,
                    child: Image.file(
                      image.file,
                      width: 52,
                      height: 52,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        width: 52,
                        height: 52,
                        color: scheme.surfaceContainerHigh,
                        child: Icon(
                          Icons.broken_image_outlined,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            for (final file in files)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: _AttachmentChip(
                  onRemove: () => onRemoveFile(file),
                  child: Container(
                    height: 52,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: DlShape.radiusSm,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.insert_drive_file_outlined,
                          size: 15,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 140),
                          child: Text(
                            file.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AttachmentChip extends StatelessWidget {
  const _AttachmentChip({required this.child, required this.onRemove});

  final Widget child;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(
          right: -4,
          top: -4,
          child: InkWell(
            onTap: onRemove,
            customBorder: const CircleBorder(),
            child: Container(
              width: 18,
              height: 18,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                shape: BoxShape.circle,
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Icon(Icons.close, size: 12, color: scheme.onSurface),
            ),
          ),
        ),
      ],
    );
  }
}

/// 远程消息里的图片：按需向主机要字节（session/attachment）。
class _RemoteImage extends StatefulWidget {
  const _RemoteImage({
    required this.connection,
    required this.sessionId,
    required this.image,
  });

  final DshHostConnection connection;
  final String sessionId;
  final DshImage image;

  @override
  State<_RemoteImage> createState() => _RemoteImageState();
}

class _RemoteImageState extends State<_RemoteImage> {
  late final Future<Uint8List?> _bytes = _load();

  Future<Uint8List?> _load() async {
    final request = {
      'sessionId': widget.sessionId,
      'attachmentId': widget.image.attachmentId,
    };
    for (final payload in [
      <String, Object?>{...request, 'attachment': widget.image.raw},
      request,
    ]) {
      try {
        final value = await widget.connection.call('session/attachment', {
          'request': payload,
        });
        if (value case {'data': final String data}) return base64Decode(data);
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  void _open(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (dialog) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: FutureBuilder<Uint8List?>(
          future: _bytes,
          builder: (context, snapshot) => snapshot.data == null
              ? const SizedBox(
                  height: 200,
                  child: Center(child: Text('图片加载失败')),
                )
              : InteractiveViewer(
                  child: Image.memory(snapshot.data!, fit: BoxFit.contain),
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<Uint8List?>(
      future: _bytes,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Container(
            width: 160,
            height: 120,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: DlShape.radiusSm,
            ),
            child: const Center(
              child: SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final bytes = snapshot.data;
        if (bytes == null) {
          return Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: DlShape.radiusSm,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.broken_image_outlined,
                  size: 15,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Text('图片加载失败', style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          );
        }
        return GestureDetector(
          onTap: () => _open(context),
          child: ClipRRect(
            borderRadius: DlShape.radiusSm,
            child: Image.memory(
              bytes,
              height: 180,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        );
      },
    );
  }
}

/// 一组图片。
class _ImageStrip extends StatelessWidget {
  const _ImageStrip({
    required this.images,
    required this.connection,
    required this.sessionId,
  });

  final List<DshImage> images;
  final DshHostConnection connection;
  final String? sessionId;

  @override
  Widget build(BuildContext context) {
    if (images.isEmpty || sessionId == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final image in images)
            _RemoteImage(
              connection: connection,
              sessionId: sessionId!,
              image: image,
            ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.text, this.trailing, this.error = false});

  final String text;
  final Widget? trailing;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(DlSpace.gutter, 0, 8, 4),
      child: Row(
        children: [
          Icon(
            error ? Icons.error_outline : Icons.history,
            size: 14,
            color: error ? scheme.error : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: error ? scheme.error : scheme.onSurfaceVariant,
              ),
            ),
          ),
          if (trailing != null) ?trailing,
        ],
      ),
    );
  }
}

/// 新会话空态：一句欢迎语 + 怎么用的提示。
class _NewConversationHint extends StatelessWidget {
  const _NewConversationHint({required this.running});

  final bool running;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Align(
      alignment: const Alignment(0, -0.15),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.link_rounded, size: 24, color: scheme.primary),
            ),
            const SizedBox(height: 14),
            Text(
              '想做点什么？',
              style: DlType.textTheme.displaySmall?.copyWith(
                fontSize: 22,
                fontWeight: FontWeight.w300,
                color: scheme.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '在下面写第一句话，发出后才会创建会话。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Messages extends StatefulWidget {
  const _Messages({
    required this.timeline,
    required this.paging,
    required this.offline,
    required this.controller,
    required this.connection,
    required this.session,
    required this.onOlder,
  });

  final DshTimeline timeline;
  final bool paging;
  final bool offline;
  final ScrollController controller;
  final DshHostConnection connection;
  final DshSession? session;
  final Future<void> Function() onOlder;

  /// 换轮 22 / 同轮 8 / 过程行 0 / 卡片 12。
  static double _gap(DshRowKind? above, DshRowKind kind) => switch (kind) {
    DshRowKind.user => above == null ? 4 : DlSpace.betweenTurns,
    DshRowKind.tool => 0,
    DshRowKind.context => 6,
    DshRowKind.notice => 10,
    DshRowKind.delivery => 12,
    DshRowKind.assistant => above == DshRowKind.assistant ? 6 : DlSpace.inTurn,
  };

  /// 整段会话交付过的文件，按路径去重，新的在前。
  static List<DshDeliveredFile> _deliveries(List<DshTimelineRow> rows) {
    final files = <String, DshDeliveredFile>{};
    for (final row in rows) {
      if (row.kind != DshRowKind.delivery) continue;
      for (final file in row.files) {
        files[file.path] = file;
      }
    }
    return files.values
        .toList(growable: false)
        .reversed
        .toList(growable: false);
  }

  /// 把「已经结束的一轮」整体折起来：这一轮里的思考与工具调用都收进一块，
  /// 只把这一轮的正文留在外面。正在跑的那一轮不折。
  static List<_Piece> _pieces(DshTimeline timeline) {
    final pieces = <_Piece>[];
    final group = <DshTimelineRow>[];
    var groupTurn = '';

    void flush() {
      if (group.isEmpty) return;
      final rows = [...group];
      final turn = groupTurn;
      group.clear();
      if (!timeline.isTurnFinished(turn)) {
        pieces.addAll(rows.map(_RowPiece.new));
        return;
      }
      final entries = <Object>[];
      final answers = <DshTimelineRow>[];
      var tools = 0;
      for (final row in rows) {
        switch (row.kind) {
          case DshRowKind.assistant:
            if (row.reasoning.isNotEmpty) entries.add(row.reasoning);
            if (row.text.isNotEmpty) {
              answers.add(row.copyWith(reasoning: ''));
            }
          case DshRowKind.tool:
            tools++;
            entries.add(row);
          default:
            entries.add(row);
        }
      }
      if (entries.isNotEmpty) {
        pieces.add(
          _FoldPiece(
            turn: turn,
            entries: entries,
            duration: timeline.turnDuration(turn),
            tools: tools,
          ),
        );
      }
      pieces.addAll(answers.map(_RowPiece.new));
    }

    for (final row in timeline.rows) {
      if (row.kind == DshRowKind.delivery) continue;
      if (row.kind == DshRowKind.user) {
        flush();
        pieces.add(_RowPiece(row));
        continue;
      }
      if (group.isNotEmpty && groupTurn != row.turn) flush();
      groupTurn = row.turn;
      group.add(row);
    }
    flush();
    return pieces;
  }

  @override
  State<_Messages> createState() => _MessagesState();
}

class _MessagesState extends State<_Messages> {
  /// 自动翻页的节流。
  DateTime _lastAuto = DateTime.fromMillisecondsSinceEpoch(0);

  /// 主机说还有，但翻上来没有新东西：不再自动问第二次。
  bool _stalled = false;

  @override
  void initState() {
    super.initState();
    _scheduleFill();
  }

  @override
  void didUpdateWidget(_Messages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session?.id != widget.session?.id) {
      _stalled = false;
      _lastAuto = DateTime.fromMillisecondsSinceEpoch(0);
    }
    _scheduleFill();
  }

  bool get _canAutoLoad =>
      widget.timeline.hasMore &&
      !widget.paging &&
      !widget.offline &&
      widget.session != null &&
      !_stalled;

  /// 一屏还没铺满、主机又还有更早的消息：自己往上补，别让用户对着空白等。
  void _scheduleFill() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_canAutoLoad) return;
      final controller = widget.controller;
      if (!controller.hasClients) return;
      // reverse 列表里 extentAfter 就是「离更早那端还有多远」。
      if (controller.position.extentAfter > 240) return;
      unawaited(_autoLoad());
    });
  }

  /// 往更早那边翻一页。翻完还是没铺满就继续补。
  Future<void> _autoLoad() async {
    if (!_canAutoLoad) return;
    final now = DateTime.now();
    // 一节一节往上补，别把主机刷爆。
    if (now.difference(_lastAuto) < const Duration(milliseconds: 450)) return;
    _lastAuto = now;
    final before = widget.timeline.firstSequence;
    await widget.onOlder();
    if (!mounted) return;
    if (widget.timeline.firstSequence == before) {
      _stalled = true;
      return;
    }
    _scheduleFill();
  }

  /// 慢慢往上滑、离更早那端还剩不到一屏时就自动加载。
  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (!_canAutoLoad) return false;
    if (notification.metrics.extentAfter < 560) {
      // 滚动通知是在布局/绘制里发出来的，这时候 setState 会被拦；挪到帧后。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_autoLoad());
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final timeline = widget.timeline;
    final rows = timeline.rows.toList(growable: false);
    final files = _Messages._deliveries(rows);
    final shown = _Messages._pieces(timeline).reversed.toList(growable: false);
    final head = files.isEmpty ? 0 : 1;
    // 行是流式追加的（新的一行总是插在 index 0）：不给 ListView 这个「键 → 新
    // 下标」的映射，它会把每个下标都当成新元素，展开中的工具调用就被收起。
    final indexByKey = <Key, int>{
      for (var i = 0; i < shown.length; i++) ValueKey(shown[i].key): i + head,
    };
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: ListView.builder(
        controller: widget.controller,
        reverse: true,
        findChildIndexCallback: (key) => indexByKey[key],
        padding: const EdgeInsets.fromLTRB(
          DlSpace.gutter,
          10,
          DlSpace.gutter,
          6,
        ),
        itemCount: shown.length + head + (timeline.hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          // reverse 列表里 index 0 是最底下：交付文件卡固定放在会话末尾。
          if (index == 0 && head == 1) {
            return Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 2),
              child: _DeliveryCard(
                files: files,
                offline: widget.offline || widget.session == null,
                onOpen: (file) => openWorkspaceFile(
                  context,
                  widget.connection,
                  widget.session!,
                  file.path,
                ),
              ),
            );
          }
          final position = index - head;
          if (position == shown.length) {
            // 上面这格是「更早的消息」：平时不占地方（滑到顶自动加载），
            // 正在翻页时给个转圈，离线时才留一个按钮兜底。
            if (widget.paging) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox.square(
                      dimension: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.6,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '正在加载更早的消息…',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              );
            }
            if (!widget.offline) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Center(
                child: TextButton(onPressed: null, child: const Text('加载更早消息')),
              ),
            );
          }
          final piece = shown[position];
          // reverse 视图里「上面」是索引更大的那一项。
          final aboveKind = position + 1 < shown.length
              ? shown[position + 1].kind
              : null;
          final gap = piece is _FoldPiece
              ? DlSpace.inTurn
              : _Messages._gap(aboveKind, piece.kind);
          return RepaintBoundary(
            key: ValueKey(piece.key),
            child: Padding(
              padding: EdgeInsets.only(top: gap, bottom: 0),
              child: switch (piece) {
                _RowPiece(:final row) => _TimelineItem(
                  line: row,
                  connection: widget.connection,
                  session: widget.session,
                  offline: widget.offline || widget.session == null,
                ),
                _FoldPiece() => _TurnFold(
                  piece: piece,
                  connection: widget.connection,
                  session: widget.session,
                  offline: widget.offline || widget.session == null,
                ),
              },
            ),
          );
        },
      ),
    );
  }
}

/// 列表里的一项：一条原始行，或者一轮折叠。
sealed class _Piece {
  String get key;
  DshRowKind get kind;
}

class _RowPiece extends _Piece {
  _RowPiece(this.row);
  final DshTimelineRow row;
  @override
  String get key => row.id;
  @override
  DshRowKind get kind => row.kind;
}

class _FoldPiece extends _Piece {
  _FoldPiece({
    required this.turn,
    required this.entries,
    required this.duration,
    required this.tools,
  });

  final String turn;

  /// 这一轮的过程：DshTimelineRow（工具 / 上下文）或 String（一段思考）。
  final List<Object> entries;
  final Duration? duration;
  final int tools;

  @override
  String get key => 'fold:$turn';
  @override
  DshRowKind get kind => DshRowKind.tool;

  String get label {
    final parts = <String>['工作了 ${_durationLabel(duration)}'];
    if (tools > 0) parts.add('$tools 个工具调用');
    final thinking = entries.whereType<String>().length;
    if (thinking > 0) parts.add('$thinking 段思考');
    return parts.join(' · ');
  }
}

String _durationLabel(Duration? duration) {
  if (duration == null) return '一会儿';
  final seconds = duration.inSeconds;
  if (seconds < 60) return '$seconds 秒';
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  return '$minutes 分 $rest 秒';
}

/// 一轮结束后的折叠块：一行「工作了多久 · 几个工具」，点开才是那些卡片。
class _TurnFold extends StatefulWidget {
  const _TurnFold({
    required this.piece,
    required this.connection,
    required this.session,
    required this.offline,
  });

  final _FoldPiece piece;
  final DshHostConnection connection;
  final DshSession? session;
  final bool offline;

  @override
  State<_TurnFold> createState() => _TurnFoldState();
}

class _TurnFoldState extends State<_TurnFold> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: DlShape.radiusSm,
            onTap: () => setState(() => _open = !_open),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 30),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.bolt_outlined,
                      size: 15,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        widget.piece.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontSize: 12.5,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: DlMotion.of(context, DlMotion.standard),
                      curve: DlMotion.std,
                      child: Icon(
                        Icons.expand_more,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        DlReveal(
          expanded: _open,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final entry in widget.piece.entries)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: switch (entry) {
                    final String thinking => MessageReasoning(
                      thinking,
                      streaming: false,
                    ),
                    final DshTimelineRow row => _TimelineItem(
                      line: row,
                      connection: widget.connection,
                      session: widget.session,
                      offline: widget.offline,
                    ),
                    _ => const SizedBox.shrink(),
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TimelineItem extends StatelessWidget {
  const _TimelineItem({
    required this.line,
    required this.connection,
    required this.session,
    required this.offline,
  });

  final DshTimelineRow line;
  final DshHostConnection connection;
  final DshSession? session;
  final bool offline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    switch (line.kind) {
      case DshRowKind.user:
        return Align(
          alignment: Alignment.centerRight,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 520),
            margin: const EdgeInsets.only(left: 48),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              borderRadius: DlShape.radiusLg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (line.text.isNotEmpty)
                  MessageContent(line.text, color: scheme.onSecondaryContainer),
                _ImageStrip(
                  images: line.images,
                  connection: connection,
                  sessionId: session?.id,
                ),
              ],
            ),
          ),
        );
      case DshRowKind.assistant:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (line.reasoning.isNotEmpty)
              MessageReasoning(
                line.reasoning,
                streaming: line.state == 'streaming' && line.text.isEmpty,
              ),
            if (line.text.isNotEmpty)
              MessageContent(line.text, streaming: line.state == 'streaming'),
            _ImageStrip(
              images: line.images,
              connection: connection,
              sessionId: session?.id,
            ),
          ],
        );
      case DshRowKind.delivery:
        return _DeliveryCard(
          files: line.files,
          offline: offline,
          onOpen: (file) =>
              openWorkspaceFile(context, connection, session!, file.path),
        );
      case DshRowKind.tool:
        return _ToolView(
          line: line,
          connection: connection,
          sessionId: session?.id,
        );
      case DshRowKind.context:
      case DshRowKind.notice:
        return MessageActivity(
          icon: line.kind == DshRowKind.context
              ? Icons.layers_outlined
              : Icons.info_outline,
          title: line.title,
          detail: line.detail.isEmpty ? null : line.detail,
          failed: line.kind == DshRowKind.notice,
          children: [
            if (line.text.isNotEmpty)
              MessageContent(line.text, secondary: true),
          ],
        );
    }
  }
}

/// 工具行：32 高一行，展开是等宽代码井。
class _ToolView extends StatefulWidget {
  const _ToolView({
    required this.line,
    required this.connection,
    required this.sessionId,
  });

  final DshTimelineRow line;
  final DshHostConnection connection;
  final String? sessionId;

  @override
  State<_ToolView> createState() => _ToolViewState();
}

class _ToolViewState extends State<_ToolView> {
  bool _expanded = false;

  /// 参数是缩进过的 JSON，这里再解析回来算一行摘要。
  Map<String, Object?>? get _arguments {
    final text = widget.line.input.trim();
    if (!text.startsWith('{')) return null;
    try {
      final decoded = jsonDecode(text);
      return decoded is Map<String, Object?> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  String _summary(String? name, Map<String, Object?>? args) {
    final detail = widget.line.detail.trim();
    if (args == null) {
      return detail.isNotEmpty
          ? detail
          : widget.line.input.replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    String? text(Object? value) =>
        value is String && value.trim().isNotEmpty ? value.trim() : null;
    final lower = (name ?? '').toLowerCase();
    if (lower == 'bash' || lower == 'pwsh') {
      return text(args['command']) ?? text(args['description']) ?? detail;
    }
    if (lower == 'present') {
      final files = args['files'];
      if (files is List) {
        final names = [
          for (final file in files)
            if (file is Map && file['path'] is String)
              (file['path'] as String).split(RegExp(r'[/\\]')).last,
        ];
        if (names.isNotEmpty) return names.join('、');
      }
    }
    if (const {
      'read',
      'write',
      'edit',
      'read_image',
      'str_replace_editor',
    }.contains(lower)) {
      final path = text(args['file_path']) ?? text(args['path']);
      if (path != null) return path.split(RegExp(r'[/\\]')).last;
    }
    if (lower == 'grep') {
      final pattern = text(args['pattern']);
      final path = text(args['path']);
      if (pattern != null) return path == null ? pattern : '$pattern · $path';
    }
    if (lower == 'glob') return text(args['pattern']) ?? '';
    if (lower == 'web_fetch') {
      return (text(args['url']) ?? '').replaceFirst(RegExp(r'^https?://'), '');
    }
    if (lower == 'web_search') return text(args['query']) ?? '';
    if (lower == 'todo_write') {
      final todos = args['todos'];
      return todos is List ? '${todos.length} 项' : '';
    }
    for (final key in const [
      'command',
      'file_path',
      'path',
      'pattern',
      'query',
      'url',
      'description',
      'prompt',
      'name',
    ]) {
      if (text(args[key]) case final value?) return value;
    }
    for (final value in args.values) {
      if (text(value) case final value?) return value;
    }
    return detail;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final line = widget.line;
    final (icon, verb) = _toolVerb(line.title);
    final args = _arguments;
    final failed = line.state == 'failed';
    final running = line.state == 'running' || line.state == 'streaming';
    final status = switch (line.state) {
      'complete' => '',
      'failed' => '失败',
      'interrupted' => '已取消',
      _ => '运行中',
    };
    final summary = _summary(line.title, args);
    final hasDetails = line.input.isNotEmpty || line.text.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: hasDetails,
          expanded: hasDetails ? _expanded : null,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: hasDetails
                  ? () => setState(() => _expanded = !_expanded)
                  : null,
              borderRadius: DlShape.radiusSm,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 32),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      child: Center(
                        child: Icon(
                          icon,
                          size: 15,
                          color: failed
                              ? scheme.error
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      line.title.isEmpty ? verb : _toolName(line.title),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        height: 1.3,
                        color: failed ? scheme.error : scheme.onSurfaceVariant,
                      ),
                    ),
                    if (summary.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Container(
                          width: 3,
                          height: 3,
                          decoration: BoxDecoration(
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.5,
                            ),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      Flexible(
                        child: Text(
                          summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 13,
                            height: 1.3,
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.8,
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (status.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(
                        status,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 11,
                          color: failed
                              ? scheme.error
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (running)
                      const Padding(
                        padding: EdgeInsets.only(left: 6),
                        child: DlStatusDot(size: 6),
                      ),
                    const Spacer(),
                    if (hasDetails)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: AnimatedRotation(
                          turns: _expanded ? 0.5 : 0,
                          duration: DlMotion.of(context, DlMotion.collapse),
                          curve: Curves.easeInOutCubic,
                          child: Icon(
                            Icons.expand_more,
                            size: 16,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (hasDetails)
          DlReveal(
            expanded: _expanded,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(32, 4, 0, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (line.input.isNotEmpty)
                    _CodeWell(label: '参数', text: line.input),
                  if (line.text.isNotEmpty) ...[
                    if (line.input.isNotEmpty) const SizedBox(height: 6),
                    _CodeWell(label: '结果', text: line.text),
                  ],
                  if (line.images.isNotEmpty)
                    _ImageStrip(
                      images: line.images,
                      connection: widget.connection,
                      sessionId: widget.sessionId,
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _CodeWell extends StatefulWidget {
  const _CodeWell({required this.label, required this.text});

  final String label;
  final String text;

  @override
  State<_CodeWell> createState() => _CodeWellState();
}

class _CodeWellState extends State<_CodeWell> {
  bool _full = false;

  static const _limit = 280.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final long = widget.text.length > 900;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: DlShape.radiusMd,
      ),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              widget.label,
              style: DlType.eyebrow(scheme.onSurfaceVariant),
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: _full ? 1200 : _limit),
            child: SingleChildScrollView(
              child: SelectableText(
                widget.text,
                style: DlType.mono(color: scheme.onSurface),
              ),
            ),
          ),
          if (long)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() => _full = !_full),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 30),
                ),
                child: Text(_full ? '收起' : '查看全部'),
              ),
            ),
        ],
      ),
    );
  }
}

/// 交付文件卡片。
class _DeliveryCard extends StatelessWidget {
  const _DeliveryCard({
    required this.files,
    required this.offline,
    required this.onOpen,
  });

  final List<DshDeliveredFile> files;
  final bool offline;
  final ValueChanged<DshDeliveredFile> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: DlShape.radiusMd,
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.inventory_2_outlined,
                size: 15,
                color: scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 7),
              Text(
                '交付文件',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              Text(
                '${files.length} 项',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          for (final file in files)
            InkWell(
              onTap: offline ? null : () => onOpen(file),
              borderRadius: DlShape.radiusSm,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                child: Row(
                  children: [
                    Icon(
                      Icons.insert_drive_file_outlined,
                      size: 17,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            file.path.split(RegExp(r'[/\\]')).last,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurface,
                            ),
                          ),
                          if (file.description.isNotEmpty)
                            Text(
                              file.description,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 输入条：单行 48，胶囊 r28，发送键 36。
class _Composer extends StatefulWidget {
  const _Composer({
    required this.controller,
    required this.enabled,
    required this.sending,
    required this.running,
    required this.mode,
    required this.onModeChanged,
    this.autofocus = false,
    required this.placeholder,
    required this.onChanged,
    required this.onSend,
    required this.onStop,
    this.onAttach,
  });

  final TextEditingController controller;
  final bool enabled;
  final bool sending;
  final bool running;
  final RemoteSendMode mode;
  final ValueChanged<RemoteSendMode> onModeChanged;
  final bool autofocus;
  final String placeholder;
  final VoidCallback onChanged;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final VoidCallback? onAttach;

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  final _focus = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() {
    if (_focused != _focus.hasFocus) setState(() => _focused = _focus.hasFocus);
  }

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final empty = widget.controller.text.trim().isEmpty;
    final busy = widget.sending;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: AnimatedContainer(
        duration: DlMotion.of(context, DlMotion.collapse),
        curve: Curves.easeInOutCubic,
        padding: const EdgeInsets.fromLTRB(18, 6, 6, 6),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(_focused ? 20 : 28),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (widget.onAttach case final onAttach?) ...[
              SizedBox.square(
                dimension: 30,
                child: IconButton(
                  tooltip: '添加图片或文件',
                  padding: EdgeInsets.zero,
                  iconSize: 19,
                  onPressed: widget.enabled ? onAttach : null,
                  icon: const Icon(Icons.add),
                ),
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focus,
                  autofocus: widget.autofocus,
                  enabled: widget.enabled,
                  minLines: 1,
                  maxLines: 6,
                  onChanged: (_) => setState(widget.onChanged),
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontSize: 15,
                    height: 1.45,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    hintText: widget.placeholder,
                    hintStyle: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: 15,
                      height: 1.45,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            if (widget.running) ...[
              _SendModeChip(
                mode: widget.mode,
                busy: busy,
                onChanged: widget.onModeChanged,
              ),
              const SizedBox(width: 6),
              SizedBox.square(
                dimension: 36,
                child: _RoundSend(
                  icon: Icons.stop_rounded,
                  tone: _SendTone.tonal,
                  onTap: busy ? null : widget.onStop,
                ),
              ),
              const SizedBox(width: 6),
            ],
            SizedBox.square(
              dimension: 36,
              child: _RoundSend(
                icon: Icons.arrow_upward_rounded,
                onTap: busy || !widget.enabled || empty ? null : widget.onSend,
                busy: busy,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _SendTone { filled, tonal }

/// 会话正在跑的时候，新消息怎么进去。
enum RemoteSendMode {
  queue('排队', '等这一轮结束再发', Icons.queue),
  steer('插话', '不打断，AI 下一步就看到', Icons.alt_route),
  interrupt('打断', '先停下这一轮再发', Icons.stop_circle_outlined);

  const RemoteSendMode(this.label, this.hint, this.icon);
  final String label;
  final String hint;
  final IconData icon;
}

class _SendModeChip extends StatelessWidget {
  const _SendModeChip({
    required this.mode,
    required this.busy,
    required this.onChanged,
  });

  final RemoteSendMode mode;
  final bool busy;
  final ValueChanged<RemoteSendMode> onChanged;

  Future<void> _pick(BuildContext context) async {
    final picked = await showModalBottomSheet<RemoteSendMode>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Text(
                '这条消息怎么发',
                style: Theme.of(sheet).textTheme.titleSmall,
              ),
            ),
            for (final option in RemoteSendMode.values)
              ListTile(
                dense: true,
                leading: Icon(
                  option == mode
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 20,
                ),
                title: Text(option.label),
                subtitle: Text(option.hint),
                onTap: () => Navigator.of(sheet).pop(option),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: '发送方式：${mode.label}',
      child: SizedBox(
        height: 30,
        child: Material(
          color: scheme.secondaryContainer,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: busy ? null : () => _pick(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(mode.icon, size: 14, color: scheme.onSecondaryContainer),
                  const SizedBox(width: 4),
                  Text(
                    mode.label,
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: scheme.onSecondaryContainer),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundSend extends StatelessWidget {
  const _RoundSend({
    required this.icon,
    required this.onTap,
    this.busy = false,
    this.tone = _SendTone.filled,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final bool busy;
  final _SendTone tone;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = tone == _SendTone.filled
        ? (onTap == null
              ? scheme.onSurface.withValues(alpha: 0.12)
              : scheme.primary)
        : scheme.secondaryContainer;
    final foreground = tone == _SendTone.filled
        ? (onTap == null
              ? scheme.onSurface.withValues(alpha: 0.38)
              : scheme.onPrimary)
        : scheme.onSecondaryContainer;
    return Semantics(
      button: true,
      child: Material(
        color: background,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Center(
            child: busy
                ? SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: foreground,
                    ),
                  )
                : AnimatedSwitcher(
                    duration: DlMotion.of(context, DlMotion.quick),
                    child: Icon(
                      icon,
                      key: ValueKey(icon),
                      size: 20,
                      color: foreground,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

(IconData, String) _toolVerb(String name) {
  final value = name.toLowerCase();
  if (RegExp(r'bash|shell|command|terminal|exec').hasMatch(value)) {
    return (Icons.terminal, '运行');
  }
  if (RegExp(r'search|browse|web|fetch').hasMatch(value)) {
    return (Icons.travel_explore, '检索');
  }
  if (RegExp(r'edit|patch|write|replace').hasMatch(value)) {
    return (Icons.edit_outlined, '修改');
  }
  if (RegExp(r'read|file|glob|list').hasMatch(value)) {
    return (Icons.description_outlined, '读取');
  }
  if (RegExp(r'subagent|delegate|task').hasMatch(value)) {
    return (Icons.account_tree_outlined, '任务');
  }
  if (RegExp(r'plan|todo').hasMatch(value)) return (Icons.checklist, '计划');
  return (Icons.extension_outlined, '工具');
}

/// 展示用的工具名：`mcp__server__tool` 只留最后一段。
String _toolName(String name) {
  if (!name.startsWith('mcp__')) return name;
  final last = name.split('__').last;
  return last.isEmpty ? name : last;
}

class DshFilesPage extends StatefulWidget {
  const DshFilesPage({
    super.key,
    required this.connection,
    required this.session,
  });

  final DshHostConnection connection;
  final DshSession session;

  @override
  State<DshFilesPage> createState() => _DshFilesPageState();
}

class _DshFilesPageState extends State<DshFilesPage> {
  final _folders = <String>[];
  String get _path => _folders.isEmpty ? '.' : _folders.join('/');
  late Future<Object?> _loading = _list();

  Future<Object?> _list() => widget.connection.call('workspaceFiles/list', {
    'workspaceFileScopeId': widget.session.id,
    'path': _path,
  });

  Future<void> _open(String name, bool directory) async {
    if (name.isEmpty ||
        name == '.' ||
        name == '..' ||
        name.contains('/') ||
        name.contains('\\')) {
      return;
    }
    if (directory) {
      setState(() {
        _folders.add(name);
        _loading = _list();
      });
      return;
    }
    final path = _folders.isEmpty ? name : '$_path/$name';
    await openWorkspaceFile(context, widget.connection, widget.session, path);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('工作区文件'),
      actions: [
        _AppBarKey(
          tooltip: '刷新目录',
          icon: Icons.refresh,
          onPressed: () => setState(() => _loading = _list()),
        ),
        const SizedBox(width: 4),
      ],
    ),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
          child: Row(
            children: [
              if (_folders.isEmpty)
                const SizedBox(width: 44)
              else
                SizedBox.square(
                  dimension: 44,
                  child: IconButton(
                    tooltip: '上一级',
                    iconSize: 20,
                    onPressed: () => setState(() {
                      _folders.removeLast();
                      _loading = _list();
                    }),
                    icon: const Icon(Icons.arrow_upward),
                  ),
                ),
              Expanded(
                child: Text(
                  _path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DlType.mono(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: FutureBuilder<Object?>(
            future: _loading,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(child: Text(hostError(snapshot.error!)));
              }
              if (snapshot.data case {'entries': final List entries}) {
                if (entries.isEmpty) {
                  return const Center(child: Text('此目录为空'));
                }
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    if (entry case {
                      'name': final String name,
                      'type': final String type,
                    }) {
                      final directory = type == 'directory';
                      return DlRow(
                        height: 42,
                        onTap: () => _open(name, directory),
                        child: Row(
                          children: [
                            Icon(
                              directory
                                  ? Icons.folder_outlined
                                  : Icons.description_outlined,
                              size: 18,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ),
                            if (directory)
                              Icon(
                                Icons.chevron_right,
                                size: 18,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                          ],
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                );
              }
              return snapshot.connectionState == ConnectionState.done
                  ? const Center(child: Text('主机未返回目录内容'))
                  : const Center(child: CircularProgressIndicator());
            },
          ),
        ),
      ],
    ),
  );
}
