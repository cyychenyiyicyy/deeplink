import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../messages/message_content.dart';
import 'web_search.dart';

class SearchActivityCard extends StatelessWidget {
  const SearchActivityCard(this.activity, {super.key});
  final SearchActivity activity;

  @override
  Widget build(BuildContext context) => MessageActivity(
    icon: Icons.travel_explore,
    title: '联网搜索',
    detail: '${activity.backend.label} · ${activity.query}',
    status: activity.running
        ? '搜索中'
        : activity.error != null
        ? '未完成'
        : '${activity.sources.length} 条来源',
    failed: activity.error != null,
    children: [
      if (activity.error case final error?)
        Text(error, style: Theme.of(context).textTheme.bodySmall),
      for (final (index, source) in activity.sources.indexed)
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(
            '[${index + 1}] ${source.title}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: source.snippet.isEmpty
              ? null
              : Text(
                  source.snippet,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
          trailing: const Icon(Icons.open_in_new, size: 15),
          onTap: () {
            final uri = messageWebLink(source.url);
            if (uri != null) openMessageLink(context, uri);
          },
        ),
    ],
  );
}

class SearchSettingsTile extends ConsumerWidget {
  const SearchSettingsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final backend = ref.watch(searchPreferencesProvider).value;
    return ListTile(
      leading: const Icon(Icons.travel_explore),
      title: const Text('联网搜索'),
      subtitle: Text(backend?.label ?? '搜索服务'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              _SearchSettingsPage(initial: backend ?? SearchBackend.exa),
        ),
      ),
    );
  }
}

class _SearchSettingsPage extends ConsumerStatefulWidget {
  const _SearchSettingsPage({required this.initial});
  final SearchBackend initial;

  @override
  ConsumerState<_SearchSettingsPage> createState() =>
      _SearchSettingsPageState();
}

class _SearchSettingsPageState extends ConsumerState<_SearchSettingsPage> {
  late SearchBackend _backend = widget.initial;
  final _key = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(searchPreferencesProvider.notifier)
          .save(_backend, _key.text);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is SearchException ? error.message : '无法保存设置',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('联网搜索')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            DropdownButtonFormField<SearchBackend>(
              initialValue: _backend,
              decoration: const InputDecoration(labelText: '搜索服务'),
              onChanged: _saving
                  ? null
                  : (value) {
                      if (value != null) setState(() => _backend = value);
                    },
              items: [
                for (final backend in SearchBackend.values)
                  DropdownMenuItem(value: backend, child: Text(backend.label)),
              ],
            ),
            const SizedBox(height: 16),
            if (_backend == SearchBackend.tavily)
              TextField(
                controller: _key,
                enabled: !_saving,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Tavily API Key',
                  helperText: '留空时使用已保存的 Key',
                ),
              )
            else
              Text(
                _backend == SearchBackend.deepseek
                    ? '使用模型供应商中已保存的官方 DeepSeek API Key。'
                    : '使用 Exa 的公开搜索接口，无需 API Key。',
              ),
            if (_error case final error?)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 22),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: const Text('保存'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
