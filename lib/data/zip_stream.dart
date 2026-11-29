import 'dart:io';
import 'dart:typed_data';

/// ZIP 里的一条（只读需要的字段）。
class ZipStreamEntry {
  const ZipStreamEntry({
    required this.name,
    required this.method,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.headerOffset,
  });

  /// 条目名，目录分隔符统一成 `/`。
  final String name;

  /// 0 = 原样存，8 = deflate。
  final int method;
  final int compressedSize;
  final int uncompressedSize;

  /// 本地头在文件里的偏移。
  final int headerOffset;

  bool get isDirectory => name.endsWith('/');
}

/// ZIP 读不动（格式问题或超出支持范围）。
class ZipStreamException implements Exception {
  const ZipStreamException(this.message);

  final String message;

  @override
  String toString() => 'ZipStreamException($message)';
}

/// 顺着文件读的 ZIP，**不把整包读进内存**。
///
/// 手机上的导出包动辄几百 MB 到几 GB，`ZipArchive.read(整个文件)` 那种做法在大包上
/// 直接 OOM。这里只把中央目录读进来（每条约 60 字节），数据按 64 KB 一块地从
/// `RandomAccessFile` 读、deflate 的用 `RawZLibFilter` 边读边解，所以包多大都行，
/// 峰值内存只看单块缓冲。
///
/// 支持 ZIP32 的 STORE / DEFLATE（DeepSeek 官方导出的就是这种）。ZIP64、加密、
/// 分卷一律明确报错，不猜。
class ZipStreamReader {
  ZipStreamReader._(this._file, this._handle, this.entries, this.size);

  static const int _eocdSignature = 0x06054b50;
  static const int _centralSignature = 0x02014b50;
  static const int _localSignature = 0x04034b50;
  static const int _eocdMinSize = 22;
  static const int _tailBytes = _eocdMinSize + 0xffff;
  static const int defaultChunk = 64 * 1024;

  final File _file;
  final RandomAccessFile _handle;

  /// 中央目录里的全部条目（按写入顺序）。
  final List<ZipStreamEntry> entries;

  /// 整包字节数。
  final int size;

  File get file => _file;

  static Future<ZipStreamReader> open(File file) async {
    final handle = await file.open();
    try {
      final size = await handle.length();
      if (size < _eocdMinSize) throw const ZipStreamException('文件太小，不像一个 zip。');
      final eocd = await _findEndOfCentralDirectory(handle, size);
      if (eocd == null) throw const ZipStreamException('这不是一个能读的 zip 文件。');
      final entries = await _readCentralDirectory(handle, eocd);
      return ZipStreamReader._(file, handle, entries, size);
    } catch (_) {
      await handle.close();
      rethrow;
    }
  }

  Future<void> close() => _handle.close();

  /// 一个条目的字节流。**同一时间只能有一个在跑**（共用一个文件句柄）。
  Stream<List<int>> read(
    ZipStreamEntry entry, {
    int chunk = defaultChunk,
  }) async* {
    if (entry.method != 0 && entry.method != 8) {
      throw ZipStreamException('「${entry.name}」用了不支持的压缩方式（${entry.method}）。');
    }
    await _handle.setPosition(entry.headerOffset);
    final header = await _handle.read(30);
    if (header.length < 30) {
      throw ZipStreamException('「${entry.name}」的文件头不完整。');
    }
    final view = ByteData.sublistView(header);
    if (view.getUint32(0, Endian.little) != _localSignature) {
      throw ZipStreamException('「${entry.name}」的文件头不对。');
    }
    final nameLength = view.getUint16(26, Endian.little);
    final extraLength = view.getUint16(28, Endian.little);
    await _handle.setPosition(
      entry.headerOffset + 30 + nameLength + extraLength,
    );

    var remaining = entry.compressedSize;
    if (entry.method == 0) {
      while (remaining > 0) {
        final take = remaining < chunk ? remaining : chunk;
        final bytes = await _handle.read(take);
        if (bytes.isEmpty) {
          throw ZipStreamException('「${entry.name}」的数据不完整。');
        }
        remaining -= bytes.length;
        yield bytes;
      }
      return;
    }

    final filter = RawZLibFilter.inflateFilter(raw: true);
    while (remaining > 0) {
      final take = remaining < chunk ? remaining : chunk;
      final bytes = await _handle.read(take);
      if (bytes.isEmpty) {
        throw ZipStreamException('「${entry.name}」的数据不完整。');
      }
      remaining -= bytes.length;
      filter.process(bytes, 0, bytes.length);
      while (true) {
        final out = filter.processed();
        if (out == null) break;
        yield out;
      }
    }
    while (true) {
      final out = filter.processed(flush: true);
      if (out == null) break;
      yield out;
    }
  }

  /// 整个条目读成字节（只给 manifest / 索引这类小文件用）。
  Future<Uint8List> readAll(
    ZipStreamEntry entry, {
    int maxBytes = 64 * 1024 * 1024,
  }) async {
    if (entry.uncompressedSize > maxBytes) {
      throw ZipStreamException(
        '「${entry.name}」太大（${entry.uncompressedSize} 字节），不能整个读进内存。',
      );
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in read(entry)) {
      builder.add(chunk);
      if (builder.length > maxBytes) {
        throw ZipStreamException('「${entry.name}」解压后超出预期大小。');
      }
    }
    return builder.takeBytes();
  }

  static Future<int?> _findEndOfCentralDirectory(
    RandomAccessFile handle,
    int size,
  ) async {
    final tail = size < _tailBytes ? size : _tailBytes;
    await handle.setPosition(size - tail);
    final bytes = await handle.read(tail);
    final view = ByteData.sublistView(bytes);
    for (var offset = bytes.length - _eocdMinSize; offset >= 0; offset--) {
      if (view.getUint32(offset, Endian.little) == _eocdSignature) {
        return size - tail + offset;
      }
    }
    return null;
  }

  static Future<List<ZipStreamEntry>> _readCentralDirectory(
    RandomAccessFile handle,
    int eocd,
  ) async {
    await handle.setPosition(eocd);
    final end = await handle.read(_eocdMinSize);
    final view = ByteData.sublistView(end);
    final count = view.getUint16(10, Endian.little);
    final directorySize = view.getUint32(12, Endian.little);
    final directoryOffset = view.getUint32(16, Endian.little);
    if (count == 0xffff ||
        directorySize == 0xffffffff ||
        directoryOffset == 0xffffffff) {
      throw const ZipStreamException(
        '这个包用了 ZIP64。目前只认 ZIP32（DeepSeek 导出的就是 ZIP32）；'
        '超过 4GB 的包需要先拆开。',
      );
    }
    await handle.setPosition(directoryOffset);
    final bytes = await handle.read(directorySize);
    if (bytes.length < directorySize) {
      throw const ZipStreamException('中央目录不完整。');
    }
    final data = ByteData.sublistView(bytes);
    final entries = <ZipStreamEntry>[];
    var cursor = 0;
    for (var i = 0; i < count; i++) {
      if (cursor + 46 > bytes.length) {
        throw const ZipStreamException('中央目录条目越界。');
      }
      if (data.getUint32(cursor, Endian.little) != _centralSignature) {
        throw const ZipStreamException('中央目录条目的签名不对。');
      }
      final method = data.getUint16(cursor + 10, Endian.little);
      final compressedSize = data.getUint32(cursor + 20, Endian.little);
      final uncompressedSize = data.getUint32(cursor + 24, Endian.little);
      final nameLength = data.getUint16(cursor + 28, Endian.little);
      final extraLength = data.getUint16(cursor + 30, Endian.little);
      final commentLength = data.getUint16(cursor + 32, Endian.little);
      final headerOffset = data.getUint32(cursor + 42, Endian.little);
      final nameStart = cursor + 46;
      final nameEnd = nameStart + nameLength;
      if (nameEnd > bytes.length) {
        throw const ZipStreamException('中央目录条目名越界。');
      }
      final name = String.fromCharCodes(bytes.sublist(nameStart, nameEnd))
          .replaceAll('\\', '/');
      entries.add(
        ZipStreamEntry(
          name: name,
          method: method,
          compressedSize: compressedSize,
          uncompressedSize: uncompressedSize,
          headerOffset: headerOffset,
        ),
      );
      cursor = nameEnd + extraLength + commentLength;
    }
    return entries;
  }
}
