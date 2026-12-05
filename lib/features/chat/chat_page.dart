import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/sidebar_settings.dart';
import '../../platform/media_picker.dart';
import '../../ui/deeplink_ui.dart';
import '../models/model_picker_page.dart';
import '../messages/message_content.dart';
import '../pets/pet_perch.dart';
import '../pets/pet_stage.dart';
import '../pets/pet_state.dart';
import '../search/search_widgets.dart';
import 'chat_controller.dart';
import 'chat_models.dart';

class ChatPage extends ConsumerWidget {
  const ChatPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref
        .watch(chatProvider)
        .when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, stack) => Center(
            child: TextButton.icon(
              onPressed: () => ref.invalidate(chatProvider),
              icon: const Icon(Icons.refresh),
              label: const Text('无法加载聊天，重试'),
            ),
          ),
          data: (state) {
            final controller = ref.read(chatProvider.notifier);
            return LayoutBuilder(
              builder: (context, constraints) {
                final sideBySide = constraints.maxWidth >= 770;
                final historyOpen = ref.watch(localSidebarOpenProvider);
                return Row(
                  children: [
                    if (sideBySide && historyOpen) ...[
                      const SizedBox(width: 220, child: _History(inline: true)),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: Column(
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            child: Row(
                              children: [
                                if (!sideBySide)
                                  IconButton(
                                    tooltip: '会话历史',
                                    icon: const Icon(Icons.history),
                                    onPressed: () => showModalBottomSheet<void>(
                                      context: context,
                                      showDragHandle: true,
                                      useSafeArea: true,
                                      builder: (_) =>
                                          const _History(inSheet: true),
                                    ),
                                  )
                                else if (!historyOpen)
                                  IconButton(
                                    tooltip: '展开会话列表',
                                    icon: const Icon(
                                      Icons.view_sidebar_outlined,
                                    ),
                                    onPressed: () => ref
                                        .read(localSidebarOpenProvider.notifier)
                                        .setOpen(true),
                                  ),
                                Expanded(
                                  child: Text(
                                    state.active.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                ),
                                if (!sideBySide || !historyOpen)
                                  IconButton(
                                    tooltip: '新对话',
                                    icon: const Icon(Icons.add),
                                    onPressed: controller.newSession,
                                  ),
                              ],
                            ),
                          ),
                          if (state.storageError)
                            const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 4,
                              ),
                              child: Text('本地写入失败，本次修改可能仅保留在当前界面。'),
                            ),
                          Expanded(
                            child: _ChatConversation(
                              key: ValueKey(state.activeId),
                              state: state,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
  }
}

class _History extends ConsumerStatefulWidget {
  const _History({this.inline = false, this.inSheet = false});

  /// 宽屏上那条常驻的历史栏（可以收起）。
  final bool inline;

  /// 手机底部弹层里的一份（选完要关掉弹层）。
  final bool inSheet;

  @override
  ConsumerState<_History> createState() => _HistoryState();
}

class _HistoryState extends ConsumerState<_History> {
  String _query = '';

  /// 只盯「会话列表」真正会变的东西：刷新一屏正文时整页会有十几帧，
  /// 历史栏没必要跟着重建。
  String _signature(ChatState state) => [
    state.activeId,
    for (final session in state.sessions)
      '${session.id}\u0000${session.title}\u0000'
          '${session.messages.lastOrNull?.status.name}',
  ].join('\u0001');

  @override
  Widget build(BuildContext context) {
    // 签名变了才重建（只在标题 / 运行状态 / 当前会话变化时）。
    ref.watch(
      chatProvider.select((value) {
        final state = value.value;
        return state == null ? '' : _signature(state);
      }),
    );
    final sessions = ref.read(chatProvider).value?.sessions ?? const [];
    final activeId = ref.read(chatProvider).value?.activeId;
    final controller = ref.read(chatProvider.notifier);
    final matches = sessions
        .where((session) => session.title.toLowerCase().contains(_query))
        .toList();
    void select(String id) {
      controller.select(id);
      if (widget.inSheet) Navigator.of(context).pop();
    }

    void create() {
      controller.newSession();
      if (widget.inSheet) Navigator.of(context).pop();
    }

    return SafeArea(
      top: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.inline)
                  Row(
                    children: [
                      Text(
                        '本地会话',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const Spacer(),
                      SizedBox.square(
                        dimension: 32,
                        child: IconButton(
                          tooltip: '收起会话列表',
                          padding: EdgeInsets.zero,
                          iconSize: 19,
                          onPressed: () => ref
                              .read(localSidebarOpenProvider.notifier)
                              .setOpen(false),
                          icon: const Icon(Icons.chevron_left),
                        ),
                      ),
                    ],
                  ),
                FilledButton.tonalIcon(
                  onPressed: create,
                  icon: const Icon(Icons.add),
                  label: const Text('新对话'),
                ),
                const SizedBox(height: 8),
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    labelText: '搜索会话',
                    isDense: true,
                  ),
                  onChanged: (value) =>
                      setState(() => _query = value.trim().toLowerCase()),
                ),
              ],
            ),
          ),
          Expanded(
            child: matches.isEmpty
                ? const Center(child: Text('没有匹配的会话'))
                : ListView.builder(
                    itemCount: matches.length,
                    itemBuilder: (context, index) {
                      final session = matches[index];
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          child: ListTile(
                            dense: true,
                            selected: session.id == activeId,
                            selectedTileColor: Theme.of(context)
                                .colorScheme
                                .secondaryContainer,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            title: Text(
                              session.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing:
                                session.messages.lastOrNull?.status ==
                                    ReplyStatus.generating
                                ? const SizedBox.square(
                                    dimension: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : null,
                            onTap: () => select(session.id),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _ChatConversation extends ConsumerStatefulWidget {
  const _ChatConversation({super.key, required this.state});

  final ChatState state;

  @override
  ConsumerState<_ChatConversation> createState() => _ChatConversationState();
}

class _ChatConversationState extends ConsumerState<_ChatConversation> {
  late final TextEditingController _draft = TextEditingController(
    text: widget.state.active.draft,
  );
  final _scroll = ScrollController();
  final _perches = PetPerchRegistry();

  /// 反向列表里 offset 0 就是底部；只有本来贴底时才跟随新内容。
  bool _pinned = true;
  double _scrollExtent = 0;
  bool _extentKnown = false;

  bool _onScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    // 正文里的可选文本、输入框内部也有 Scrollable，只认消息列表自己那个。
    if (notification.depth != 0) return false;
    if (_jumpingToBottom) return false;
    _updatePinned(notification.metrics.pixels <= 24);
    return false;
  }

  /// 正在执行「回到底部」的动画：这段时间别让补偿打断它。
  bool _jumpingToBottom = false;

  void _updatePinned(bool value) {
    if (value == _pinned) return;
    _pinned = value;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  /// 生成中的新内容会把旧内容往上顶：用户在读旧消息时补偿滚动位置，
  /// 让眼前那段字不动。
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

  @override
  void didUpdateWidget(covariant _ChatConversation oldWidget) {
    super.didUpdateWidget(oldWidget);
    final draft = widget.state.active.draft;
    if (_draft.text != draft) _draft.text = draft;
  }

  @override
  void dispose() {
    _perches.dispose();
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.state.active;
    final controller = ref.read(chatProvider.notifier);
    final selectedModel = widget.state.models
        .where((model) => model.id == session.modelId)
        .firstOrNull;
    final lastReply = session.messages.lastOrNull;
    final generating = lastReply?.status == ReplyStatus.generating;
    final canRetry = widget.state.hasKey && !widget.state.generating;
    final scheme = Theme.of(context).colorScheme;

    return SafeArea(
      top: false,
      // 宠物站在输入框（胶囊）的顶边上；这一页的胶囊在输入框里面，所以落点
      // 就是输入框本身。
      child: PetPerchScope(
        registry: _perches,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Column(
              children: [
                Expanded(
                  child: session.messages.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(22),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.chat_outlined,
                                  color: scheme.primary,
                                  size: 32,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  '开始对话',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall,
                                ),
                                if (!widget.state.hasKey) ...[
                                  const SizedBox(height: 10),
                                  FilledButton.tonal(
                                    onPressed: () => context.go('/settings'),
                                    child: const Text('配置 API Key'),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        )
                      : Stack(
                          fit: StackFit.expand,
                          children: [
                            NotificationListener<ScrollMetricsNotification>(
                              onNotification: _onMetrics,
                              child: NotificationListener<ScrollNotification>(
                                onNotification: _onScroll,
                                child: ListView.builder(
                                  controller: _scroll,
                                  reverse: true,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  itemCount: session.messages.length,
                                  // 消息只会在末尾追加：按「从头数第几条」做键，
                                  // 展开过的思考块不会因为下标平移自己收起来。
                                  findChildIndexCallback: (key) {
                                    if (key is! ValueKey<String>) return null;
                                    final fromStart = int.tryParse(
                                      key.value.replaceFirst('msg-', ''),
                                    );
                                    if (fromStart == null) return null;
                                    final index =
                                        session.messages.length - 1 - fromStart;
                                    return index < 0 ? null : index;
                                  },
                                  itemBuilder: (context, index) {
                                    final fromStart =
                                        session.messages.length - 1 - index;
                                    final message = session.messages[fromStart];
                                    return RepaintBoundary(
                                      key: ValueKey('msg-$fromStart'),
                                      child: Center(
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 720,
                                          ),
                                          child: _MessageTile(
                                            message: message,
                                            onRetry:
                                                index == 0 &&
                                                    canRetry &&
                                                    message.role ==
                                                        MessageRole.assistant
                                                ? () => controller.send(
                                                    retry: true,
                                                  )
                                                : null,
                                          ),
                                        ),
                                      ),
                                    );
                                  },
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
                PetPerch(
                  kind: PetPerchKind.composer,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 5, 12, 12),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Material(
                        color: scheme.surfaceContainerLow,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                          side: BorderSide(color: scheme.outlineVariant),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 3, 8, 6),
                          child: Column(
                            children: [
                              if (controller.draftImages.isNotEmpty)
                                _DraftImages(
                                  paths: controller.draftImages,
                                  onRemove: controller.removeImage,
                                ),
                              TextField(
                                controller: _draft,
                                minLines: 1,
                                maxLines: 5,
                                onChanged: controller.setDraft,
                                keyboardType: TextInputType.multiline,
                                textInputAction: TextInputAction.newline,
                                decoration: const InputDecoration(
                                  hintText: '输入消息',
                                  border: InputBorder.none,
                                  isDense: true,
                                ),
                              ),
                              Row(
                                children: [
                                  IconButton(
                                    tooltip: '发送图片',
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 19,
                                    onPressed: generating
                                        ? null
                                        : () async {
                                            final picked =
                                                await MediaPicker.pickImages();
                                            if (picked.isEmpty) return;
                                            controller.addImages([
                                              for (final item in picked)
                                                item.path,
                                            ]);
                                          },
                                    icon: const Icon(Icons.image_outlined),
                                  ),
                                  Expanded(
                                    child: Wrap(
                                      spacing: 4,
                                      runSpacing: 2,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        DlCapsule(
                                          dense: true,
                                          icon: Icons.auto_awesome_outlined,
                                          trailingIcon: Icons.expand_more,
                                          label:
                                              selectedModel?.name ??
                                              session.modelId,
                                          onTap: generating
                                              ? null
                                              : () =>
                                                    showModelControls(context),
                                        ),
                                        DlCapsule(
                                          dense: true,
                                          icon: Icons.travel_explore,
                                          label: '联网',
                                          selected: session.searchEnabled,
                                          onTap: generating
                                              ? null
                                              : controller.toggleWebSearch,
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (generating)
                                    IconButton.filledTonal(
                                      onPressed: controller.stop,
                                      icon: const Icon(Icons.stop_rounded),
                                      tooltip: '停止生成',
                                    )
                                  else
                                    IconButton.filled(
                                      onPressed:
                                          widget.state.generating ||
                                              session.draft.trim().isEmpty
                                          ? null
                                          : () {
                                              if (!widget.state.hasKey) {
                                                context.go('/settings');
                                                return;
                                              }
                                              if (_scroll.hasClients) {
                                                _pinned = true;
                                                _scroll.jumpTo(0);
                                              }
                                              controller.send();
                                            },
                                      tooltip: widget.state.generating
                                          ? '另一个会话正在生成'
                                          : '发送',
                                      icon: const Icon(Icons.arrow_upward),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            Positioned.fill(
              // 跟内容同宽（平板上内容居中收成 720），宠物就在这一段里左右走。
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: PetStage(
                    mood: generating ? PetMood.thinking : PetMood.idle,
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

/// 输入框里还没发出去的图片缩略图。
class _DraftImages extends StatelessWidget {
  const _DraftImages({required this.paths, required this.onRemove});

  final List<String> paths;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 62,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: paths.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, index) {
          final path = paths[index];
          return Stack(
            clipBehavior: Clip.none,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.file(
                  File(path),
                  width: 54,
                  height: 54,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    width: 54,
                    height: 54,
                    color: scheme.surfaceContainerHigh,
                    child: Icon(
                      Icons.broken_image_outlined,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              Positioned(
                right: -6,
                top: -6,
                child: InkWell(
                  onTap: () => onRemove(path),
                  customBorder: const CircleBorder(),
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest,
                      shape: BoxShape.circle,
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Icon(Icons.close, size: 13, color: scheme.onSurface),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _MessageTile extends StatelessWidget {
  const _MessageTile({required this.message, this.onRetry});

  final ChatMessage message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (message.role == MessageRole.user) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          margin: const EdgeInsets.only(top: 20, bottom: 2, left: 44),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: scheme.secondaryContainer,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message.images.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    alignment: WrapAlignment.end,
                    children: [
                      for (final path in message.images)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.file(
                            File(path),
                            width: 128,
                            height: 128,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                        ),
                    ],
                  ),
                ),
              if (message.text.isNotEmpty)
                MessageContent(
                  message.text,
                  color: scheme.onSecondaryContainer,
                ),
            ],
          ),
        ),
      );
    }
    final status = switch (message.status) {
      ReplyStatus.generating =>
        message.text.isEmpty && !message.searches.any((item) => item.running)
            ? '正在生成…'
            : '',
      ReplyStatus.stopped => '已停止生成',
      ReplyStatus.failed => message.error,
      ReplyStatus.complete => '',
    };
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final search in message.searches) SearchActivityCard(search),
          if (message.reasoning.isNotEmpty)
            MessageReasoning(
              message.reasoning,
              streaming:
                  message.status == ReplyStatus.generating &&
                  message.text.isEmpty,
            ),
          if (message.text.isNotEmpty)
            MessageContent(
              message.text,
              streaming: message.status == ReplyStatus.generating,
            ),
          if (status.isNotEmpty)
            Text(
              status,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: message.status == ReplyStatus.failed
                    ? scheme.error
                    : scheme.onSurfaceVariant,
              ),
            ),
          if (message.status != ReplyStatus.generating)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (message.text.isNotEmpty)
                  IconButton(
                    tooltip: '复制回复',
                    icon: const Icon(Icons.copy_outlined, size: 19),
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: message.text),
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(const SnackBar(content: Text('已复制回复')));
                      }
                    },
                  ),
                if (onRetry != null)
                  IconButton(
                    tooltip: '重新生成',
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh, size: 20),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
