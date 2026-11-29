import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/app_services.dart';
import 'pet_state.dart';

/// 宠物设置（选哪只、多大、安静模式、站在胶囊的哪个位置）。
///
/// 跟「对话字号」一样存在安全存储里：都是几条短字符串，没必要为一个键值就
/// 引入 shared_preferences。读不出来（没有平台实现 / 测试环境）时用默认值，
/// 不影响界面。
final petPrefsProvider = AsyncNotifierProvider<PetPrefsNotifier, PetPrefs>(
  PetPrefsNotifier.new,
);

class PetPrefsNotifier extends AsyncNotifier<PetPrefs> {
  static const keys = (
    pet: 'deeplink.pet.id',
    size: 'deeplink.pet.size',
    height: 'deeplink.pet.height',
    quiet: 'deeplink.pet.quiet',
    position: 'deeplink.pet.position',
  );

  @override
  Future<PetPrefs> build() async {
    final secrets = ref.watch(secretsProvider);
    try {
      final values = await Future.wait([
        secrets.read(key: keys.pet),
        secrets.read(key: keys.size),
        secrets.read(key: keys.height),
        secrets.read(key: keys.quiet),
        secrets.read(key: keys.position),
      ]);
      final height = double.tryParse(values[2] ?? '');
      final position = double.tryParse(values[4] ?? '');
      return PetPrefs(
        petId: values[0] == null || values[0]!.isEmpty
            ? defaultPetId
            : values[0]!,
        size: PetSize.fromName(values[1]),
        customHeight: height == null ? 30 : snapCustomHeight(height),
        quiet: values[3] == '1',
        position: (position ?? PetPrefs.defaultPosition).clamp(0.0, 1.0),
        loaded: true,
      );
    } on Object {
      // 安全存储不可用：跑这一次用默认值，界面照常。
      return const PetPrefs(loaded: true);
    }
  }

  /// 先落到界面，再落盘；写不进去只影响下次启动，不弹错。
  Future<void> _save(PetPrefs next) async {
    state = AsyncData(next);
    final secrets = ref.read(secretsProvider);
    try {
      await Future.wait([
        secrets.write(key: keys.pet, value: next.petId),
        secrets.write(key: keys.size, value: next.size.name),
        secrets.write(key: keys.height, value: '${next.customHeight}'),
        secrets.write(key: keys.quiet, value: next.quiet ? '1' : '0'),
        secrets.write(key: keys.position, value: '${next.position}'),
      ]);
    } on Object {
      // 只在这一轮里生效。
    }
  }

  Future<void> setPet(String petId) =>
      _save((state.value ?? const PetPrefs()).copyWith(petId: petId));

  Future<void> setSize(PetSize size) =>
      _save((state.value ?? const PetPrefs()).copyWith(size: size));

  Future<void> setCustomHeight(double height) => _save(
    (state.value ?? const PetPrefs()).copyWith(
      customHeight: snapCustomHeight(height),
    ),
  );

  Future<void> setQuiet(bool quiet) =>
      _save((state.value ?? const PetPrefs()).copyWith(quiet: quiet));

  Future<void> setPosition(double position) => _save(
    (state.value ?? const PetPrefs()).copyWith(
      position: position.clamp(0.0, 1.0),
    ),
  );

  /// 回到新宠物的默认站位。
  Future<void> resetPosition() => _save(
    (state.value ?? const PetPrefs()).copyWith(
      position: PetPrefs.defaultPosition,
    ),
  );
}
