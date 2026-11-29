import 'dart:convert';

import 'package:deeplink/features/pets/pet_pack.dart';
import 'package:deeplink/features/pets/pet_perch.dart';
import 'package:deeplink/features/pets/pet_stage.dart';
import 'package:deeplink/features/pets/pet_prefs.dart';
import 'package:deeplink/features/pets/pet_sprite.dart';
import 'package:deeplink/features/pets/pet_state.dart';
import 'package:deeplink/features/pets/pet_library.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'zip_builder.dart';

/// 不走安全存储：测试里直接给一份默认设置。
class _TestPrefs extends PetPrefsNotifier {
  @override
  Future<PetPrefs> build() async => const PetPrefs(loaded: true);
}

/// 一块假胶囊 + 假输入框，量宠物站在哪儿。
Widget _stage({
  required PetPerchRegistry registry,
  required PetPack pack,
  PetMood mood = PetMood.idle,
}) {
  return ProviderScope(
    overrides: [
      currentPetPackProvider.overrideWith((ref) async => pack),
      petPrefsProvider.overrideWith(_TestPrefs.new),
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
                    PetPerch(
                      kind: PetPerchKind.capsule,
                      child: Container(
                        key: const ValueKey('capsule'),
                        height: 30,
                        margin: const EdgeInsets.symmetric(horizontal: 12),
                        color: const Color(0xFFE3E3EC),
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

  testWidgets('宠物站在输入框上方胶囊的顶边上', (tester) async {
    final registry = PetPerchRegistry();
    await tester.pumpWidget(_stage(registry: registry, pack: pack));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    final capsule = tester.getRect(find.byKey(const ValueKey('capsule')));
    final sprite = tester.getRect(find.byType(PetSprite));
    // 脚踩在胶囊顶边上（画布的 baseline 在身体下面一点，允许几个像素的余量）。
    expect(sprite.bottom, closeTo(capsule.top + 1, 2));
    // 默认站位：胶囊从左往右四分之一处。
    expect(sprite.center.dx, closeTo(capsule.left + capsule.width * 0.25, 6));
    // 没有站到输入框上。
    expect(sprite.bottom, lessThan(capsule.bottom));
  });

  testWidgets('胶囊收起来时宠物站回输入框', (tester) async {
    final registry = PetPerchRegistry();
    // 只把输入框当落点：胶囊那一行不在树里。
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentPetPackProvider.overrideWith((ref) async => pack),
          petPrefsProvider.overrideWith(_TestPrefs.new),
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
                    const Positioned.fill(child: PetStage(mood: PetMood.idle)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    final composer = tester.getRect(find.byKey(const ValueKey('composer')));
    final sprite = tester.getRect(find.byType(PetSprite));
    expect(sprite.bottom, closeTo(composer.top + 1, 2));
  });
}
