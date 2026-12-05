import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'dsh_client.dart';

/// 远程会话的「会话级设置」：模型 / 思考强度 / 权限模式 / agent 预设 / 工作区。
///
/// 全部按 DSH 的远程 RPC 取：`session/modelCatalog`、`session/selectModel`、
/// `permissionPresets/catalog`、`commands/execute`（`/permission`）。
/// agent preset 的接口在不同主机版本上名字不一样，这里按候选顺序探测，
/// 探不到就把这一项藏起来（不影响其它设置）。

class RemoteEffort {
  const RemoteEffort(this.id, this.name);
  final String id;
  final String name;
}

class RemoteModel {
  const RemoteModel({
    required this.provider,
    required this.id,
    required this.name,
    this.efforts = const [],
    this.defaultEffort,
  });

  final String provider;
  final String id;
  final String name;
  final List<RemoteEffort> efforts;
  final String? defaultEffort;

  bool get canThink => efforts.length > 1;
  String get key => '$provider/$id';

  static RemoteModel? parse(Object? value, String provider) {
    if (value is! Map) return null;
    final id = value['id'];
    if (id is! String || id.isEmpty) return null;
    final reasoning = value['reasoning'];
    final efforts = <RemoteEffort>[];
    if (reasoning is Map && reasoning['efforts'] is List) {
      for (final item in (reasoning['efforts'] as List).whereType<Map>()) {
        final effortId = item['id'];
        if (effortId is! String || effortId.isEmpty) continue;
        final name = item['name'];
        efforts.add(
          RemoteEffort(
            effortId,
            name is String && name.isNotEmpty ? name : effortId,
          ),
        );
      }
    }
    final name = value['name'];
    return RemoteModel(
      provider: provider,
      id: id,
      name: name is String && name.isNotEmpty ? name : id,
      efforts: efforts,
      defaultEffort: reasoning is Map && reasoning['defaultEffort'] is String
          ? reasoning['defaultEffort'] as String
          : null,
    );
  }
}

class PermissionOption {
  const PermissionOption(this.value, this.name, this.description);
  final String value;
  final String name;
  final String description;

  static PermissionOption? parse(Object? value) {
    if (value is! Map) return null;
    final id = value['value'];
    if (id is! String || id.isEmpty) return null;
    final name = value['name'];
    final description = value['description'];
    return PermissionOption(
      id,
      name is String && name.isNotEmpty ? name : id,
      description is String ? description : '',
    );
  }
}

class AgentPresetOption {
  const AgentPresetOption(
    this.id,
    this.name,
    this.description, {
    this.isDefault = false,
    this.broken = '',
  });
  final String id;
  final String name;
  final String description;
  final bool isDefault;
  final String broken;

  static AgentPresetOption? parse(Object? value) {
    if (value is! Map) return null;
    final id = value['id'] ?? value['name'] ?? value['preset'];
    if (id is! String || id.isEmpty) return null;
    final name = value['name'] ?? value['title'] ?? value['label'];
    final description = value['description'] ?? value['summary'];
    final broken = value['broken'];
    return AgentPresetOption(
      id,
      name is String && name.isNotEmpty ? name : id,
      description is String ? description : '',
      isDefault: value['isDefault'] == true,
      broken: broken is String ? broken : '',
    );
  }
}

class WorkspaceOption {
  const WorkspaceOption(this.id, this.title, this.path);
  final String id;
  final String title;
  final String path;
}

/// 一个连接上的会话设置目录 + 当前选择。
class SessionControls extends ChangeNotifier {
  SessionControls(this.connection);

  final DshHostConnection connection;

  bool loading = true;
  String? error;
  bool _disposed = false;

  /// 用户在这台设备上亲手改过的设置；只有改过的才会落到已存在的会话上，
  /// 免得一进会话就把主机默认值写回去。
  bool modelTouched = false;
  bool permissionTouched = false;
  bool presetTouched = false;

  List<RemoteModel> models = const [];
  List<PermissionOption> permissions = const [];
  List<AgentPresetOption> presets = const [];
  List<WorkspaceOption> workspaces = const [];

  /// 主机的「默认目录」（DSH 的默认工作区）。新对话没选工作区时用的就是它；
  /// 名字取主机给的 title（通常是目录名），取不到时回落到「主机默认目录」。
  DshWorkspace? defaultWorkspace;
  bool defaultWorkspaceLoaded = false;
  bool defaultWorkspaceLoading = false;

  RemoteModel? model;
  String? effort;
  String? permission;
  String? preset;
  String? workspaceId;

  bool get hasPresets => presets.isNotEmpty;

  String get modelLabel => model == null
      ? '选择模型'
      : effort == null || effort!.isEmpty
      ? model!.name
      : '${model!.name} · ${_effortName(model!, effort!)}';

  String get permissionLabel =>
      permissions
          .where((option) => option.value == permission)
          .firstOrNull
          ?.name ??
      '权限';

  AgentPresetOption? get defaultPreset =>
      presets.where((option) => option.isDefault).firstOrNull;

  String get presetLabel =>
      presets.where((option) => option.id == preset).firstOrNull?.name ??
      (preset == null ? (defaultPreset?.name ?? '默认模式') : preset!);

  String get workspaceLabel =>
      workspaces
          .where((option) => option.id == workspaceId)
          .firstOrNull
          ?.title ??
      '工作区';

  /// 与默认目录同路径的工作区（有重复时只显示那一条，加「默认」标记）。
  WorkspaceOption? get defaultWorkspaceMatch {
    final path = defaultWorkspace?.path;
    if (path == null || path.isEmpty) return null;
    return workspaces
        .where((option) => _samePath(option.path, path))
        .firstOrNull;
  }

  /// 默认目录显示成什么：优先用列表里同名那条的标题，保证「显示到一样的」。
  String get defaultWorkspaceLabel =>
      defaultWorkspaceMatch?.title ?? defaultWorkspace?.name ?? '';

  /// 没选工作区时显示「默认 · 目录名」；已经选了就显示那个工作区的名字。
  String get workspaceDisplayLabel {
    if (workspaceId != null) {
      return workspaces
              .where((option) => option.id == workspaceId)
              .firstOrNull
              ?.title ??
          workspaceLabel;
    }
    final name = defaultWorkspaceLabel;
    return name.isEmpty ? '默认目录' : '默认 · $name';
  }

  /// 读主机的默认目录（`workspace/initializeDefault` 会复用已存在的那个）。
  /// 老主机没有这个接口时静默放弃，界面回落成「主机默认目录」。
  Future<void> loadDefaultWorkspace() async {
    if (defaultWorkspaceLoaded || defaultWorkspaceLoading) return;
    defaultWorkspaceLoading = true;
    _notify();
    try {
      final raw = await connection.call(
        'workspace/initializeDefault',
        const <String, Object?>{},
      );
      final value = raw is Map ? raw['workspace'] : null;
      defaultWorkspace = DshWorkspace.parse(value);
      // initializeDefault 可能刚把它建出来：重读一次列表，重复时才能合并显示。
      if (defaultWorkspace != null) {
        final list = await connection.workspaces();
        workspaces = [
          for (final item in list)
            WorkspaceOption(item.id, item.name, item.path),
        ];
      }
    } catch (_) {
      // 保持 defaultWorkspace 为空即可。
    }
    defaultWorkspaceLoading = false;
    defaultWorkspaceLoaded = true;
    _notify();
  }

  static bool _samePath(String a, String b) {
    String norm(String value) => value
        .trim()
        .replaceAll('\\', '/')
        .replaceAll(RegExp(r'/+$'), '')
        .toLowerCase();
    return norm(a) == norm(b);
  }

  String _effortName(RemoteModel model, String id) =>
      model.efforts.where((effort) => effort.id == id).firstOrNull?.name ?? id;

  Future<void> load() async {
    loading = true;
    error = null;
    _notify();
    Object? failure;
    await Future.wait([
      () async {
        try {
          final raw = await connection.call('session/modelCatalog', const {});
          final groups = raw is Map ? raw['groups'] : null;
          final parsed = <RemoteModel>[];
          if (groups is List) {
            for (final group in groups.whereType<Map>()) {
              final provider = group['id'];
              if (provider is! String) continue;
              final list = group['models'];
              if (list is! List) continue;
              for (final item in list) {
                final model = RemoteModel.parse(item, provider);
                if (model != null) parsed.add(model);
              }
            }
          }
          models = parsed;
          if (raw is Map && raw['default'] is Map) {
            final fallback = raw['default'] as Map;
            final provider = fallback['provider'];
            final id = fallback['model'] ?? fallback['id'];
            if (provider is String && id is String) {
              model ??= models
                  .where((item) => item.provider == provider && item.id == id)
                  .firstOrNull;
              effort ??= fallback['reasoningEffort'] is String
                  ? fallback['reasoningEffort'] as String
                  : null;
            }
          }
        } catch (failure_) {
          failure ??= failure_;
        }
      }(),
      () async {
        try {
          final raw = await connection.call(
            'permissionPresets/catalog',
            const {},
          );
          final options = raw is Map ? raw['options'] : null;
          if (options is List) {
            permissions = options
                .map(PermissionOption.parse)
                .nonNulls
                .toList(growable: false);
          }
          if (raw is Map && raw['defaultPreset'] is String) {
            permission ??= raw['defaultPreset'] as String;
          }
        } catch (failure_) {
          failure ??= failure_;
        }
      }(),
      () async {
        try {
          final raw = await connection.call('agentPresets/list', const {});
          presets = _parsePresets(raw);
        } catch (_) {
          try {
            final raw = await connection.call('agent-preset/list', const {});
            presets = _parsePresets(raw);
          } catch (_) {
            presets = const [];
          }
        }
      }(),
      () async {
        try {
          workspaces = [
            for (final item in await connection.workspaces())
              WorkspaceOption(item.id, item.name, item.path),
          ];
        } catch (_) {
          workspaces = const [];
        }
      }(),
    ]);
    // 模型没声明当前值时，用第一个可用的 + 它的默认强度。
    if (model == null && models.isNotEmpty) {
      model = models.first;
      effort = model!.defaultEffort ?? model!.efforts.firstOrNull?.id;
    } else if (model != null && (effort == null || effort!.isEmpty)) {
      effort =
          model!.efforts
              .where((item) => item.id == model!.defaultEffort)
              .firstOrNull
              ?.id ??
          model!.efforts.firstOrNull?.id;
    }
    if (permission == null && permissions.isNotEmpty) {
      permission = permissions.first.value;
    }
    loading = false;
    if (models.isEmpty && permissions.isEmpty) {
      error = failure == null ? '主机没有返回可用的会话设置。' : _describe(failure);
    }
    _notify();
  }

  List<AgentPresetOption> _parsePresets(Object? raw) {
    final list = raw is List
        ? raw
        : raw is Map
        ? (raw['presets'] ?? raw['items'] ?? raw['agentPresets'])
        : null;
    if (list is! List) return const [];
    final parsed = list
        .map(AgentPresetOption.parse)
        .nonNulls
        .where((option) => option.broken.isEmpty)
        .toList(growable: false);
    // 主机的顺序就是展示顺序（order 缺省时保持返回顺序）。
    return parsed;
  }

  void selectModel(RemoteModel value, {bool markTouched = true}) {
    if (markTouched) modelTouched = true;
    model = value;
    effort =
        value.efforts
            .where((item) => item.id == value.defaultEffort)
            .firstOrNull
            ?.id ??
        value.efforts.firstOrNull?.id;
    _notify();
  }

  void selectEffort(String? value, {bool markTouched = true}) {
    if (markTouched) modelTouched = true;
    effort = value;
    _notify();
  }

  void selectPermission(String? value, {bool markTouched = true}) {
    if (markTouched) permissionTouched = true;
    permission = value;
    _notify();
  }

  void selectPreset(String? value, {bool markTouched = true}) {
    if (markTouched) presetTouched = true;
    preset = value;
    _notify();
  }

  void selectWorkspace(String? value) {
    workspaceId = value;
    _notify();
  }

  /// 会话已经创建时，把当前选择落到会话上（失败不阻断发送）。
  Future<List<String>> applyTo(String sessionId, {bool all = false}) async {
    final problems = <String>[];
    final chosen = model;
    if ((all || modelTouched) && chosen != null) {
      try {
        await connection.call('session/selectModel', {
          'request': {
            'sessionId': sessionId,
            'provider': chosen.provider,
            'model': chosen.id,
            if (effort != null && effort!.isNotEmpty) 'reasoningEffort': effort,
          },
        });
      } catch (error) {
        problems.add('模型：${_describe(error)}');
      }
    }
    final chosenPermission = permission;
    if ((all || permissionTouched) &&
        chosenPermission != null &&
        chosenPermission.isNotEmpty) {
      try {
        final result = await connection.call('commands/execute', {
          'agentId': sessionId,
          'line': '/permission $chosenPermission',
          'submittedAttachments': const <Object?>[],
        });
        if (result is Map && result['result'] is Map) {
          final inner = result['result'] as Map;
          if (inner['kind'] != null && inner['kind'] != 'success') {
            problems.add('权限：${inner['text'] ?? '主机拒绝了设置'}');
          }
        }
      } catch (error) {
        problems.add('权限：${_describe(error)}');
      }
    }
    final chosenPreset = preset;
    if ((all || presetTouched) && chosenPreset != null) {
      try {
        await _selectPreset(sessionId, chosenPreset);
      } catch (error) {
        problems.add('模式：${_describe(error)}');
      }
    }
    return problems;
  }

  /// 不同主机版本的方法名/参数名不完全一样，按「最可能 → 兜底」依次试。
  Future<void> _selectPreset(String sessionId, String value) async {
    final attempts = <(String, Map<String, Object?>)>[
      ('agentPresets/select', {'agentId': sessionId, 'agentPreset': value}),
      ('agentPresets/select', {'sessionId': sessionId, 'preset': value}),
      ('agent-preset/select', {'sessionId': sessionId, 'preset': value}),
    ];
    for (final (method, args) in attempts) {
      try {
        await connection.call(method, args);
        return;
      } catch (_) {
        continue;
      }
    }
    await connection.call('commands/execute', {
      'agentId': sessionId,
      'line': '/preset ',
      'submittedAttachments': const <Object?>[],
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  String _describe(Object? error) => switch (error) {
    DshException() => error.message,
    TimeoutException() => '主机响应超时。',
    _ => '$error',
  };
}
