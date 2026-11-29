import 'dart:convert';
import 'dart:io';

import 'package:deeplink/data/session_store.dart';
import 'package:deeplink/features/chat/chat_models.dart';
import 'package:deeplink/features/chat/import/deepseek_archive.dart';
import 'package:deeplink/features/chat/import/deepseek_import.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'zip_builder.dart';

Map<String, Object?> _fragment(
  String type, [
  Map<String, Object?> rest = const {},
]) => {'type': type, ...rest};

Map<String, Object?> _message({
  required int id,
  required int? parent,
  required String role,
  String status = 'FINISHED',
  bool search = false,
  List<Map<String, Object?>> fragments = const [],
}) => {
  'id': id,
  'parent_id': parent,
  'role': role,
  'status': status,
  'thinking_enabled': false,
  'search_enabled': search,
  'accumulated_token_usage': 0,
  'inserted_at': '2026-11-20T02:00:00.000Z',
  'fragments': fragments,
};

/// 官方导出的结构：manifest + 会话 JSON + 索引 + 图片。
Map<String, List<int>> _archive({int version = 3}) => {
  'manifest.json': utf8.encode(jsonEncode({'export_format_version': version})),
  'chat_sessions/s1.json': utf8.encode(
    jsonEncode({
      'id': 's1',
      'title': '文件里的标题',
      'pinned': false,
      'current_message_id': 5,
      'inserted_at': '2026-11-20T02:00:00.000Z',
      'updated_at': '2026-11-21T03:04:05.006Z',
      'messages': [
        _message(
          id: 1,
          parent: null,
          role: 'USER',
          fragments: [
            _fragment('REQUEST', {'content': '第一个问题'}),
          ],
        ),
        // 被换掉的那条分支：current 不在它上面，导入时不该出现。
        _message(
          id: 2,
          parent: 1,
          role: 'ASSISTANT',
          fragments: [
            _fragment('RESPONSE', {'content': '旧回答'}),
          ],
        ),
        _message(
          id: 3,
          parent: 1,
          role: 'ASSISTANT',
          fragments: [
            _fragment('THINK', {'content': '先想一想', 'elapsed_secs': 3}),
            _fragment('RESPONSE', {'content': '新回答'}),
          ],
        ),
        _message(
          id: 4,
          parent: 3,
          role: 'USER',
          search: true,
          fragments: [
            _fragment('REQUEST', {'content': '看看这张图'}),
            _fragment('FILE', {
              'files': [
                {
                  'id': 'img-1',
                  'file_name': 'photo.png',
                  'file_size': 4,
                  'token_usage': null,
                  'inserted_at': '2026-11-20T02:01:00.000Z',
                  'export_path': 'chat_sessions/s1_files/img-1_photo.png',
                  'is_image': true,
                  'width': 1,
                  'height': 1,
                },
                {
                  'id': 'doc-1',
                  'file_name': 'report.pdf',
                  'file_size': 999,
                  'token_usage': null,
                  'inserted_at': '2026-11-20T02:01:00.000Z',
                  'export_path': null,
                  'is_image': false,
                  'width': null,
                  'height': null,
                },
              ],
            }),
          ],
        ),
        _message(
          id: 5,
          parent: 4,
          role: 'ASSISTANT',
          fragments: [
            _fragment('RESPONSE', {'content': '看到了，是个方块'}),
          ],
        ),
      ],
    }),
  ),
  'chat_session_index.json': utf8.encode(
    jsonEncode([
      {
        'id': 's1',
        'title': '索引里的标题',
        'pinned': false,
        'message_count': 5,
        'inserted_at': '2026-11-20T02:00:00.000Z',
        'updated_at': '2026-11-21T03:04:05.006Z',
      },
    ]),
  ),
  'user.json': utf8.encode('{"name":"someone"}'),
  'chat_sessions/s1_files/img-1_photo.png': [1, 2, 3, 4],
};

void main() {
  late Directory temp;
  late SessionStore store;
  late Directory images;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('deeplink-import-');
    images = Directory('${temp.path}/images')..createSync(recursive: true);
    store = SessionStore(executor: NativeDatabase.memory());
  });

  tearDown(() async {
    await store.close();
    temp.deleteSync(recursive: true);
  });

  Future<File> writeArchive(
    Map<String, List<int>> entries, {
    bool deflate = false,
  }) async {
    final file = File('${temp.path}/deepseek_data-2026-11-21.zip')
      ..writeAsBytesSync(buildZip(entries, deflate: deflate));
    return file;
  }

  test('导入一个官方导出包：会话、分支、思考、图片都对', () async {
    final file = await writeArchive(_archive());
    final progress = <double>[];
    final importer = DeepSeekImporter(
      store: store,
      imagesRoot: () async => images,
    );
    final report = await importer.run(
      file,
      onProgress: (value) => progress.add(value.fraction),
    );

    expect(report.sessions, 1);
    expect(report.images, 1);
    expect(report.skippedFiles, 1, reason: '非图片附件只有元数据，跳过');
    expect(report.replaced, 0);
    // 进度是单调的，最后停在 1。
    for (var i = 1; i < progress.length; i++) {
      expect(progress[i], greaterThanOrEqualTo(progress[i - 1]));
    }
    expect(progress.last, 1);

    final sessions = await store.readSessions();
    expect(sessions, hasLength(1));
    final chat = sessions.single;
    expect(chat.id, 's1');
    expect(chat.title, '索引里的标题');
    expect(chat.updatedAt.toUtc(), DateTime.utc(2026, 11, 21, 3, 4, 5, 6));
    expect(chat.searchEnabled, isTrue, reason: '最后一条提问开了联网');

    final messages = chat.messages;
    expect(messages.map((m) => m.role), [
      MessageRole.user,
      MessageRole.assistant,
      MessageRole.user,
      MessageRole.assistant,
    ]);
    // 只走 current_message_id 那条分支：id=2 的旧回答不该出现。
    expect(messages.any((m) => m.text == '旧回答'), isFalse);
    expect(messages[1].text, '新回答');
    expect(messages[1].reasoning, '先想一想');
    expect(messages[3].text, '看到了，是个方块');
    expect(messages[3].status, ReplyStatus.complete);

    // 图片落到了磁盘上，并且记在消息里（重新读库也还在）。
    expect(messages[2].images, hasLength(1));
    final saved = File(messages[2].images.single);
    expect(saved.existsSync(), isTrue);
    expect(saved.readAsBytesSync(), [1, 2, 3, 4]);
    final reloaded = ChatMessage.fromJson(
      jsonDecode(jsonEncode(chat.messages[2].toJson())) as Map<String, dynamic>,
    );
    expect(reloaded.images, messages[2].images);
  });

  test('deflate 的包一样能导', () async {
    final file = await writeArchive(_archive(), deflate: true);
    final report = await DeepSeekImporter(
      store: store,
      imagesRoot: () async => images,
    ).run(file, onProgress: (_) {});

    expect(report.sessions, 1);
    expect((await store.readSessions()).single.messages, hasLength(4));
  });

  test('状态映射：INCOMPLETE→已停止，模板回复→失败', () async {
    final entries = _archive();
    entries['chat_sessions/s1.json'] = utf8.encode(
      jsonEncode({
        'id': 's1',
        'title': null,
        'current_message_id': 4,
        'inserted_at': '2026-11-20T02:00:00.000Z',
        'updated_at': '2026-11-20T02:00:00.000Z',
        'messages': [
          _message(
            id: 1,
            parent: null,
            role: 'USER',
            fragments: [
              _fragment('REQUEST', {'content': '断掉的那次'}),
            ],
          ),
          _message(
            id: 2,
            parent: 1,
            role: 'ASSISTANT',
            status: 'INCOMPLETE',
            fragments: [
              _fragment('RESPONSE', {'content': '说着说着没了'}),
            ],
          ),
          _message(
            id: 3,
            parent: 1,
            role: 'USER',
            fragments: [
              _fragment('REQUEST', {'content': '被限流那次'}),
            ],
          ),
          _message(
            id: 4,
            parent: 3,
            role: 'ASSISTANT',
            status: 'FAILED',
            fragments: [
              _fragment('TEMPLATE_RESPONSE', {'content': '服务繁忙，请稍后再试'}),
            ],
          ),
        ],
      }),
    );
    entries.remove('chat_session_index.json');
    final file = await writeArchive(entries);
    await DeepSeekImporter(
      store: store,
      imagesRoot: () async => images,
    ).run(file, onProgress: (_) {});

    final messages = (await store.readSessions()).single.messages;
    // current_message_id=4 的分支是 1 → 3 → 4 三条（id=2 在另一条分支上）。
    expect(messages, hasLength(3));
    expect(messages[0].text, '断掉的那次');
    expect(messages[1].text, '被限流那次');
    expect(messages[2].status, ReplyStatus.failed);
    expect(messages[2].text, '服务繁忙，请稍后再试');
    expect(messages[2].error, '服务繁忙，请稍后再试');
    expect(messages[2].images, isEmpty);
  });

  test('版本不对 / 不是导出包：明确拒绝', () async {
    final wrongVersion = await writeArchive(_archive(version: 2));
    await expectLater(
      DeepSeekImporter(
        store: store,
        imagesRoot: () async => images,
      ).run(wrongVersion, onProgress: (_) {}),
      throwsA(
        isA<DeepSeekArchiveException>().having(
          (error) => error.message,
          'message',
          contains('v2'),
        ),
      ),
    );

    final notAnExport = await writeArchive({'hello.txt': utf8.encode('hi')});
    await expectLater(
      DeepSeekImporter(
        store: store,
        imagesRoot: () async => images,
      ).run(notAnExport, onProgress: (_) {}),
      throwsA(
        isA<DeepSeekArchiveException>().having(
          (error) => error.message,
          'message',
          contains('manifest.json'),
        ),
      ),
    );
    expect(await store.readSessions(), isEmpty);
  });

  test('取消：抛 ImportCancelled，不写会话、清掉半截图片', () async {
    final file = await writeArchive(_archive());
    var calls = 0;
    await expectLater(
      DeepSeekImporter(
        store: store,
        imagesRoot: () async => images,
      ).run(file, onProgress: (_) => calls++, cancelled: () => calls > 1),
      throwsA(isA<ImportCancelled>()),
    );
    expect(await store.readSessions(), isEmpty);
    expect(images.listSync(), isEmpty);
  });

  test('再导一次同一个包：覆盖同名会话，不叠两份', () async {
    final file = await writeArchive(_archive());
    final importer = DeepSeekImporter(
      store: store,
      imagesRoot: () async => images,
    );
    await importer.run(file, onProgress: (_) {});
    final second = await importer.run(file, onProgress: (_) {});
    expect(second.replaced, 1);
    expect(await store.readSessions(), hasLength(1));
  });
}
