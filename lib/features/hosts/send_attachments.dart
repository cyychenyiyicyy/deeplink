import 'dart:convert';

import '../../platform/media_picker.dart';
import 'dsh_client.dart';

/// 把待发的附件变成 `session/prompt` 的 content 块。
///
/// 协议（与 dsh-Go 的 `dsh_client.prompt` 一致）：
/// * 图片内联：`{type: image, mediaType, data(base64), name}`；
/// * 文件先 `fileUploads/upload` 换成回执，再用 `{type: file, receiptId}` 引用。
///
/// [imagesAsFiles] 是「模型读不了图」时的退路：图片也走上传，当文件交给主机的
/// 工具去打开。
///
/// 传不上去就抛 [DshException]——宁可让用户看见「附件没上去」，也不要把附件
/// 悄悄丢掉。
Future<List<Map<String, Object?>>> attachmentBlocks(
  DshHostConnection connection,
  DshSession session, {
  required List<PickedMedia> images,
  required List<PickedMedia> files,
  bool imagesAsFiles = false,
}) async {
  final blocks = <Map<String, Object?>>[];
  for (final image in images) {
    try {
      final bytes = await image.file.readAsBytes();
      if (imagesAsFiles) {
        final receipt = await connection.uploadFile(
          session,
          bytes: bytes,
          name: image.name,
        );
        blocks.add({'type': 'file', 'receiptId': receipt});
      } else {
        blocks.add({
          'type': 'image',
          'mediaType': image.mime,
          'data': base64Encode(bytes),
          if (image.name.isNotEmpty) 'name': image.name,
        });
      }
    } catch (error) {
      throw DshException(
        '图片「${image.name}」没有传上去，消息先没发。'
        '${error is DshException ? error.message : ''}',
      );
    }
  }
  for (final file in files) {
    try {
      final receipt = await connection.uploadFile(
        session,
        bytes: await file.file.readAsBytes(),
        name: file.name,
      );
      blocks.add({'type': 'file', 'receiptId': receipt});
    } catch (error) {
      throw DshException(
        '文件「${file.name}」没有传上去，消息先没发。'
        '${error is DshException ? error.message : ''}',
      );
    }
  }
  return blocks;
}

/// 主机的「这个模型读不了图片」错误。
bool imagesRefused(Object error) {
  if (error is! DshException) return false;
  final text = '${error.code ?? ''} ${error.message}'.toUpperCase();
  return text.contains('MODEL_DOES_NOT_SUPPORT_IMAGES') ||
      (text.contains('IMAGE') && text.contains('SUPPORT'));
}

/// 发一条消息：没有会话就先建，再把附件落地上传，最后 `session/prompt`。
///
/// 新对话和已有会话走的是同一条路——之前的毛病就是新对话那条把附件丢了。
/// [created] 告诉调用方这次是不是新建了会话（要通知宿主）。
Future<({DshSession session, bool created, bool imagesAsFiles})>
sendPromptWithAttachments({
  required DshHostConnection connection,
  required DshSession? session,
  required Future<DshSession> Function() create,
  required String text,
  required List<PickedMedia> images,
  required List<PickedMedia> files,
  String mode = 'queue',
}) async {
  var current = session;
  final created = current == null;
  current ??= await create();

  final blocks = await attachmentBlocks(
    connection,
    current,
    images: images,
    files: files,
  );
  var asFiles = false;
  try {
    await connection.prompt(current, text, mode: mode, blocks: blocks);
  } on DshException catch (error) {
    final hasImages = blocks.any((block) => block['type'] == 'image');
    if (!hasImages || !imagesRefused(error)) rethrow;
    // 模型读不了图：只把图片补传成文件，文件块沿用刚才的回执，再发一次。
    final uploadedImages = await attachmentBlocks(
      connection,
      current,
      images: images,
      files: const [],
      imagesAsFiles: true,
    );
    final fallback = [
      ...uploadedImages,
      ...blocks.where((block) => block['type'] == 'file'),
    ];
    await connection.prompt(current, text, mode: mode, blocks: fallback);
    asFiles = true;
  }
  return (session: current, created: created, imagesAsFiles: asFiles);
}
