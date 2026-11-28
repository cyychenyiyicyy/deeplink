import 'package:flutter/services.dart';

/// Deeplink 的通知 / 前台服务 / 电池优化门面。
///
/// 只依赖 `flutter/services.dart`，不引入任何插件。通道名
/// `app.deeplink/notifications`，原生实现见
/// `android/app/src/main/kotlin/app/deeplink/mobile/AppNotifications.kt`。
///
/// 所有方法在任何平台上都能安全调用：原生实现缺失（iOS / 桌面 / 测试）时
/// 由 [OptionalMethodChannel] 吞掉 `MissingPluginException`，平台侧其它异常
/// 也会被就地捕获，统一退化成返回 `false` 或空跑。因此调用方可以放心地在
/// 主流程里 `await`，不需要额外的可用性判断。
class AppNotifications {
  AppNotifications._();

  static const MethodChannel _channel = OptionalMethodChannel(
    'app.deeplink/notifications',
  );

  /// 平台是否支持通知。只有 Android 返回 `true`，其它平台返回 `false`。
  static Future<bool> available() => _callBool('available');

  /// 请求通知权限（Android 13+ 的运行时权限），返回是否已授权。
  ///
  /// Android 13 以下没有这个运行时权限，此时返回「通知总开关是否打开」。
  /// 弹窗期间 Activity 被销毁会导致原生回调永远不来，所以这里带超时：
  /// 超时按「未授权」处理，调用方不会被挂死。
  static Future<bool> requestPermission() async {
    try {
      final granted = await _channel
          .invokeMethod<Object?>('requestPermission')
          .timeout(const Duration(seconds: 60), onTimeout: () => null);
      return granted is bool && granted;
    } catch (_) {
      return false;
    }
  }

  /// 「正在工作」通知：同一个 id 原地更新（不叠加），[count] 个会话在运行。
  ///
  /// 低优先级、静默、不可点击展开、不显示角标。[count] <= 0 时等价于
  /// [clearWorking]。
  static Future<void> showWorking(int count) async {
    if (count <= 0) {
      await clearWorking();
      return;
    }
    await _call('showWorking', <String, Object?>{'count': count});
  }

  /// 取消「正在工作」通知。
  static Future<void> clearWorking() async {
    await _call('clearWorking');
  }

  /// 一轮结束的通知：默认优先级、有声音、点击打开 App。
  ///
  /// [title] 一般是会话名，[body] 是一句话摘要。只有一个通知位，下一条会覆盖
  /// 上一条（后到的更重要）。
  static Future<void> showFinished({
    required String title,
    required String body,
  }) async {
    await _call('showFinished', <String, Object?>{
      'title': title,
      'body': body,
    });
  }

  /// 需要人处理（审批 / 提问）：高优先级 + 声音 + 可弹出，点击打开 App。
  ///
  /// [id] 用来区分通知位：同一会话同类提醒用同一个 id 时会覆盖旧的那条。
  static Future<void> showAction({
    required String id,
    required String title,
    required String body,
  }) async {
    await _call('showAction', <String, Object?>{
      'id': id,
      'title': title,
      'body': body,
    });
  }

  /// 撤掉某个 [id] 对应的「需要处理」通知（例如用户已经在 App 里处理完了）。
  static Future<void> cancelAction(String id) async {
    await _call('cancelAction', <String, Object?>{'id': id});
  }

  /// 启动前台服务保活：常驻通知，低优先级、静默、不可划掉。
  ///
  /// [body] 例如「3 个会话在运行」。Android 12+ 禁止后台启动前台服务，只在
  /// App 处于前台时调用；启动失败会被吞掉（不崩、不弹错误）。
  static Future<void> startKeepAlive({required String body}) async {
    await _call('startKeepAlive', <String, Object?>{'body': body});
  }

  /// 更新保活通知的文案（服务已在运行时）；服务没在跑时也会尝试启动。
  static Future<void> updateKeepAlive({required String body}) async {
    await _call('updateKeepAlive', <String, Object?>{'body': body});
  }

  /// 停止前台服务并移除常驻通知。
  static Future<void> stopKeepAlive() async {
    await _call('stopKeepAlive');
  }

  /// 是否已经忽略电池优化（Android 的 `PowerManager.isIgnoringBatteryOptimizations`）。
  static Future<bool> isIgnoringBatteryOptimizations() =>
      _callBool('isIgnoringBatteryOptimizations');

  /// 弹出系统的「忽略电池优化」请求；机型不支持时退到电池优化设置列表。
  static Future<void> requestIgnoreBatteryOptimizations() async {
    await _call('requestIgnoreBatteryOptimizations');
  }

  /// 跳到本 App 的系统通知设置页。
  static Future<void> openNotificationSettings() async {
    await _call('openNotificationSettings');
  }

  static Future<Object?> _call(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } catch (_) {
      // 通知是锦上添花：任何平台异常都不允许冒泡到主流程。
      return null;
    }
  }

  static Future<bool> _callBool(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final Object? value = await _call(method, arguments);
    return value is bool && value;
  }
}
