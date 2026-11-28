import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'host_controller.dart';

class HostPage extends ConsumerStatefulWidget {
  const HostPage({super.key});

  @override
  ConsumerState<HostPage> createState() => _HostPageState();
}

class _HostPageState extends ConsumerState<HostPage> {
  final _address = TextEditingController();
  final _token = TextEditingController();

  @override
  void dispose() {
    _address.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    FocusScope.of(context).unfocus();
    await ref.read(hostProvider.notifier).connect(_address.text, _token.text);
    if (mounted && ref.read(hostProvider).connection != null) _token.clear();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(hostProvider);
    final controller = ref.read(hostProvider.notifier);
    final theme = Theme.of(context);
    final connection = state.connection;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          children: [
            Text('DSH 主机', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 12),
            if (connection == null) ...[
              const Text('填写已有 DSH 网关的 HTTPS 根地址和启动令牌，以查看主机上的会话。'),
              const SizedBox(height: 14),
              TextField(
                controller: _address,
                enabled: !state.busy,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'HTTPS 主机地址',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _token,
                enabled: !state.busy,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                onSubmitted: state.busy ? null : (_) => _connect(),
                decoration: const InputDecoration(
                  labelText: 'DSH 启动令牌',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: state.busy ? null : _connect,
                  icon: const Icon(Icons.link),
                  label: const Text('连接主机'),
                ),
              ),
            ] else ...[
              Text(connection.origin.host, style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: state.busy ? null : controller.refresh,
                    icon: const Icon(Icons.refresh),
                    label: const Text('刷新会话'),
                  ),
                  TextButton(
                    onPressed: state.busy ? null : controller.disconnect,
                    child: const Text('断开'),
                  ),
                ],
              ),
            ],
            if (state.busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: LinearProgressIndicator(),
              ),
            if (state.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  state.error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            if (connection != null) ...[
              const Divider(height: 28),
              Text('远程会话', style: theme.textTheme.titleMedium),
              if (state.sessions.isEmpty && state.error == null && !state.busy)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: Text('主机暂时没有会话。'),
                ),
              for (final session in state.sessions)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.chat_bubble_outline),
                  title: Text(session.title),
                  subtitle: session.workspace == null
                      ? null
                      : Text(session.workspace!),
                  trailing: session.running
                      ? const Chip(label: Text('运行中'))
                      : null,
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      title: Text(session.title),
                      content: SelectableText(
                        '会话 ID  ${session.id}${session.workspace == null ? '' : '\n工作区  ${session.workspace}'}',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          child: const Text('关闭'),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
