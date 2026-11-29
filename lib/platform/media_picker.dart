import 'dart:io';

import 'package:flutter/services.dart';

/// 一次选择的结果：已经落在应用私有目录里的一个附件。
///
/// [path] 是绝对路径，指向 `filesDir/attachments/` 下的文件（会被系统清理
/// 缓存时保留，卸载应用才会消失）。[mime] 描述的是**磁盘上这份字节**的类型，
/// 不一定是用户选择的原始类型：图片统一按 JPEG 重新编码，所以 `mime` 恒为
/// `image/jpeg`、扩展名恒为 `.jpg`；文件则原样拷贝，[mime] 与源文件一致。
class PickedMedia {
  const PickedMedia({
    required this.path,
    required this.name,
    required this.mime,
    required this.bytes,
  });

  /// 应用私有目录里的绝对路径。
  final String path;

  /// 原始文件名（没有可用的名字时原生侧造一个 `image_<时间戳>`）。
  ///
  /// 注意它只是「用户看到的名字」：图片被重新编码成 JPEG 之后，磁盘上的文件名
  /// 是 `<uuid>.jpg`，所以按 [mime] 或 [path] 判断类型，不要拿 [name] 的后缀
  /// 去猜类型。
  final String name;

  /// MIME 类型，例如 `image/jpeg`、`application/pdf`。
  final String mime;

  /// 落盘后的字节数（不是选择前的大小）。
  final int bytes;

  /// 磁盘上的文件句柄，方便调用方直接读取（例如做 base64 编码）。
  File get file => File(path);

  @override
  String toString() => 'PickedMedia($name, $mime, $bytes bytes, $path)';
}

/// Deeplink 的选图 / 选文件门面。
///
/// 只依赖 `dart:io` 与 `flutter/services.dart`，不引入任何第三方插件。通道名
/// `app.deeplink/picker`，原生实现见
/// `android/app/src/main/kotlin/app/deeplink/mobile/PickerChannel.kt`。
///
/// 原生侧通过 Storage Access Framework（`ACTION_OPEN_DOCUMENT`）选文件，因此
/// 不需要任何存储权限：
///
/// * [pickImages] 选图片（可多选），解码 → 按 EXIF 摆正 → 长边缩到 `maxEdge`
///   → 压成 JPEG（82 质量，超预算降到 75，再超就继续降采样），落盘后返回。
/// * [pickFiles] 选任意文件（可多选），原样拷贝，不压缩；超过 20 MB 的直接跳过。
///
/// 两个方法都不会抛异常：取消、没有原生实现（iOS / 桌面 / 单元测试）、IO 失败
/// 一律返回空列表，调用方不需要额外包 `try/catch`。
class MediaPicker {
  MediaPicker._();

  static const MethodChannel _channel = OptionalMethodChannel(
    'app.deeplink/picker',
  );

  /// 系统选择器被挂起（Activity 被回收等）时原生的回调永远不来，这里兜个底，
  /// 超时按「没选」处理，避免上层 `await` 卡死。
  static const Duration _timeout = Duration(minutes: 5);

  /// 选图片（可多选），返回落盘并压缩后的列表；取消返回空列表。
  ///
  /// [max] 是返回条数上限。系统选择器本身不支持限制可选数量，所以是「选完之后
  /// 截断到前 [max] 张」。
  /// [maxEdge] 是压缩后长边的像素上限（默认 1600）。
  /// [maxBytes] 是单张图片的字节预算（默认 900 KB），压不到预算内时返回能压到的
  /// 最小结果（不会因此丢图）。
  static Future<List<PickedMedia>> pickImages({
    int max = 6,
    int maxEdge = 1600,
    int maxBytes = 900 * 1024,
  }) {
    return _pick('pickImages', <String, Object?>{
      'max': max,
      'maxEdge': maxEdge,
      'maxBytes': maxBytes,
    });
  }

  /// 选任意文件（可多选），不压缩；取消返回空列表。
  ///
  /// [max] 是返回条数上限（同样只是截断）。单个文件超过 20 MB 的会被跳过，
  /// 不会出现在返回值里。
  static Future<List<PickedMedia>> pickFiles({int max = 6}) {
    return _pick('pickFiles', <String, Object?>{'max': max});
  }

  /// 选一个压缩包（导入历史用），**不设大小上限**。
  ///
  /// 跟 [pickFiles] 的区别：这里把选中的包整份拷进 `filesDir/imports/`，不跳过
  /// 大文件、也不裁剪内容（流式解析要靠完整文件），所以几个 G 的导出包也能进来。
  /// 拷完由调用方负责删掉。取消或失败返回 null。
  static Future<PickedMedia?> pickArchive() async {
    final picked = await _pick('pickArchive', <String, Object?>{'max': 1});
    return picked.isEmpty ? null : picked.first;
  }

  static Future<List<PickedMedia>> _pick(
    String method,
    Map<String, Object?> arguments,
  ) async {
    try {
      final Object? raw = await _channel
          .invokeMethod<Object?>(method, arguments)
          .timeout(_timeout, onTimeout: () => null);
      return _parse(raw);
    } catch (_) {
      // 选择附件永远不能把上层主流程弄崩：任何异常都退化成「没选」。
      return const <PickedMedia>[];
    }
  }

  static List<PickedMedia> _parse(Object? raw) {
    if (raw is! List) return const <PickedMedia>[];
    final List<PickedMedia> picked = <PickedMedia>[];
    for (final Object? entry in raw) {
      if (entry is! Map) continue;
      final Object? path = entry['path'];
      if (path is! String || path.isEmpty) continue;
      final Object? name = entry['name'];
      final Object? mime = entry['mime'];
      final Object? bytes = entry['bytes'];
      picked.add(
        PickedMedia(
          path: path,
          name: name is String && name.isNotEmpty ? name : _nameFromPath(path),
          mime: mime is String && mime.isNotEmpty
              ? mime
              : 'application/octet-stream',
          bytes: bytes is int && bytes > 0 ? bytes : 0,
        ),
      );
    }
    return picked;
  }

  /// 原生侧已经保证有名字，这里只是防御性兜底。
  static String _nameFromPath(String path) {
    final int slash = path.lastIndexOf('/');
    if (slash >= 0 && slash + 1 < path.length) return path.substring(slash + 1);
    return path;
  }
}
