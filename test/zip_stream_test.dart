import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:deeplink/data/zip_stream.dart';
import 'package:flutter_test/flutter_test.dart';

import 'zip_builder.dart';

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('deeplink-zip-');
  });

  tearDown(() {
    temp.deleteSync(recursive: true);
  });

  Future<File> write(
    Map<String, List<int>> entries, {
    bool deflate = false,
    String name = 'a.zip',
  }) async {
    final file = File('${temp.path}/$name');
    file.writeAsBytesSync(buildZip(entries, deflate: deflate));
    return file;
  }

  test('按条目读出内容（STORE）', () async {
    final file = await write({
      'manifest.json': utf8.encode('{"export_format_version":3}'),
      'chat_sessions/s1.json': utf8.encode('{"id":"s1"}'),
      'chat_sessions/s1_files/img-1_a.png': List<int>.filled(5000, 7),
      'chat_sessions/s1_files/readme.txt': utf8.encode('hi'),
    });
    final reader = await ZipStreamReader.open(file);
    addTearDown(reader.close);

    expect(reader.entries.map((entry) => entry.name), [
      'manifest.json',
      'chat_sessions/s1.json',
      'chat_sessions/s1_files/img-1_a.png',
      'chat_sessions/s1_files/readme.txt',
    ]);
    expect(reader.size, file.lengthSync());

    final manifest = await reader.readAll(reader.entries.first);
    expect(jsonDecode(utf8.decode(manifest)), {'export_format_version': 3});

    // 大一点的那个条目分块读出来，字节必须一模一样。
    final image = reader.entries[2];
    final builder = BytesBuilder();
    await for (final chunk in reader.read(image)) {
      builder.add(chunk);
    }
    expect(builder.length, 5000);
    expect(builder.takeBytes().every((byte) => byte == 7), isTrue);
  });

  test('deflate 条目也能流式解开', () async {
    final payload = utf8.encode('x' * 20000);
    final file = await write({'chat_sessions/s1.json': payload}, deflate: true);
    final reader = await ZipStreamReader.open(file);
    addTearDown(reader.close);
    final data = await reader.readAll(reader.entries.single);
    expect(data, payload);
  });

  test('readAll 有上限，超了明确报错', () async {
    final file = await write({'big.json': List<int>.filled(4096, 1)});
    final reader = await ZipStreamReader.open(file);
    addTearDown(reader.close);
    await expectLater(
      reader.readAll(reader.entries.single, maxBytes: 1024),
      throwsA(isA<ZipStreamException>()),
    );
  });

  test('ZIP64 明确拒绝，不猜', () async {
    final file = await write({'a.txt': utf8.encode('x')});
    final bytes = Uint8List.fromList(file.readAsBytesSync());
    // 把 EOCD 的条目数改成 0xFFFF（ZIP64 的标记）。
    final eocd = bytes.length - 22;
    ByteData.sublistView(bytes).setUint16(eocd + 10, 0xffff, Endian.little);
    file.writeAsBytesSync(bytes);
    await expectLater(
      ZipStreamReader.open(file),
      throwsA(
        isA<ZipStreamException>().having(
          (error) => error.message,
          'message',
          contains('ZIP64'),
        ),
      ),
    );
  });

  test('不是 zip 就报错', () async {
    final file = File('${temp.path}/plain.zip')..writeAsStringSync('hello');
    await expectLater(
      ZipStreamReader.open(file),
      throwsA(isA<ZipStreamException>()),
    );
  });

  test('不支持的压缩方式报错，不静默出空数据', () async {
    final file = await write({'a.txt': utf8.encode('x')});
    final bytes = Uint8List.fromList(file.readAsBytesSync());
    // 中央目录里的 method 改成 12（bzip2）。
    final data = ByteData.sublistView(bytes);
    final central = bytes.length - 22 - 46 - 'a.txt'.length;
    data.setUint16(central + 10, 12, Endian.little);
    file.writeAsBytesSync(bytes);

    final reader = await ZipStreamReader.open(file);
    addTearDown(reader.close);
    await expectLater(
      reader.read(reader.entries.single).toList(),
      throwsA(
        isA<ZipStreamException>().having(
          (error) => error.message,
          'message',
          contains('压缩方式'),
        ),
      ),
    );
  });
}
