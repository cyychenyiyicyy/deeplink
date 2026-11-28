import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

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
                return Row(
                  children: [
                    if (sideBySide) ...[
                      SizedBox(
                        width: 220,
                        child: _History(
                          sessions: state.sessions,
                          activeId: state.activeId,
                          onSelect: controller.select,
                          onNew: controller.newSession,
                        ),
                      ),
                      const VerticalDivider(width: 1),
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
                                      builder: (sheetContext) => _History(
                                        sessions: state.sessions,
                                        activeId: state.activeId,
                                        onSelect: (id) {
                                          controller.select(id);
                                          Navigator.of(sheetContext).pop();
                                        },
                                        onNew: () {
                                          controller.newSession();
                                          Navigator.of(sheetContext).pop();
                                        },
                                      ),
                                    ),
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
                                if (!sideBySide)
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

class _History extends StatefulWidget {
  const _History({
    required this.sessions,
    required this.activeId,
    required this.onSelect,
    required this.onNew,
  });

  final List<ChatSession> sessions;
  final String activeId;
  final ValueChanged<String> onSelect;
  final VoidCallback onNew;

  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final matches = widget.sessions
        .where((session) => session.title.toLowerCase().contains(_query))
        .toList();
    return SafeArea(
      top: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton.tonalIcon(
                  onPressed: widget.onNew,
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
                        child: ListTile(
                          dense: true,
                          selected: session.id == widget.activeId,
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
                          onTap: () => widget.onSelect(session.id),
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

  @override
  void didUpdateWidget(covariant _ChatConversation oldWidget) {
    super.didUpdateWidget(oldWidget);
    final draft = widget.state.active.draft;
    if (_draft.text != draft) _draft.text = draft;
  }

  @override
  void dispose() {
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
    final efforts = selectedModel?.efforts ?? const [ThinkingEffort.none];
    final canRetry = widget.state.hasKey && !widget.state.generating;
    final scheme = Theme.of(context).colorScheme;

    return SafeArea(
      top: false,
      child: Column(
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
                            '和 DeepSeek 聊聊',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.headlineSmall,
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
                : ListView.builder(
                    controller: _scroll,
                    reverse: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    itemCount: session.messages.length,
                    itemBuilder: (context, index) {
                      final message =
                          session.messages[session.messages.length - 1 - index];
                      return Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: _MessageTile(
                            message: message,
                            onRetry:
                                index == 0 &&
                                    canRetry &&
                                    message.role == MessageRole.assistant
                                ? () => controller.send(retry: true)
                                : null,
                          ),
                        ),
                      );
                    },
                  ),
          ),
          Padding(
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
                          Expanded(
                            child: Wrap(
                              spacing: 4,
                              runSpacing: 2,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                PopupMenuButton<ModelOption>(
                                  enabled: !generating,
                                  tooltip: '选择模型',
                                  onSelected: controller.setModel,
                                  itemBuilder: (context) => [
                                    for (final model in widget.state.models)
                                      PopupMenuItem(
                                        value: model,
                                        child: Text(model.name),
                                      ),
                                  ],
                                  child: Chip(
                                    label: Text(
                                      selectedModel?.name ?? session.modelId,
                                    ),
                                    avatar: const Icon(
                                      Icons.expand_more,
                                      size: 16,
                                    ),
                                  ),
                                ),
                                if (efforts.length > 1)
                                  PopupMenuButton<ThinkingEffort>(
                                    enabled: !generating,
                                    tooltip: '思考强度',
                                    onSelected: controller.setEffort,
                                    itemBuilder: (context) => [
                                      for (final effort in efforts)
                                        PopupMenuItem(
                                          value: effort,
                                          child: Text(effort.label),
                                        ),
                                    ],
                                    child: Chip(
                                      label: Text(
                                        '思考 ${efforts.contains(session.effort) ? session.effort.label : ThinkingEffort.none.label}',
                                      ),
                                    ),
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
                                      if (_scroll.hasClients) _scroll.jumpTo(0);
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
        ],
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
    final body = theme.textTheme.bodyLarge?.copyWith(height: 1.55);
    if (message.role == MessageRole.user) {
      return Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 8, left: 26),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: SelectableText(
                message.text,
                style: body?.copyWith(color: scheme.onSecondaryContainer),
              ),
            ),
          ),
        ),
      );
    }
    final status = switch (message.status) {
      ReplyStatus.generating => message.text.isEmpty ? '正在生成…' : '',
      ReplyStatus.stopped => '已停止生成',
      ReplyStatus.failed => message.error,
      ReplyStatus.complete => '',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'DeepSeek',
            style: theme.textTheme.labelLarge?.copyWith(color: scheme.primary),
          ),
          const SizedBox(height: 6),
          if (message.reasoning.isNotEmpty)
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 10),
              title: const Text('思考过程'),
              children: [SelectableText(message.reasoning)],
            ),
          if (message.text.isNotEmpty)
            SelectableText(message.text, style: body),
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
