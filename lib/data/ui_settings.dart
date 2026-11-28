import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_services.dart';

/// 界面偏好（对话字号）。存在安全存储里，跟搜索后端同一个地方，不额外引入依赖。
final chatTextScaleProvider = AsyncNotifierProvider<ChatTextScale, double>(
  ChatTextScale.new,
);

class ChatTextScale extends AsyncNotifier<double> {
  static const _key = 'deeplink.chat.scale';

  /// 可选档位与名字。默认「标准」= 1.0（正文 15sp）。
  static const steps = <(double, String)>[
    (0.9, '小'),
    (1.0, '标准'),
    (1.15, '大'),
    (1.3, '特大'),
  ];

  @override
  Future<double> build() async {
    final raw = await ref.watch(secretsProvider).read(key: _key);
    final value = double.tryParse(raw ?? '');
    return steps.any((step) => step.$1 == value) ? value! : 1.0;
  }

  Future<void> save(double scale) async {
    final value = steps.any((step) => step.$1 == scale) ? scale : 1.0;
    await ref.read(secretsProvider).write(key: _key, value: '$value');
    if (ref.mounted) state = AsyncData(value);
  }

  static String label(double scale) =>
      steps.where((step) => step.$1 == scale).firstOrNull?.$2 ?? '标准';
}
