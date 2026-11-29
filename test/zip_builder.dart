import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 造一个 ZIP 出来（测试用），只写本工具会读到的字段。
///
/// [deflate] 为 true 时用 raw DEFLATE 压缩（方法 8），否则原样存（方法 0）。
/// CRC 留 0：这个读取器不看它。
Uint8List buildZip(Map<String, List<int>> entries, {bool deflate = false}) {
  final out = BytesBuilder();
  final records =
      <({String name, int offset, int size, int rawSize, int method})>[];
  for (final entry in entries.entries) {
    final nameBytes = utf8.encode(entry.key);
    final raw = entry.value;
    final data = deflate ? ZLibEncoder(raw: true).convert(raw) : raw;
    final method = deflate ? 8 : 0;
    final offset = out.length;
    final header = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 0, Endian.little)
      ..setUint16(8, method, Endian.little)
      ..setUint32(14, 0, Endian.little)
      ..setUint32(18, data.length, Endian.little)
      ..setUint32(22, raw.length, Endian.little)
      ..setUint16(26, nameBytes.length, Endian.little)
      ..setUint16(28, 0, Endian.little);
    out.add(header.buffer.asUint8List());
    out.add(nameBytes);
    out.add(data);
    records.add((
      name: entry.key,
      offset: offset,
      size: data.length,
      rawSize: raw.length,
      method: method,
    ));
  }

  final centralStart = out.length;
  for (final record in records) {
    final nameBytes = utf8.encode(record.name);
    final header = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, 0, Endian.little)
      ..setUint16(10, record.method, Endian.little)
      ..setUint32(16, 0, Endian.little)
      ..setUint32(20, record.size, Endian.little)
      ..setUint32(24, record.rawSize, Endian.little)
      ..setUint16(28, nameBytes.length, Endian.little)
      ..setUint16(30, 0, Endian.little)
      ..setUint16(32, 0, Endian.little)
      ..setUint16(34, 0, Endian.little)
      ..setUint16(36, 0, Endian.little)
      ..setUint32(38, 0, Endian.little)
      ..setUint32(42, record.offset, Endian.little);
    out.add(header.buffer.asUint8List());
    out.add(nameBytes);
  }
  final centralSize = out.length - centralStart;

  final eocd = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(4, 0, Endian.little)
    ..setUint16(6, 0, Endian.little)
    ..setUint16(8, records.length, Endian.little)
    ..setUint16(10, records.length, Endian.little)
    ..setUint32(12, centralSize, Endian.little)
    ..setUint32(16, centralStart, Endian.little)
    ..setUint16(20, 0, Endian.little);
  out.add(eocd.buffer.asUint8List());
  return out.toBytes();
}

/// 一个能过 pack.json 校验的最小宠物包；[extra] 可以覆盖字段。
Map<String, Object?> petPackJson({
  String id = 'test-pet',
  Map<String, Object?> extra = const {},
}) => {
  'schema': 1,
  'id': id,
  'name': '测试宠物',
  'pixelArt': true,
  'scale': 1,
  'canvas': {'w': 16, 'h': 16},
  'anchor': {'x': 8, 'baseline': 15},
  'contentBox': {'x': 2, 'y': 4, 'w': 12, 'h': 10},
  'animations': {
    'idle': {
      'sheet': 'idle.png',
      'frameW': 16,
      'frameH': 16,
      'cols': 2,
      'box': {'x': 0, 'y': 0, 'w': 16, 'h': 16},
      'frames': [
        {'i': 0, 'ms': 100},
        {'i': 1, 'ms': 100},
      ],
    },
  },
  'states': {
    'idle': ['idle'],
  },
  ...extra,
};
