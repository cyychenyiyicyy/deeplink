import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:deeplink/features/pets/pet_library.dart';
import 'package:deeplink/features/pets/pet_pack.dart';
import 'package:deeplink/features/pets/pet_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'zip_builder.dart';

/// 一张 PNG 头就够：install 只检查文件在不在，不解码。
final _png = Uint8List.fromList([
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, // PNG 签名
]);

Future<Directory> _tempRoot() async =>
    Directory.systemTemp.createTemp('deeplink-pets-');

File _zipFile(
  Directory dir,
  Map<String, List<int>> entries, {
  bool deflate = false,
}) {
  final file = File('${dir.path}/pet.zip');
  file.writeAsBytesSync(buildZip(entries, deflate: deflate));
  return file;
}

void main() {
  test('导入一个宠物包，列出来、读得回、能删掉', () async {
    final root = await _tempRoot();
    final work = await Directory.systemTemp.createTemp('deeplink-import-');
    addTearDown(() async {
      await root.delete(recursive: true);
      await work.delete(recursive: true);
    });
    final library = PetLibrary(() async => root);
    final zip = _zipFile(work, {
      'pack.json': utf8.encode(jsonEncode(petPackJson())),
      'idle.png': _png,
    });

    final result = await library.install(zip);
    expect(result.id, 'user-test-pet');
    expect(result.replaced, isFalse);

    final listed = await library.list();
    expect(listed.map((pack) => pack.id), ['user-test-pet']);
    expect(listed.single.name, '测试宠物');
    // 表在磁盘上，读得出来。
    expect(File('${root.path}/user-test-pet/idle.png').existsSync(), isTrue);
    final reloaded = await library.load('user-test-pet');
    expect(reloaded.animations['idle']!.frames, hasLength(2));

    // 同一个包再装一次：换掉旧的，不叠两份。
    final again = await library.install(zip);
    expect(again.replaced, isTrue);
    expect(await library.list(), hasLength(1));

    await library.remove('user-test-pet');
    expect(await library.list(), isEmpty);
  });

  test('deflate 的包也能导入', () async {
    final root = await _tempRoot();
    final work = await Directory.systemTemp.createTemp('deeplink-import-');
    addTearDown(() async {
      await root.delete(recursive: true);
      await work.delete(recursive: true);
    });
    final zip = _zipFile(work, {
      'pack.json': utf8.encode(jsonEncode(petPackJson(id: 'zip-pet'))),
      'idle.png': List<int>.filled(512, 7),
    }, deflate: true);
    final library = PetLibrary(() async => root);
    final result = await library.install(zip);
    expect(result.id, 'user-zip-pet');
    expect((await library.load(result.id)).animations, contains('idle'));
  });

  test('缺表、没有 pack.json、不是 zip 都明确报错', () async {
    final root = await _tempRoot();
    final work = await Directory.systemTemp.createTemp('deeplink-import-');
    addTearDown(() async {
      await root.delete(recursive: true);
      await work.delete(recursive: true);
    });
    final library = PetLibrary(() async => root);

    final noManifest = _zipFile(work, {'idle.png': _png});
    await expectLater(
      library.install(noManifest),
      throwsA(
        isA<PetImportException>().having(
          (error) => error.message,
          'message',
          contains('pack.json'),
        ),
      ),
    );

    final noSheet = _zipFile(work, {
      'pack.json': utf8.encode(jsonEncode(petPackJson())),
    });
    await expectLater(
      library.install(noSheet),
      throwsA(
        isA<PetImportException>().having(
          (error) => error.message,
          'message',
          contains('idle.png'),
        ),
      ),
    );

    final notZip = File('${work.path}/plain.zip')..writeAsStringSync('hello');
    await expectLater(
      library.install(notZip),
      throwsA(
        isA<PetImportException>().having(
          (error) => error.message,
          'message',
          contains('zip'),
        ),
      ),
    );
    expect(await library.list(), isEmpty);
  });

  test('本地 id：合法包 id 直接沿用，中文 id 做成 slug + 短哈希', () {
    expect(userPetIdFor('my-cat'), 'user-my-cat');
    expect(userPetIdFor('user-my-cat'), 'user-my-cat');
    final chinese = userPetIdFor('小猫');
    expect(chinese, startsWith('user-pet-'));
    expect(chinese, isNot(userPetIdFor('小狗')));
    expect(isUserPet(chinese), isTrue);
    expect(isUserPet('indigo-whale'), isFalse);
  });

  test('内置宠物包都在，字段自洽', () async {
    for (final id in builtInPets) {
      // 用文件读，不走 rootBundle：这条测试只验格式与素材，不需要 binding。
      final raw = File('assets/pets/$id/pack.json').readAsStringSync();
      final pack = PetPack.parse(
        jsonDecode(raw) as Map<String, Object?>,
        assetDir: PetPack.assetFolder(id),
      );
      expect(pack.id, id, reason: id);
      for (final mood in PetMood.values) {
        expect(pack.hasState(mood.name), isTrue, reason: '$id 缺 ${mood.name}');
      }
      // 每张表真装得下它声明的格子：按 PNG 头里的宽高核对。
      for (final anim in pack.animations.values) {
        final file = File('assets/pets/$id/${anim.sheet}');
        expect(file.existsSync(), isTrue, reason: '${anim.sheet} 不在');
        final data = ByteData.sublistView(file.readAsBytesSync());
        final width = data.getUint32(16);
        final height = data.getUint32(20);
        final rows = (anim.frames.length / anim.cols).ceil();
        expect(
          width,
          greaterThanOrEqualTo(anim.cols * anim.frameWidth),
          reason: '$id/${anim.sheet} 宽度不够',
        );
        expect(
          height,
          greaterThanOrEqualTo(rows * anim.frameHeight),
          reason: '$id/${anim.sheet} 高度不够',
        );
      }
    }
  });
}
