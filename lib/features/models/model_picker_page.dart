import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../chat/chat_controller.dart';
import '../chat/chat_models.dart';

Future<void> showModelControls(BuildContext context) async {
  final openPicker = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const _ModelControls(),
  );
  if (openPicker == true && context.mounted) await context.push('/models');
}

class _ModelControls extends ConsumerWidget {
  const _ModelControls();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chat = ref.watch(chatProvider).value;
    if (chat == null) return const SizedBox.shrink();
    final session = chat.active;
    final model = chat.models
        .where((model) => model.id == session.modelId)
        .firstOrNull;
    final efforts = model?.efforts ?? const [ThinkingEffort.none];
    final chosen = efforts.indexOf(session.effort);
    final position = chosen < 0 ? 0 : chosen;
    final connection = chat.connections[session.providerId];
    final canThink = efforts.length > 1;
    final enabled =
        session.messages.lastOrNull?.status != ReplyStatus.generating;
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: Text(model?.name ?? session.modelId),
              subtitle: Text(connection?.endpoint.name ?? '选择模型供应商'),
              trailing: const Icon(Icons.chevron_right),
              onTap: enabled ? () => Navigator.of(context).pop(true) : null,
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 5, 12, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text('思考强度', style: theme.textTheme.titleSmall),
                  ),
                  if (canThink)
                    Text(_effortLabel(efforts[position], session.providerId)),
                ],
              ),
            ),
            if (canThink) ...[
              Slider(
                value: position.toDouble(),
                min: 0,
                max: (efforts.length - 1).toDouble(),
                divisions: efforts.length - 1,
                label: _effortLabel(efforts[position], session.providerId),
                semanticFormatterCallback: (value) =>
                    _effortLabel(efforts[value.round()], session.providerId),
                onChanged: enabled
                    ? (value) => ref
                          .read(chatProvider.notifier)
                          .setEffort(efforts[value.round()])
                    : null,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    for (final effort in efforts)
                      Text(
                        _effortLabel(effort, session.providerId),
                        style: theme.textTheme.labelSmall,
                      ),
                  ],
                ),
              ),
            ] else
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  '这个模型使用供应商默认的思考设置。',
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _effortLabel(ThinkingEffort effort, String providerId) =>
    effort == ThinkingEffort.none && providerId != 'deepseek'
    ? '默认'
    : effort.label;

class ModelPickerPage extends ConsumerStatefulWidget {
  const ModelPickerPage({super.key});

  @override
  ConsumerState<ModelPickerPage> createState() => _ModelPickerPageState();
}

class _ModelPickerPageState extends ConsumerState<ModelPickerPage> {
  String _search = '';
  String? _provider;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshGo());
  }

  Future<void> _refreshGo() async {
    try {
      await ref.read(chatProvider.notifier).refreshOpenCodeGoModels();
    } catch (_) {
      // The saved list remains usable when the public directory is unavailable.
    }
  }

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(chatProvider).value;
    final connections =
        chat?.connections.values.toList() ?? const <ModelConnection>[];
    final matching = [
      for (final connection in connections)
        if (_provider == null || connection.endpoint.id == _provider)
          for (final model in connection.models)
            if ('${model.name} ${model.id} ${connection.endpoint.name}'
                .toLowerCase()
                .contains(_search))
              (connection.endpoint, model),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('选择模型')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 740),
            child: connections.isEmpty
                ? Center(
                    child: FilledButton.tonal(
                      onPressed: () => context.go('/settings'),
                      child: const Text('添加模型供应商'),
                    ),
                  )
                : Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                        child: TextField(
                          onChanged: (value) => setState(
                            () => _search = value.trim().toLowerCase(),
                          ),
                          decoration: const InputDecoration(
                            labelText: '搜索模型',
                            prefixIcon: Icon(Icons.search),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      SizedBox(
                        height: 44,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          children: [
                            ChoiceChip(
                              label: const Text('全部'),
                              selected: _provider == null,
                              onSelected: (_) =>
                                  setState(() => _provider = null),
                            ),
                            for (final connection in connections)
                              Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: ChoiceChip(
                                  label: Text(connection.endpoint.name),
                                  selected: _provider == connection.endpoint.id,
                                  onSelected: (_) => setState(
                                    () => _provider = connection.endpoint.id,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: matching.isEmpty
                            ? const Center(child: Text('没有匹配的模型'))
                            : ListView.builder(
                                itemCount: matching.length,
                                itemBuilder: (context, index) {
                                  final (endpoint, model) = matching[index];
                                  final selected =
                                      chat?.active.providerId == endpoint.id &&
                                      chat?.active.modelId == model.id;
                                  final metadata = [
                                    endpoint.name,
                                    if (model.contextSize case final size?)
                                      '$size tokens',
                                  ];
                                  return ListTile(
                                    title: Text(model.name),
                                    subtitle: Text(metadata.join(' · ')),
                                    selected: selected,
                                    trailing: selected
                                        ? const Icon(Icons.check)
                                        : null,
                                    onTap: () {
                                      ref
                                          .read(chatProvider.notifier)
                                          .setModel(endpoint.id, model);
                                      if (context.canPop()) {
                                        context.pop();
                                      } else {
                                        context.go('/');
                                      }
                                    },
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
