import 'package:flutter/widgets.dart';

/// App 是否在前台。本地聊天与远程会话都用它决定「要不要发通知」：
/// 人在 App 里就不打扰，切到别的 App 才提醒。
final ValueNotifier<bool> appInForeground = ValueNotifier<bool>(true);

/// 挂在 `runApp` 之前，跟随生命周期更新 [appInForeground]。
class AppForegroundWatcher extends WidgetsBindingObserver {
  AppForegroundWatcher._();

  static AppForegroundWatcher install() {
    final watcher = AppForegroundWatcher._();
    try {
      final binding = WidgetsBinding.instance;
      binding.addObserver(watcher);
      final state = binding.lifecycleState;
      appInForeground.value =
          state == null || state == AppLifecycleState.resumed;
    } catch (_) {
      // 绑定没准备好也不能影响启动：默认当成前台，后面靠生命周期回调纠正。
    }
    return watcher;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    appInForeground.value = state == AppLifecycleState.resumed;
  }
}
