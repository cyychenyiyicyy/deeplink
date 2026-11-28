import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_services.dart';

/// 通知与后台保活的偏好。
///
/// 开关本身只是几个布尔，存在安全存储里（跟搜索后端同一个地方），
/// 真正的通知/前台服务在 `lib/platform/app_notifications.dart`。
class NotificationSettings {
  const NotificationSettings({
    this.finished = true,
    this.action = true,
    this.keepAlive = false,
  });

  /// 一轮结束时发通知。
  final bool finished;

  /// 审批 / 提问这类需要人处理的通知。
  final bool action;

  /// 前台服务保活（常驻通知，后台不被系统回收）。
  final bool keepAlive;

  NotificationSettings copyWith({
    bool? finished,
    bool? action,
    bool? keepAlive,
  }) => NotificationSettings(
    finished: finished ?? this.finished,
    action: action ?? this.action,
    keepAlive: keepAlive ?? this.keepAlive,
  );
}

final notificationSettingsProvider =
    AsyncNotifierProvider<NotificationPreferences, NotificationSettings>(
      NotificationPreferences.new,
    );

class NotificationPreferences extends AsyncNotifier<NotificationSettings> {
  static const _finishedKey = 'deeplink.notify.finished';
  static const _actionKey = 'deeplink.notify.action';
  static const _keepAliveKey = 'deeplink.keepalive';

  @override
  Future<NotificationSettings> build() async {
    final secrets = ref.watch(secretsProvider);
    Future<bool> read(String key, bool fallback) async =>
        switch (await secrets.read(key: key)) {
          'true' => true,
          'false' => false,
          _ => fallback,
        };
    return NotificationSettings(
      finished: await read(_finishedKey, true),
      action: await read(_actionKey, true),
      keepAlive: await read(_keepAliveKey, false),
    );
  }

  Future<void> setFinished(bool value) async {
    await ref.read(secretsProvider).write(key: _finishedKey, value: '$value');
    state = AsyncData(
      (state.value ?? const NotificationSettings()).copyWith(finished: value),
    );
  }

  Future<void> setAction(bool value) async {
    await ref.read(secretsProvider).write(key: _actionKey, value: '$value');
    state = AsyncData(
      (state.value ?? const NotificationSettings()).copyWith(action: value),
    );
  }

  Future<void> setKeepAlive(bool value) async {
    await ref.read(secretsProvider).write(key: _keepAliveKey, value: '$value');
    state = AsyncData(
      (state.value ?? const NotificationSettings()).copyWith(keepAlive: value),
    );
  }
}
