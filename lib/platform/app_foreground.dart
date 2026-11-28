import 'package:flutter/widgets.dart';

/// App 是否在前台。本地聊天与远程会话都用它决定「要不要发通知」：
/// 人在 App 里就不打扰，切到别的 App 才提醒。
final ValueNotifier<bool> appInForeground = ValueNotifier<bool>(true);

/// 挂在 `runApp` 之前，跟随生命周期更新 [appInForeground]。
class AppForegroundWatcher extends WidgetsBindingObserver {
  AppForegroundWatcher._();

  static AppForegroundWatcher install() {
    final watcher = AppForegroundWatcher._();
    WidgetsBinding.instance.addObserver(watcher);
    appInForeground.value =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    return watcher;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    appInForeground.value = state == AppLifecycleState.resumed;
  }
}
