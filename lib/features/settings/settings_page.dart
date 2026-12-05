import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../chat/chat_controller.dart';
import '../chat/chat_models.dart';
import '../chat/import/import_sheet.dart';
import '../chat/model_api_client.dart';
import '../models/model_catalog.dart';
import '../pets/pet_library.dart';
import '../pets/pet_prefs.dart';
import '../pets/pet_settings_page.dart';
import '../pets/pet_state.dart';
import '../search/search_widgets.dart';
import '../hosts/host_cache_page.dart';
import '../../data/notification_settings.dart';
import '../../data/ui_settings.dart';
import '../../platform/app_notifications.dart';
import '../../ui/deeplink_ui.dart';
import '../../app_info.dart';
import '../../data/update_settings.dart';
import '../update/update_ui.dart';
import '../hosts/host_controller.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  Future<void> _edit(
    BuildContext context,
    ModelEndpoint? endpoint, {
    bool existing = false,
  }) => Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute(
      builder: (_) => _EndpointPage(endpoint: endpoint, existing: existing),
    ),
  );

  Future<void> _add(BuildContext context) async {
    final selection = await Navigator.of(context, rootNavigator: true)
        .push<({ModelEndpoint? endpoint})>(
          MaterialPageRoute(builder: (_) => const _ProviderDirectory()),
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
            Text(
              '设置',
              style: theme.textTheme.headlineSmall?.copyWith(fontSize: 20),
            ),
            const SizedBox(height: 14),
            const _TextScaleTile(),
            const _PetTile(),
            const SearchSettingsTile(),
            ListTile(
              leading: const Icon(Icons.storage_outlined),
              title: const Text('远程会话缓存'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () =>
                  Navigator.of(context, rootNavigator: true).push<void>(
                    MaterialPageRoute(builder: (_) => const HostCachePage()),
                  ),
            ),
            const Divider(height: 24),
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
            const Divider(height: 24),
            const _NotificationTiles(),
            const Divider(height: 24),
            const _UpdateTiles(),
            const Divider(height: 24),
            Text('数据', style: theme.textTheme.titleMedium),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.move_to_inbox_outlined),
              title: const Text('导入 DeepSeek 历史'),
              subtitle: const Text('从官方导出的 zip 恢复本地会话、思考与图片'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showDeepSeekImport(context, ref),
            ),
          ],
        ),
      ),
    );
  }
}

String _protocolLabel(ModelProtocol protocol) =>
    protocol == ModelProtocol.anthropic ? 'Anthropic 兼容' : 'OpenAI 兼容';

/// 关于与更新：当前版本、检查更新、预览版本渠道、启动时自动检查。
class _UpdateTiles extends ConsumerWidget {
  const _UpdateTiles();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final settings =
        ref.watch(updateSettingsProvider).value ?? const UpdateSettings();
    final prefs = ref.read(updateSettingsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 6, 0, 2),
          child: Text('关于与更新', style: theme.textTheme.titleMedium),
        ),
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.system_update_outlined),
          title: const Text('检查更新'),
          subtitle: Text('当前版本 $appVersion'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => checkForUpdates(context),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.science_outlined),
          title: const Text('预览版本（dev 渠道）'),
          subtitle: const Text('打开后连 -dev.N 的测试版一起检查'),
          value: settings.previewChannel,
          onChanged: prefs.setPreviewChannel,
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.autorenew),
          title: const Text('启动时自动检查'),
          subtitle: const Text('发现新版本时弹一次提示'),
          value: settings.autoCheck,
          onChanged: prefs.setAutoCheck,
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// 通知与后台：完成提醒、审批/提问提醒、前台服务保活、电池优化。
class _NotificationTiles extends ConsumerStatefulWidget {
  const _NotificationTiles();

  @override
  ConsumerState<_NotificationTiles> createState() => _NotificationTilesState();
}

class _NotificationTilesState extends ConsumerState<_NotificationTiles> {
  bool? _ignoringBattery;

  @override
  void initState() {
    super.initState();
    unawaited(_readBattery());
  }

  Future<void> _readBattery() async {
    final value = await AppNotifications.isIgnoringBatteryOptimizations();
    if (mounted) setState(() => _ignoringBattery = value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final settings =
        ref.watch(notificationSettingsProvider).value ??
        const NotificationSettings();
    final prefs = ref.read(notificationSettingsProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(0, 6, 0, 2),
          child: Text('通知与后台', style: theme.textTheme.titleMedium),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.check_circle_outline),
          title: const Text('一轮结束时提醒'),
          subtitle: const Text('切到别的 App 也能知道这一轮跑完了'),
          value: settings.finished,
          onChanged: prefs.setFinished,
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.verified_user_outlined),
          title: const Text('审批与提问提醒'),
          subtitle: const Text('主机等你确认或回答时发通知'),
          value: settings.action,
          onChanged: prefs.setAction,
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.notifications_active_outlined),
          title: const Text('后台保活'),
          subtitle: const Text('常驻一条低优先级通知，减少后台被系统回收'),
          value: settings.keepAlive,
          onChanged: (value) async {
            await prefs.setKeepAlive(value);
            await ref.read(hostProvider.notifier).applyKeepAlive(value);
          },
        ),
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.battery_saver_outlined),
          title: const Text('电池优化'),
          subtitle: Text(
            _ignoringBattery == null
                ? '检查中…'
                : _ignoringBattery!
                ? '已忽略电池优化'
                : '未忽略：后台可能被系统限制',
            style: theme.textTheme.bodySmall?.copyWith(
              color: _ignoringBattery == true
                  ? scheme.onSurfaceVariant
                  : scheme.error,
            ),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await AppNotifications.requestIgnoreBatteryOptimizations();
            await Future<void>.delayed(const Duration(seconds: 1));
            await _readBattery();
          },
        ),
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.notifications_outlined),
          title: const Text('通知权限'),
          subtitle: const Text('申请系统通知权限 / 打开通知设置'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final granted = await AppNotifications.requestPermission();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(granted ? '通知已开启' : '还没拿到通知权限，可在系统设置里开'),
                action: granted
                    ? null
                    : SnackBarAction(
                        label: '去设置',
                        onPressed: AppNotifications.openNotificationSettings,
                      ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// 对话字号：三档往上加，默认标准（正文 15）。
class _TextScaleTile extends ConsumerWidget {
  const _TextScaleTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scale = ref.watch(chatTextScaleProvider).value ?? 1.0;
    final size = DlType.chatBase * scale;
    return ListTile(
      leading: const Icon(Icons.format_size),
      title: const Text('对话字号'),
      subtitle: Text(
        '${ChatTextScale.label(scale)} · 正文 ${size.toStringAsFixed(1)}',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        final picked = await showModalBottomSheet<double>(
          context: context,
          showDragHandle: true,
          builder: (sheet) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '对话字号',
                      style: Theme.of(sheet).textTheme.titleSmall,
                    ),
                  ),
                ),
                for (final (value, label) in ChatTextScale.steps)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      value == scale
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      size: 20,
                    ),
                    title: Text(label),
                    subtitle: Text(
                      '正文 ${(DlType.chatBase * value).toStringAsFixed(1)}',
                    ),
                    onTap: () => Navigator.of(sheet).pop(value),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
        if (picked != null && context.mounted) {
          await ref.read(chatTextScaleProvider.notifier).save(picked);
        }
      },
    );
  }
}

/// 设置 › 宠物：现在选的哪只、多大，点进去改。
class _PetTile extends ConsumerWidget {
  const _PetTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(petPrefsProvider).value ?? const PetPrefs();
    final pack = ref.watch(currentPetPackProvider).value;
    final name = prefs.enabled ? (pack?.name ?? '读取中…') : '不显示';
    final size = prefs.size == PetSize.custom
        ? '自定义 ${customHeightLabel(prefs.customHeight)}'
        : prefs.size.label;
    return ListTile(
      leading: const Icon(Icons.pets_outlined),
      title: const Text('宠物'),
      subtitle: Text(prefs.enabled ? '$name · $size' : name),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => PetSettingsPage.open(context),
    );
  }
}

class _ProviderDirectory extends ConsumerStatefulWidget {
  const _ProviderDirectory();

  @override
  ConsumerState<_ProviderDirectory> createState() => _ProviderDirectoryState();
}

class _ProviderDirectoryState extends ConsumerState<_ProviderDirectory> {
  String _search = '';
  bool _refreshing = false;
  bool _offline = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh({bool force = false}) async {
    setState(() {
      _refreshing = true;
      _offline = false;
    });
    try {
      await ref
          .read(modelCatalogProvider.notifier)
          .refreshDirectory(force: force);
    } catch (_) {
      if (mounted) setState(() => _offline = true);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(modelCatalogProvider);
    final data = catalog.value;
    final endpoints =
        (data?.isOnline == true || _offline ? data?.endpoints : null) ??
        const <String, ModelEndpoint>{};
    final visible =
        endpoints.values
            .where(
              (entry) =>
                  '${entry.name} ${entry.id}'.toLowerCase().contains(_search),
            )
            .toList()
          ..sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          );
    final preferred = [for (final id in commonProviders) ?endpoints[id]];
    final remaining = visible
        .where(
          (item) => _search.isNotEmpty || !commonProviders.contains(item.id),
        )
        .toList();
    ListTile providerTile(ModelEndpoint endpoint) => ListTile(
      title: Text(endpoint.name),
      subtitle: Text(Uri.tryParse(endpoint.baseUrl)?.host ?? endpoint.baseUrl),
      trailing: const Icon(Icons.chevron_right),
      onTap: () =>
          Navigator.of(context).pop((endpoint: endpoint as ModelEndpoint?)),
    );
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('添加供应商'),
        actions: [
          IconButton(
            tooltip: '刷新在线目录',
            onPressed: _refreshing ? null : () => _refresh(force: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
                    child: TextField(
                      decoration: _fieldStyle('搜索供应商')
                          .copyWith(prefixIcon: const Icon(Icons.search)),
                      onChanged: (text) =>
                          setState(() => _search = text.trim().toLowerCase()),
                    ),
                  ),
                ),
                if (_refreshing || catalog.isLoading)
                  const SliverToBoxAdapter(child: LinearProgressIndicator()),
                if (_offline)
                  const SliverToBoxAdapter(
                    child: ListTile(title: Text('在线目录暂时不可用，正在显示已加载的供应商。')),
                  ),
                SliverToBoxAdapter(
                  child: ListTile(
                    leading: const Icon(Icons.add_link),
                    title: const Text('自定义 API'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        Navigator.of(context)
                            .pop((endpoint: null as ModelEndpoint?)),
                  ),
                ),
                if (_search.isEmpty && preferred.isNotEmpty) ...[
                  SliverToBoxAdapter(
                    child: ListTile(
                      title: Text('常用供应商', style: theme.textTheme.titleSmall),
                    ),
                  ),
                  SliverList.list(
                    children: preferred.map(providerTile).toList(),
                  ),
                  SliverToBoxAdapter(
                    child: ListTile(
                      title: Text('更多供应商', style: theme.textTheme.titleSmall),
                    ),
                  ),
                ],
                if (_search.isNotEmpty && remaining.isEmpty && !_refreshing)
                  const SliverToBoxAdapter(
                    child: ListTile(title: Text('没有匹配的供应商')),
                  ),
                SliverList.builder(
                  itemCount: remaining.length,
                  itemBuilder: (context, index) =>
                      providerTile(remaining[index]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

InputDecoration _fieldStyle(String label, {String? hint, String? helper}) =>
    InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helper,
      helperMaxLines: 3,
      filled: true,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    );

class _EndpointPage extends ConsumerStatefulWidget {
  const _EndpointPage({required this.endpoint, required this.existing});

  final ModelEndpoint? endpoint;
  final bool existing;

  @override
  ConsumerState<_EndpointPage> createState() => _EndpointPageState();
}

class _EndpointPageState extends ConsumerState<_EndpointPage> {
  late final _name = TextEditingController(text: widget.endpoint?.name);
  late final _url = TextEditingController(text: widget.endpoint?.baseUrl);
  late final _manual = TextEditingController(
    text: widget.endpoint?.manualModel,
  );
  final _key = TextEditingController();
  late ModelProtocol _protocol =
      widget.endpoint?.protocol ?? ModelProtocol.openai;
  bool _busy = false;
  bool _advanced = false;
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
        decoration: _fieldStyle('供应商名称'),
      ),
      TextField(
        controller: _url,
        enabled: !_busy,
        keyboardType: TextInputType.url,
        autocorrect: false,
        decoration: _fieldStyle('API 地址', hint: 'https://example.com/v1'),
      ),
      DropdownButtonFormField<ModelProtocol>(
        initialValue: _protocol,
        isExpanded: true,
        decoration: _fieldStyle('协议'),
        onChanged: _busy
            ? null
            : (value) {
                if (value != null) setState(() => _protocol = value);
              },
        items: [
          for (final value in ModelProtocol.values)
            DropdownMenuItem(value: value, child: Text(_protocolLabel(value))),
        ],
      ),
      TextField(
        controller: _manual,
        enabled: !_busy,
        autocorrect: false,
        decoration: _fieldStyle('模型 ID（可选）', helper: '接口没有模型列表时填写'),
      ),
    ];
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.endpoint?.name ?? '自定义 API')),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                if (widget.endpoint case final endpoint?) ...[
                  Text(endpoint.baseUrl, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 16),
                ],
                TextField(
                  controller: _key,
                  enabled: !_busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: _fieldStyle(
                    widget.existing ? '替换 API Key（可留空）' : 'API Key',
                  ),
                ),
                const SizedBox(height: 12),
                if (!custom)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: _busy
                          ? null
                          : () => setState(() => _advanced = !_advanced),
                      icon: Icon(
                        _advanced ? Icons.expand_less : Icons.expand_more,
                      ),
                      label: const Text('高级选项'),
                    ),
                  ),
                if (custom || _advanced)
                  for (final field in fields)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: field,
                    ),
                if (_error case final message?)
                  Text(
                    message,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                if (_busy) const LinearProgressIndicator(),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton(
                      onPressed: _busy ? null : _save,
                      child: const Text('连接并保存'),
                    ),
                    if (widget.existing)
                      TextButton(
                        onPressed: _busy ? null : () => _save(remove: true),
                        child: const Text('移除供应商'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
