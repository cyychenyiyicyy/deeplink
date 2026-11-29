import 'dart:convert';
import 'dart:typed_data';

import 'package:deeplink/data/zip_archive.dart';
import 'package:flutter_test/flutter_test.dart';

import 'zip_builder.dart';

void main() {
  test('读取 stored 条目，名字与字节都对得上', () {
    final bytes = buildZip({
      'pack.json': utf8.encode('{"name":"小猫"}'),
      'idle.png': [1, 2, 3, 4],
    });
    final archive = ZipArchive.read(bytes);
    expect(archive.names, containsAll(['pack.json', 'idle.png']));
    expect(utf8.decode(archive['pack.json']!), '{"name":"小猫"}');
    expect(archive['idle.png'], [1, 2, 3, 4]);
  });

  test('读取 deflate 条目', () {
    final payload = utf8.encode('x' * 2000);
    final bytes = buildZip({'pack.json': payload}, deflate: true);
    final archive = ZipArchive.read(bytes);
    expect(archive['pack.json'], payload);
  });

  test('顶层 pack.json 可以在一层文件夹里', () {
    final archive = ZipArchive.read(
      buildZip({
        'my-pet/pack.json': utf8.encode('{}'),
        'my-pet/idle.png': [0],
      }),
    );
    expect(archive.findTopLevel('pack.json'), 'my-pet/pack.json');
  });

  test('两份 pack.json 时按格式问题处理', () {
    final archive = ZipArchive.read(
      buildZip({
        'a/pack.json': utf8.encode('{}'),
        'b/pack.json': utf8.encode('{}'),
      }),
    );
    expect(
      () => archive.findTopLevel('pack.json'),
      throwsA(isA<ZipFormatException>()),
    );
  });

  test('不是 zip 就报错，不猜', () {
    expect(
      () =>
          ZipArchive.read(Uint8List.fromList(utf8.encode('not a zip at all'))),
      throwsA(isA<ZipFormatException>()),
    );
  });

  test('越界的偏移不会读到别处去', () {
    final broken = Uint8List.fromList(
      buildZip({'pack.json': utf8.encode('{}')}),
    );
    // 把 EOCD 里的中央目录偏移改到文件外。
    ByteData.sublistView(broken)
        .setUint32(broken.length - 22 + 16, 0x7fffff, Endian.little);
    expect(() => ZipArchive.read(broken), throwsA(isA<ZipFormatException>()));
  });

  test('表名不许带路径', () {
    expect(ZipArchive.isSafeName('idle.png'), isTrue);
    expect(ZipArchive.isSafeName('../idle.png'), isFalse);
    expect(ZipArchive.isSafeName('/etc/passwd'), isFalse);
    expect(ZipArchive.isSafeName(r'sub\idle.png'), isFalse);
  });
}
