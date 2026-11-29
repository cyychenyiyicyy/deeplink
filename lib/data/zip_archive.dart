import 'dart:io';
import 'dart:typed_data';

/// 一个 ZIP 条目的内容。
class ZipEntry {
  const ZipEntry(this.name, this.bytes);

  /// 条目名，目录分隔符统一成 `/`。
  final String name;

  /// 解压后的字节。
  final Uint8List bytes;
}

/// ZIP 读不动。
class ZipFormatException implements Exception {
  const ZipFormatException(this.reason);

  final String reason;

  @override
  String toString() => 'ZipFormatException($reason)';
}

/// 只读的 ZIP 解析器。
///
/// Deeplink 不引入 `archive` 这类压缩包依赖：宠物包只需要「解出 pack.json 和
/// 它点名的几张 PNG 表」，用 `dart:io` 自带 raw DEFLATE 就够。支持 stored（0）
/// 与 deflate（8）两种方法，ZIP64、加密、分卷一律按格式不支持处理。
///
/// 解析顺序与常见实现一致：从文件尾往前找 EOCD，再按中央目录逐条读，最后用
/// 条目里的本地头偏移取数据。所有偏移都会做边界检查，越界直接抛
/// [ZipFormatException]，不做「尽量读出来」的猜测。
final class ZipArchive {
  static const int _eocdSignature = 0x06054b50;
  static const int _centralSignature = 0x02014b50;
  static const int _localSignature = 0x04034b50;

  static const int _eocdMinSize = 22;

  /// 整包上限，调用方再按自己的预算收紧。
  static const int defaultMaxBytes = 64 * 1024 * 1024;

  /// 条目数上限：宠物包只有 manifest 和几张表。
  static const int defaultMaxEntries = 1024;

  /// 解析整包。条目名重复时后者覆盖前者（与解压顺序一致）。
  static ZipArchive read(Uint8List bytes) {
    if (bytes.length > defaultMaxBytes) {
      throw const ZipFormatException('too-large');
    }
    final eocd = _findEndOfCentralDirectory(bytes);
    final entries = _readEntries(bytes, eocd);
    return ZipArchive._(entries);
  }

  const ZipArchive._(this.entries);

  /// 条目名 → 条目。
  final Map<String, ZipEntry> entries;

  Iterable<String> get names => entries.keys;

  Uint8List? operator [](String name) => entries[name]?.bytes;

  /// 顶层（或唯一一层文件夹里）的 [fileName]：返回条目名，没找到返回 null。
  ///
  /// 手机上的压缩工具习惯把整个文件夹打进去，所以 `pet/pack.json` 与
  /// `pack.json` 都算命中；有两份同名文件时无法判断哪份是本体，按格式问题
  /// 处理。
  String? findTopLevel(String fileName) {
    final hits = [
      for (final name in entries.keys)
        if (name == fileName ||
            _depth(name) == 2 && _baseName(name) == fileName)
          name,
    ];
    if (hits.isEmpty) return null;
    if (hits.length > 1) throw ZipFormatException('ambiguous:$fileName');
    return hits.first;
  }

  static int _depth(String name) =>
      name.split('/').where((p) => p.isNotEmpty).length;

  static String _baseName(String name) {
    final parts = name.split('/').where((p) => p.isNotEmpty).toList();
    return parts.isEmpty ? '' : parts.last;
  }

  /// `/` 与 `\\` 都按分隔符看，`..` 与绝对路径一律不认（防目录穿越）。
  static bool isSafeName(String name) {
    if (name.isEmpty || name.length > 255) return false;
    if (name.startsWith('/') || name.contains('\\')) return false;
    return !name.split('/').any((part) => part == '..' || part == '.');
  }

  static int _findEndOfCentralDirectory(Uint8List bytes) {
    if (bytes.length < _eocdMinSize) {
      throw const ZipFormatException('not-a-zip');
    }
    // 注释最长 65535 字节，EOCD 只可能出现在最后这么多字节里。
    final start = bytes.length - _eocdMinSize - 0xffff;
    var offset = bytes.length - _eocdMinSize;
    while (offset >= (start < 0 ? 0 : start)) {
      if (_u32(bytes, offset) == _eocdSignature) return offset;
      offset--;
    }
    throw const ZipFormatException('not-a-zip');
  }

  static Map<String, ZipEntry> _readEntries(Uint8List bytes, int eocd) {
    final count = _u16(bytes, eocd + 10);
    final directorySize = _u32(bytes, eocd + 12);
    var cursor = _u32(bytes, eocd + 16);
    if (count > defaultMaxEntries) {
      throw const ZipFormatException('too-many-entries');
    }
    if (cursor < 0 || cursor >= bytes.length) {
      throw const ZipFormatException('central-directory');
    }
    final entries = <String, ZipEntry>{};
    final limit = cursor + directorySize;
    for (var i = 0; i < count; i++) {
      if (cursor + 46 > bytes.length || cursor + 46 > limit) {
        throw const ZipFormatException('central-directory-entry');
      }
      if (_u32(bytes, cursor) != _centralSignature) {
        throw const ZipFormatException('central-directory-signature');
      }
      final method = _u16(bytes, cursor + 10);
      final compressedSize = _u32(bytes, cursor + 20);
      final uncompressedSize = _u32(bytes, cursor + 24);
      final nameLength = _u16(bytes, cursor + 28);
      final extraLength = _u16(bytes, cursor + 30);
      final commentLength = _u16(bytes, cursor + 32);
      final localOffset = _u32(bytes, cursor + 42);
      final nameStart = cursor + 46;
      final nameEnd = nameStart + nameLength;
      if (nameEnd > bytes.length) {
        throw const ZipFormatException('central-directory-name');
      }
      final name = String.fromCharCodes(bytes.sublist(nameStart, nameEnd))
          .replaceAll('\\', '/');
      final data = _readData(
        bytes,
        localOffset: localOffset,
        method: method,
        compressedSize: compressedSize,
        uncompressedSize: uncompressedSize,
      );
      // 目录条目没有数据，不放进结果里。
      if (!name.endsWith('/') && name.isNotEmpty) {
        entries[name] = ZipEntry(name, data);
      }
      cursor = nameEnd + extraLength + commentLength;
    }
    return entries;
  }

  static Uint8List _readData(
    Uint8List bytes, {
    required int localOffset,
    required int method,
    required int compressedSize,
    required int uncompressedSize,
  }) {
    if (localOffset + 30 > bytes.length) {
      throw const ZipFormatException('local-header');
    }
    if (_u32(bytes, localOffset) != _localSignature) {
      throw const ZipFormatException('local-header-signature');
    }
    final nameLength = _u16(bytes, localOffset + 26);
    final extraLength = _u16(bytes, localOffset + 28);
    final start = localOffset + 30 + nameLength + extraLength;
    if (start > bytes.length) {
      throw const ZipFormatException('local-header-size');
    }
    // 中央目录里的长度为准；个别工具写 0（用数据描述符），只好读到文件尾。
    final length = compressedSize > 0 ? compressedSize : bytes.length - start;
    final end = start + length;
    if (end > bytes.length) {
      throw const ZipFormatException('truncated');
    }
    if (uncompressedSize > defaultMaxBytes) {
      throw const ZipFormatException('entry-too-large');
    }
    final payload = Uint8List.sublistView(bytes, start, end);
    return switch (method) {
      0 => Uint8List.fromList(payload),
      8 => Uint8List.fromList(_inflate(payload)),
      _ => throw ZipFormatException('unsupported-method:$method'),
    };
  }

  static List<int> _inflate(Uint8List payload) {
    try {
      return ZLibDecoder(raw: true).convert(payload);
    } on FormatException {
      throw const ZipFormatException('deflate');
    }
  }

  static int _u16(Uint8List bytes, int offset) {
    if (offset + 2 > bytes.length) {
      throw const ZipFormatException('out-of-range');
    }
    return bytes[offset] | (bytes[offset + 1] << 8);
  }

  static int _u32(Uint8List bytes, int offset) {
    if (offset + 4 > bytes.length) {
      throw const ZipFormatException('out-of-range');
    }
    return bytes[offset] |
        (bytes[offset + 1] << 8) |
        (bytes[offset + 2] << 16) |
        (bytes[offset + 3] << 24);
  }
}
