import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../chat/chat_controller.dart';
import '../chat/chat_models.dart';
import '../chat/model_api_client.dart';
import '../models/model_catalog.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  Future<void> _edit(
    BuildContext context,
    ModelEndpoint? endpoint, {
    bool existing = false,
  }) => showDialog<void>(
    context: context,
    builder: (_) => _EndpointDialog(endpoint: endpoint, existing: existing),
  );

  Future<void> _add(BuildContext context) async {
    final selection = await showModalBottomSheet<({ModelEndpoint? endpoint})>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const _ProviderDirectory(),
    );
    if (context.mounted && selection != null) {
      await _edit(context, selection.endpoint);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chat = ref.watch(chatProvider);
    final theme = Theme.of(context);
    final connections =
        chat.value?.connections.values ?? const <ModelConnection>[];
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          children: [
            Text('设置', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 18),
            Text('模型供应商', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            if (chat.isLoading) const LinearProgressIndicator(),
            if (chat.hasError)
              TextButton.icon(
                onPressed: () => ref.invalidate(chatProvider),
                icon: const Icon(Icons.refresh),
                label: const Text('重新加载'),
              ),
            if (chat.hasValue) ...[
              if (connections.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    '选择供应商并填写 API Key，即可获取可用模型。',
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              for (final connection in connections)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.cloud_outlined),
                    title: Text(connection.endpoint.name),
                    subtitle: Text(
                      '${_protocolLabel(connection.endpoint.protocol)} · ${connection.models.length} 个模型',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        _edit(context, connection.endpoint, existing: true),
                  ),
                ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  onPressed: () => _add(context),
                  icon: const Icon(Icons.add),
                  label: const Text('添加供应商'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _protocolLabel(ModelProtocol protocol) =>
    protocol == ModelProtocol.anthropic ? 'Anthropic 兼容' : 'OpenAI 兼容';

class _ProviderDirectory extends ConsumerStatefulWidget {
  const _ProviderDirectory();

  @override
  ConsumerState<_ProviderDirectory> createState() => _ProviderDirectoryState();
}

class _ProviderDirectoryState extends ConsumerState<_ProviderDirectory> {
  String _search = '';
  bool _refreshing = false;

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    try {
      await ref.read(modelCatalogProvider.notifier).refreshDirectory();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('在线目录暂时不可用，可以继续使用内置目录。')));
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(modelCatalogProvider);
    final endpoints =
        catalog.value?.endpoints ?? const <String, ModelEndpoint>{};
    final visible = endpoints.values
        .where(
          (entry) =>
              '${entry.name} ${entry.id}'.toLowerCase().contains(_search),
        )
        .toList();
    final preferred = [for (final id in commonProviders) ?endpoints[id]];
    final sorted = _search.isEmpty ? preferred : visible;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .64,
        child: Column(
          children: [
            ListTile(
              title: Text(
                '添加供应商',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              trailing: IconButton(
                tooltip: '刷新在线目录',
                onPressed: _refreshing || !catalog.hasValue ? null : _refresh,
                icon: const Icon(Icons.refresh),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                decoration: const InputDecoration(
                  labelText: '搜索供应商',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
                onChanged: (text) =>
                    setState(() => _search = text.trim().toLowerCase()),
              ),
            ),
            const SizedBox(height: 8),
            if (_refreshing || catalog.isLoading)
              const LinearProgressIndicator(),
            ListTile(
              leading: const Icon(Icons.link),
              title: const Text('自定义 API'),
              subtitle: const Text('填写地址，选择 OpenAI 或 Anthropic 协议'),
              onTap: () =>
                  Navigator.of(context).pop((endpoint: null as ModelEndpoint?)),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: sorted.length,
                itemBuilder: (context, index) {
                  final endpoint = sorted[index];
                  return ListTile(
                    title: Text(endpoint.name),
                    subtitle: Text(_protocolLabel(endpoint.protocol)),
                    leading: const Icon(Icons.cloud_outlined),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        Navigator.of(context)
                            .pop((endpoint: endpoint as ModelEndpoint?)),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EndpointDialog extends ConsumerStatefulWidget {
  const _EndpointDialog({required this.endpoint, required this.existing});

  final ModelEndpoint? endpoint;
  final bool existing;

  @override
  ConsumerState<_EndpointDialog> createState() => _EndpointDialogState();
}

class _EndpointDialogState extends ConsumerState<_EndpointDialog> {
  late final _name = TextEditingController(text: widget.endpoint?.name);
  late final _url = TextEditingController(text: widget.endpoint?.baseUrl);
  late final _manual = TextEditingController(
    text: widget.endpoint?.manualModel,
  );
  final _key = TextEditingController();
  late ModelProtocol _protocol =
      widget.endpoint?.protocol ?? ModelProtocol.openai;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _manual.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _save({bool remove = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final controller = ref.read(chatProvider.notifier);
      var message = '已移除供应商';
      if (remove) {
        await controller.removeProvider(widget.endpoint!.id);
      } else {
        final name = _name.text.trim();
        if (name.isEmpty) throw const FormatException('请填写供应商名称。');
        final endpoint = ModelEndpoint(
          widget.endpoint?.id ??
              'custom-${DateTime.now().microsecondsSinceEpoch}',
          name,
          _url.text.trim(),
          _protocol,
          catalogId: widget.endpoint?.catalogId,
          manualModel: _manual.text.trim(),
        );
        final verified = await controller.saveProvider(endpoint, _key.text);
        message = verified ? '连接成功，已保存模型列表' : '已保存，首次发送时验证连接';
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = switch (error) {
          ChatApiException() => error.message,
          FormatException() => error.message,
          TimeoutException() => '连接超时，请检查 API 地址和网络。',
          _ => '无法连接供应商，请检查地址和 API Key。',
        },
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final custom = widget.endpoint?.catalogId == null;
    final fields = [
      TextField(
        controller: _name,
        enabled: !_busy,
        decoration: const InputDecoration(labelText: '供应商名称'),
      ),
      TextField(
        controller: _url,
        enabled: !_busy,
        keyboardType: TextInputType.url,
        autocorrect: false,
        decoration: const InputDecoration(
          labelText: 'API 地址',
          hintText: 'https://example.com/v1',
        ),
      ),
      DropdownMenu<ModelProtocol>(
        initialSelection: _protocol,
        enabled: !_busy,
        label: const Text('协议'),
        onSelected: (value) {
          if (value != null) setState(() => _protocol = value);
        },
        dropdownMenuEntries: [
          for (final value in ModelProtocol.values)
            DropdownMenuEntry(value: value, label: _protocolLabel(value)),
        ],
      ),
      TextField(
        controller: _manual,
        enabled: !_busy,
        autocorrect: false,
        decoration: const InputDecoration(
          labelText: '模型 ID（可选）',
          helperText: '自定义接口没有模型列表时填写',
        ),
      ),
    ];
    return AlertDialog(
      scrollable: true,
      title: Text(widget.endpoint?.name ?? '自定义 API'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _key,
              enabled: !_busy,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: widget.existing ? '替换 API Key（可留空）' : 'API Key',
                border: const OutlineInputBorder(),
              ),
              onSubmitted: _busy ? null : (_) => _save(),
            ),
            if (custom)
              ...fields
            else
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('高级选项'),
                children: fields,
              ),
            if (_busy) const LinearProgressIndicator(),
            if (_error case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        if (widget.existing)
          TextButton(
            onPressed: _busy ? null : () => _save(remove: true),
            child: const Text('移除'),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: const Text('连接并保存'),
        ),
      ],
    );
  }
}
