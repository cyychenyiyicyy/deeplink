import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../ui/deeplink_ui.dart';
import 'session_controls.dart';

/// 输入框上方的一排设置胶囊。
class RemoteControlBar extends StatelessWidget {
  const RemoteControlBar({
    super.key,
    required this.controls,
    required this.composing,
    required this.enabled,
  });

  final SessionControls controls;
  final bool composing;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (controls.loading) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(DlSpace.md, 0, DlSpace.md, 4),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.6,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '正在读取主机的模型与权限…',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
    }
    // 横向 SingleChildScrollView 会缩到内容宽度，放在 Column 里（默认居中）就
    // 变成「胶囊居中」了。撑满一行，胶囊始终贴着左边。
    return SizedBox(
      width: double.infinity,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(DlSpace.md, 0, DlSpace.md, 4),
        child: Row(
          children: [
            if (composing && controls.hasPresets) ...[
              DlCapsule(
                dense: true,
                icon: Icons.tune,
                label: controls.presetLabel,
                onTap: enabled
                    ? () => showRemotePresetSheet(context, controls)
                    : null,
              ),
              const SizedBox(width: 6),
            ],
            if (composing) ...[
              DlCapsule(
                dense: true,
                icon: Icons.folder_outlined,
                label: controls.workspaceDisplayLabel,
                onTap: enabled
                    ? () => showRemoteWorkspaceSheet(context, controls)
                    : null,
              ),
              const SizedBox(width: 6),
            ],
            DlCapsule(
              dense: true,
              icon: Icons.auto_awesome_outlined,
              label: controls.modelLabel,
              onTap: enabled
                  ? () => showRemoteModelSheet(context, controls)
                  : null,
            ),
            const SizedBox(width: 6),
            DlCapsule(
              dense: true,
              icon: Icons.shield_outlined,
              label: controls.permissionLabel,
              onTap: enabled
                  ? () => showRemotePermissionSheet(context, controls)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showRemoteModelSheet(
  BuildContext context,
  SessionControls controls,
) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _ModelSheet(controls: controls),
);

class _ModelSheet extends StatelessWidget {
  const _ModelSheet({required this.controls});

  final SessionControls controls;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AnimatedBuilder(
      animation: controls,
      builder: (context, _) {
        final model = controls.model;
        return SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.68,
          child: SafeArea(
            top: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('模型和思考强度', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 2),
                      Text(
                        controls.models.isEmpty
                            ? '主机没有返回模型列表'
                            : '${controls.models.length} 个可用模型',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (controls.models.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: TextButton(
                      onPressed: controls.load,
                      child: const Text('重新读取'),
                    ),
                  )
                else
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      itemCount: controls.models.length,
                      itemBuilder: (context, index) {
                        final item = controls.models[index];
                        final selected = item.key == model?.key;
                        final showProvider =
                            index == 0 ||
                            controls.models[index - 1].provider !=
                                item.provider;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (showProvider)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(8, 10, 8, 2),
                                child: Text(
                                  item.provider,
                                  style: DlType.eyebrow(
                                    scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            DlRow(
                              height: 44,
                              selected: selected,
                              onTap: () => controls.selectModel(item),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      item.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color: scheme.onSurface,
                                            fontWeight: selected
                                                ? FontWeight.w600
                                                : FontWeight.w400,
                                          ),
                                    ),
                                  ),
                                  if (selected)
                                    Icon(
                                      Icons.check,
                                      size: 17,
                                      color: scheme.primary,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                if (model != null && model.canThink) ...[
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '思考强度',
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        Text(
                          model.efforts
                                  .where((item) => item.id == controls.effort)
                                  .firstOrNull
                                  ?.name ??
                              '',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _EffortSlider(controls: controls, model: model),
                ] else if (model != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      '这个模型使用供应商默认的思考设置。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _EffortSlider extends StatelessWidget {
  const _EffortSlider({required this.controls, required this.model});

  final SessionControls controls;
  final RemoteModel model;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final index = model.efforts
        .indexWhere((item) => item.id == controls.effort)
        .clamp(0, model.efforts.length - 1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Slider(
          value: index.toDouble(),
          min: 0,
          max: (model.efforts.length - 1).toDouble(),
          divisions: model.efforts.length - 1,
          label: model.efforts[index].name,
          onChanged: (value) =>
              controls.selectEffort(model.efforts[value.round()].id),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final effort in model.efforts)
                Text(effort.name, style: theme.textTheme.labelSmall),
            ],
          ),
        ),
      ],
    );
  }
}

Future<void> showRemotePermissionSheet(
  BuildContext context,
  SessionControls controls,
) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => AnimatedBuilder(
    animation: controls,
    builder: (context, _) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text('权限模式', style: Theme.of(context).textTheme.titleSmall),
          ),
          if (controls.permissions.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('主机没有返回权限模式。'),
            )
          else
            for (final option in controls.permissions)
              ListTile(
                dense: true,
                leading: Icon(
                  option.value == controls.permission
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 20,
                ),
                title: Text(option.name),
                subtitle: option.description.isEmpty
                    ? null
                    : Text(
                        option.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                onTap: () {
                  controls.selectPermission(option.value);
                  Navigator.of(context).pop();
                },
              ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  ),
);

Future<void> showRemotePresetSheet(
  BuildContext context,
  SessionControls controls,
) => showModalBottomSheet<void>(
  context: context,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => AnimatedBuilder(
    animation: controls,
    builder: (context, _) => SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text('使用的模式', style: Theme.of(context).textTheme.titleSmall),
          ),
          ListTile(
            dense: true,
            leading: Icon(
              controls.preset == null
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
              size: 20,
            ),
            title: Text(
              controls.defaultPreset == null
                  ? '主机默认'
                  : '主机默认 · ${controls.defaultPreset!.name}',
            ),
            onTap: () {
              controls.selectPreset(null);
              Navigator.of(context).pop();
            },
          ),
          for (final option in controls.presets)
            ListTile(
              dense: true,
              leading: Icon(
                option.id == controls.preset
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                size: 20,
              ),
              title: Text(option.name),
              subtitle: option.description.isEmpty
                  ? null
                  : Text(
                      option.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
              onTap: () {
                controls.selectPreset(option.id);
                Navigator.of(context).pop();
              },
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  ),
);

Future<void> showRemoteWorkspaceSheet(
  BuildContext context,
  SessionControls controls,
) {
  // 打开时补读一次默认目录：页面初始化时它可能还没回来。
  unawaited(controls.loadDefaultWorkspace());
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => AnimatedBuilder(
      animation: controls,
      builder: (context, _) {
        final theme = Theme.of(context);
        final match = controls.defaultWorkspaceMatch;
        final defaultName = controls.defaultWorkspaceLabel;
        final defaultPath = controls.defaultWorkspace?.path ?? '';
        final defaultShown = match == null;
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Text('工作区', style: theme.textTheme.titleSmall),
              ),
              // 默认目录和列表里某条重复时，不重复列两遍：那一条自己带「默认」。
              if (defaultShown)
                ListTile(
                  dense: true,
                  leading: Icon(
                    controls.workspaceId == null
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    size: 20,
                  ),
                  title: Text(
                    defaultName.isEmpty ? '主机默认目录' : '主机默认 · $defaultName',
                  ),
                  subtitle: defaultPath.isEmpty
                      ? null
                      : Text(
                          defaultPath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                  trailing: controls.defaultWorkspaceLoading
                      ? const SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 1.8),
                        )
                      : null,
                  onTap: () {
                    controls.selectWorkspace(null);
                    Navigator.of(context).pop();
                  },
                ),
              for (final option in controls.workspaces)
                ListTile(
                  dense: true,
                  leading: Icon(
                    (match != null
                            ? option.id == match.id &&
                                  controls.workspaceId == null
                            : option.id == controls.workspaceId)
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    size: 20,
                  ),
                  title: Row(
                    children: [
                      Flexible(child: Text(option.title)),
                      if (option.id == match?.id) ...[
                        const SizedBox(width: 6),
                        _DefaultBadge(theme: theme),
                      ],
                    ],
                  ),
                  subtitle: Text(
                    option.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () {
                    controls.selectWorkspace(
                      option.id == match?.id ? null : option.id,
                    );
                    Navigator.of(context).pop();
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    ),
  );
}

/// 「默认」小标：表示这一条就是主机没选工作区时用的那个目录。
class _DefaultBadge extends StatelessWidget {
  const _DefaultBadge({required this.theme});
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: ShapeDecoration(
        color: scheme.secondaryContainer,
        shape: DlShape.pill,
      ),
      child: Text(
        '默认',
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 10,
          color: scheme.onSecondaryContainer,
        ),
      ),
    );
  }
}
