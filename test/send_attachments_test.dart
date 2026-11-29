import 'dart:io';

import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:deeplink/features/hosts/send_attachments.dart';
import 'package:deeplink/platform/media_picker.dart';
import 'package:flutter_test/flutter_test.dart';

class _Recorder {
  final calls = <({String endpoint, Map<String, Object?> args})>[];

  Iterable<Map<String, Object?>> of(String endpoint) => [
    for (final call in calls)
      if (call.endpoint == endpoint) call.args,
  ];

  List<Map<String, Object?>> get prompts => [
    for (final args in of('session/prompt'))
      (args['request'] as Map).cast<String, Object?>(),
  ];

  List<Map<String, Object?>> get content {
    final request = prompts.last;
    return [
      for (final block in (request['content'] as List).cast<Map>())
        block.cast<String, Object?>(),
    ];
  }

  List<String> get endpoints => [for (final call in calls) call.endpoint];
}

DshHostConnection _connection(
  _Recorder recorder, {
  bool refuseImages = false,
  bool failUpload = false,
}) {
  var prompted = 0;
  return DshHostConnection(
    origin: Uri.https('example.test'),
    transport: '示例主机',
    call: (endpoint, args) async {
      recorder.calls.add((endpoint: endpoint, args: args));
      switch (endpoint) {
        case 'fileUploads/upload':
          if (failUpload) {
            throw const DshException('主机不收这个文件。', code: 'upload-failed');
          }
          return {
            'receiptId': 'receipt-${recorder.of('fileUploads/upload').length}',
          };
        case 'session/prompt':
          prompted++;
          if (refuseImages) {
            final content = [
              for (final block
                  in ((args['request'] as Map)['content'] as List).cast<Map>())
                block,
            ];
            if (content.any((block) => block['type'] == 'image') &&
                prompted == 1) {
              throw const DshException(
                '模型不支持图片输入。',
                code: 'MODEL_DOES_NOT_SUPPORT_IMAGES',
              );
            }
          }
          return {'requestId': 'r1'};
        default:
          return null;
      }
    },
    watch: (endpoint, args) async* {},
    close: () async {},
  );
}

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('deeplink-send-');
  });

  tearDown(() {
    temp.deleteSync(recursive: true);
  });

  PickedMedia makeImage() {
    final file = File('${temp.path}/photo.jpg')
      ..writeAsBytesSync(List<int>.filled(16, 1));
    return PickedMedia(
      path: file.path,
      name: 'photo.jpg',
      mime: 'image/jpeg',
      bytes: 16,
    );
  }

  PickedMedia makePdf() {
    final file = File('${temp.path}/report.pdf')
      ..writeAsBytesSync(List<int>.filled(8, 2));
    return PickedMedia(
      path: file.path,
      name: 'report.pdf',
      mime: 'application/pdf',
      bytes: 8,
    );
  }

  test('新对话：先建会话，图片和文件跟消息一起发出去', () async {
    final recorder = _Recorder();
    final connection = _connection(recorder);
    var created = 0;

    final result = await sendPromptWithAttachments(
      connection: connection,
      session: null,
      create: () async {
        created++;
        return const DshSession(id: 'new-1', title: '新对话');
      },
      text: '看看这个',
      images: [makeImage()],
      files: [makePdf()],
    );

    expect(created, 1);
    expect(result.created, isTrue);
    expect(result.session.id, 'new-1');
    // 文件先上传换回执，再带着块发 prompt。
    expect(recorder.endpoints, ['fileUploads/upload', 'session/prompt']);
    final blocks = recorder.content;
    expect(blocks.first, {'type': 'text', 'text': '看看这个'});
    expect(blocks.where((block) => block['type'] == 'image'), hasLength(1));
    expect(
      blocks.firstWhere((b) => b['type'] == 'image')['mediaType'],
      'image/jpeg',
    );
    final files = blocks.where((block) => block['type'] == 'file').toList();
    expect(files, hasLength(1));
    expect(files.single['receiptId'], 'receipt-1');
  });

  test('已有会话：不重复建会话，附件照样发', () async {
    final recorder = _Recorder();
    var created = 0;

    final result = await sendPromptWithAttachments(
      connection: _connection(recorder),
      session: const DshSession(id: 's1', title: '已有'),
      create: () async {
        created++;
        return const DshSession(id: 'never', title: 'never');
      },
      text: '补充一张图',
      images: [makeImage()],
      files: const [],
    );

    expect(created, 0);
    expect(result.created, isFalse);
    expect(recorder.of('fileUploads/upload'), isEmpty);
    expect(recorder.content.where((b) => b['type'] == 'image'), hasLength(1));
  });

  test('文件传不上去：不发 prompt，抛清楚的错', () async {
    final recorder = _Recorder();
    await expectLater(
      sendPromptWithAttachments(
        connection: _connection(recorder, failUpload: true),
        session: const DshSession(id: 's1', title: '已有'),
        create: () async => const DshSession(id: 'x', title: 'x'),
        text: '带个文件',
        images: const [],
        files: [makePdf()],
      ),
      throwsA(
        isA<DshException>().having(
          (error) => error.message,
          'message',
          contains('report.pdf'),
        ),
      ),
    );
    expect(recorder.of('session/prompt'), isEmpty);
  });

  test('模型读不了图片：图片改成文件重发一次，消息不丢', () async {
    final recorder = _Recorder();
    final result = await sendPromptWithAttachments(
      connection: _connection(recorder, refuseImages: true),
      session: const DshSession(id: 's1', title: '已有'),
      create: () async => const DshSession(id: 'x', title: 'x'),
      text: '看图',
      images: [makeImage()],
      files: [makePdf()],
    );

    expect(result.imagesAsFiles, isTrue);
    expect(recorder.prompts, hasLength(2));
    // 第二次全是文件块：图片也被传成了文件。
    final blocks = recorder.content;
    expect(blocks.where((block) => block['type'] == 'image'), isEmpty);
    expect(blocks.where((block) => block['type'] == 'file'), hasLength(2));
    expect(recorder.of('fileUploads/upload'), hasLength(2));
  });
}
