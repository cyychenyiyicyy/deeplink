import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../chat/chat_controller.dart';
import '../chat/deepseek_client.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _update({required bool remove}) async {
    final controller = ref.read(chatProvider.notifier);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (remove) {
        await controller.clearKey();
      } else {
        await controller.saveKey(_key.text);
      }
      if (!mounted) return;
      _key.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(remove ? '已移除 API Key' : '连接成功，已保存 API Key')),
      );
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = switch (error) {
          ChatApiException() => error.message,
          TimeoutException() => '连接超时，请检查网络后重试。',
          _ => '无法完成设置，请检查网络和设备存储后重试。',
        },
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chat = ref.watch(chatProvider);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 610),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          children: [
            Text('设置', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 18),
            Text('DeepSeek', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            if (chat.isLoading) const LinearProgressIndicator(),
            if (chat.hasError)
              TextButton.icon(
                onPressed: () => ref.invalidate(chatProvider),
                icon: const Icon(Icons.refresh),
                label: const Text('无法加载设置，重试'),
              ),
            if (chat.hasValue) ...[
              Text(
                chat.requireValue.hasKey
                    ? '此设备已保存 API Key。'
                    : '输入 DeepSeek API Key 后即可开始对话。',
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _key,
                enabled: !_busy,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: chat.requireValue.hasKey
                      ? '替换 API Key'
                      : 'API Key',
                  border: const OutlineInputBorder(),
                  errorText: _error,
                  errorMaxLines: 3,
                ),
                onSubmitted: _busy ? null : (_) => _update(remove: false),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: _busy ? null : () => _update(remove: false),
                    child: const Text('测试并保存'),
                  ),
                  if (chat.requireValue.hasKey)
                    TextButton(
                      onPressed: _busy ? null : () => _update(remove: true),
                      child: const Text('移除 API Key'),
                    ),
                ],
              ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: LinearProgressIndicator(),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
