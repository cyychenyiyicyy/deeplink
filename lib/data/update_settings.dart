import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_services.dart';

/// 检查更新的偏好。
class UpdateSettings {
  const UpdateSettings({this.autoCheck = true, this.previewChannel = false});

  /// 启动时自动检查一次。
  final bool autoCheck;

  /// 预览版本（dev 渠道）：打开后连 `-dev.N` 的 Release 一起看。
  final bool previewChannel;

  UpdateSettings copyWith({bool? autoCheck, bool? previewChannel}) =>
      UpdateSettings(
        autoCheck: autoCheck ?? this.autoCheck,
        previewChannel: previewChannel ?? this.previewChannel,
      );
}

final updateSettingsProvider =
    AsyncNotifierProvider<UpdatePreferences, UpdateSettings>(
      UpdatePreferences.new,
    );

class UpdatePreferences extends AsyncNotifier<UpdateSettings> {
  static const _autoKey = 'deeplink.update.auto';
  static const _previewKey = 'deeplink.update.preview';

  @override
  Future<UpdateSettings> build() async {
    final secrets = ref.watch(secretsProvider);
    Future<bool> read(String key, bool fallback) async =>
        switch (await secrets.read(key: key)) {
          'true' => true,
          'false' => false,
          _ => fallback,
        };
    return UpdateSettings(
      autoCheck: await read(_autoKey, true),
      previewChannel: await read(_previewKey, false),
    );
  }

  Future<void> setAutoCheck(bool value) async {
    await ref.read(secretsProvider).write(key: _autoKey, value: '$value');
    state = AsyncData(
      (state.value ?? const UpdateSettings()).copyWith(autoCheck: value),
    );
  }

  Future<void> setPreviewChannel(bool value) async {
    await ref.read(secretsProvider).write(key: _previewKey, value: '$value');
    state = AsyncData(
      (state.value ?? const UpdateSettings()).copyWith(previewChannel: value),
    );
  }
}
