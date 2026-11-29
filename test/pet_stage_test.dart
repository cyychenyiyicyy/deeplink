import 'dart:convert';

import 'package:deeplink/features/pets/pet_library.dart';
import 'package:deeplink/features/pets/pet_pack.dart';
import 'package:deeplink/features/pets/pet_perch.dart';
import 'package:deeplink/features/pets/pet_prefs.dart';
import 'package:deeplink/features/pets/pet_sprite.dart';
import 'package:deeplink/features/pets/pet_stage.dart';
import 'package:deeplink/features/pets/pet_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'zip_builder.dart';

/// 不走安全存储：测试里直接给一份设置。
class _TestPrefs extends PetPrefsNotifier {
  _TestPrefs(this._value);
  final PetPrefs _value;

  @override
  Future<PetPrefs> build() async => _value;
}

/// 一条**很窄**的胶囊（只有 100 宽）和一个撑满的输入框。
///
/// 胶囊故意做窄：宠物能走多远只跟容器的宽度有关，跟脚下那条胶囊多宽无关。
Widget _stage({
  Key? key,
  required PetPerchRegistry registry,
  required PetPack pack,
  required PetPrefs prefs,
  PetMood mood = PetMood.idle,
  bool withCapsule = true,
}) {
  return ProviderScope(
    key: key,
    overrides: [
      currentPetPackProvider.overrideWith((ref) async => pack),
      petPrefsProvider.overrideWith(() => _TestPrefs(prefs)),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 600,
          child: PetPerchScope(
            registry: registry,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Column(
                  children: [
                    const Spacer(),
                    if (withCapsule)
                      PetPerch(
                        kind: PetPerchKind.capsule,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            key: const ValueKey('capsule'),
                            width: 100,
                            height: 30,
                            margin: const EdgeInsets.only(left: 12),
                            color: const Color(0xFFE3E3EC),
                          ),
                        ),
                      ),
                    PetPerch(
                      kind: PetPerchKind.composer,
                      child: Container(
                        key: const ValueKey('composer'),
                        height: 56,
                        margin: const EdgeInsets.all(12),
                        color: const Color(0xFFEDEDF3),
                      ),
                    ),
                  ],
                ),
                Positioned.fill(child: PetStage(mood: mood)),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  final pack = PetPack.parse(
    jsonDecode(jsonEncode(petPackJson())) as Map<String, Object?>,
    assetDir: 'assets/pets/test',
  );

  /// 测试环境 dpr=3、身体 30dp、内容框 10 美术像素 → 1 美术像素 = 3 逻辑像素。
  const scale = 3.0;
  final petWidth = pack.canvas.width * scale;
  const stageWidth = 400.0;
  final travel = stageWidth - petWidth;

  testWidgets('宠物站在胶囊顶边上（胶囊只决定高度）', (tester) async {
    final registry = PetPerchRegistry();
    await tester.pumpWidget(
      _stage(
        registry: registry,
        pack: pack,
        prefs: const PetPrefs(loaded: true),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    final capsule = tester.getRect(find.byKey(const ValueKey('capsule')));
    final sprite = tester.getRect(find.byType(PetSprite));
    final belowFeet = (pack.canvas.height - pack.baseline) * scale;
    // 脚踩在胶囊的顶边上。
    expect(sprite.bottom - belowFeet, closeTo(capsule.top + 1, 2));
    // 默认站位：容器可走范围的 25%，不是胶囊的 25%。
    expect(sprite.left, closeTo(travel * PetPrefs.defaultPosition, 2));
    expect(sprite.top, lessThan(capsule.top));
  });

  testWidgets('能走到容器最左边和最右边', (tester) async {
    for (final (position, expectLeft) in [(0.0, 0.0), (1.0, travel)]) {
      final registry = PetPerchRegistry();
      await tester.pumpWidget(
        _stage(
          key: ValueKey('stage-$position'),
          registry: registry,
          pack: pack,
          prefs: PetPrefs(loaded: true, position: position),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final sprite = tester.getRect(find.byType(PetSprite));
      expect(
        sprite.left,
        closeTo(expectLeft, 2),
        reason: '站位 $position 时应当停在 $expectLeft',
      );
      // 始终在容器里。
      expect(sprite.left, greaterThanOrEqualTo(-1));
      expect(sprite.right, lessThanOrEqualTo(stageWidth + 1));
    }
  });

  testWidgets('拖动之后按整条容器换算，能在胶囊之外停住', (tester) async {
    final registry = PetPerchRegistry();
    await tester.pumpWidget(
      _stage(
        registry: registry,
        pack: pack,
        prefs: const PetPrefs(loaded: true, position: 0),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    // 拖到远远超出胶囊宽度（12..112）的地方。
    await tester.drag(find.byType(PetSprite), const Offset(250, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    final sprite = tester.getRect(find.byType(PetSprite));
    final capsule = tester.getRect(find.byKey(const ValueKey('capsule')));
    expect(sprite.left, greaterThan(capsule.right));
    expect(sprite.left, lessThanOrEqualTo(travel + 1));
  });

  testWidgets('胶囊不在时站回输入框', (tester) async {
    final registry = PetPerchRegistry();
    await tester.pumpWidget(
      _stage(
        registry: registry,
        pack: pack,
        prefs: const PetPrefs(loaded: true),
        withCapsule: false,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    final composer = tester.getRect(find.byKey(const ValueKey('composer')));
    final sprite = tester.getRect(find.byType(PetSprite));
    final belowFeet = (pack.canvas.height - pack.baseline) * scale;
    expect(sprite.bottom - belowFeet, closeTo(composer.top + 1, 2));
  });
}
