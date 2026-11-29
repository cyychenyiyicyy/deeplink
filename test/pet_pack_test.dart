import 'package:deeplink/features/pets/pet_pack.dart';
import 'package:deeplink/features/pets/pet_state.dart';
import 'package:flutter/painting.dart' show Rect, Size;
import 'package:flutter_test/flutter_test.dart';

import 'zip_builder.dart';

void main() {
  test('解析一个最小宠物包', () {
    final pack = PetPack.parse(petPackJson());
    expect(pack.id, 'test-pet');
    expect(pack.name, '测试宠物');
    expect(pack.canvas, const Size(16, 16));
    expect(pack.anchorX, 8);
    expect(pack.baseline, 15);
    expect(pack.contentBox, const Rect.fromLTWH(2, 4, 12, 10));
    expect(pack.pixelArt, isTrue);
    final idle = pack.animForIdle;
    expect(idle.frames.map((frame) => frame.index), [0, 1]);
    expect(idle.durationMs, 200);
    // 第 1 格在第 2 列。
    expect(idle.sourceRect(1), const Rect.fromLTWH(16, 0, 16, 16));
  });

  test('没写的状态退回 idle', () {
    final pack = PetPack.parse(petPackJson());
    expect(pack.hasState('thinking'), isFalse);
    expect(pack.animationFor('thinking')!.name, 'idle');
  });

  test('disallowed：schema / canvas / contentBox / idle 缺一个都不加载', () {
    expect(
      () => PetPack.parse(petPackJson(extra: {'schema': 2})),
      throwsFormatException,
    );
    expect(
      () => PetPack.parse(
        petPackJson(
          extra: {
            'canvas': {'w': 0, 'h': 16},
          },
        ),
      ),
      throwsFormatException,
    );
    expect(
      () => PetPack.parse(petPackJson(extra: {'contentBox': null})),
      throwsFormatException,
    );
    expect(
      () => PetPack.parse(
        petPackJson(
          extra: {
            'states': {
              'thinking': ['idle'],
            },
          },
        ),
      ),
      throwsFormatException,
    );
    // 状态指向了不存在的动画。
    expect(
      () => PetPack.parse(
        petPackJson(
          extra: {
            'states': {
              'idle': ['nope'],
            },
          },
        ),
      ),
      throwsFormatException,
    );
  });

  test('像素画按整设备像素放大，非像素画照实缩放', () {
    final pixel = PetPack.parse(petPackJson());
    // 身体 10 美术像素高，想要 30dp：30*2.75/10 = 8.25 → 取 8 个设备像素。
    expect(pixel.scaleFor(30, 2.75), closeTo(8 / 2.75, 1e-9));
    final soft = PetPack.parse(
      petPackJson(extra: {'pixelArt': false, 'scale': 2}),
    );
    expect(soft.scaleFor(30, 2.75), closeTo(3.0, 1e-9));
  });

  test('大小：预设、自定义范围与取整', () {
    expect(PetSize.fromName('large'), PetSize.large);
    expect(PetSize.fromName('不认识'), PetSize.standard);
    expect(PetSize.custom.bodyHeight, PetSize.standard.bodyHeight);
    // 自定义按标准的 5% 取整，并且夹在 50%–300% 里。
    expect(snapCustomHeight(31.2), closeTo(31.5, 1e-9));
    expect(snapCustomHeight(1), PetSize.customMin);
    expect(snapCustomHeight(500), PetSize.customMax);
    expect(customHeightLabel(30), '100%');
    expect(customHeightLabel(45), '150%');
    final prefs = const PetPrefs(size: PetSize.custom, customHeight: 45);
    expect(prefs.bodyHeight, 45);
    expect(prefs.copyWith(size: PetSize.small).bodyHeight, 22);
  });
}
