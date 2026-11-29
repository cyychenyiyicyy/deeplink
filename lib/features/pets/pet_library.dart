import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../data/zip_archive.dart';
import 'pet_pack.dart';
import 'pet_prefs.dart';
import 'pet_state.dart';

/// 导入的宠物 id 前缀；内置的永远不带。
const userPetPrefix = 'user-';

bool isUserPet(String id) => id.startsWith(userPetPrefix);

/// 导入失败的原因，[message] 是给用户看的一句话。
class PetImportException implements Exception {
  const PetImportException(this.message);

  final String message;

  @override
  String toString() => 'PetImportException($message)';
}

/// 导入的宠物：一个 zip（pack.json + 它点名的 PNG 表），解到
/// `<应用支持目录>/pets/<id>/`。格式与 dsh-Go 的宠物包一致，所以从那边拿来的
/// 包可以直接导入。
class PetLibrary {
  PetLibrary(this._root);

  /// 宠物库根目录（测试里换成临时目录）。
  final Future<Directory> Function() _root;

  /// 上限照 dsh-Go 的宠物包规则（`pet_pack_rules.g.dart`）：整包 64MB、
  /// manifest 256KB、单表 8MB、表合计 48MB、最多 64 张。宠物包是用户自己挑的，
  /// 卡得太死只会挡住正常素材。
  static const int archiveByteCap = 64 * 1024 * 1024;
  static const int packByteCap = 256 * 1024;
  static const int sheetByteCap = 8 * 1024 * 1024;
  static const int sheetsByteCap = 48 * 1024 * 1024;
  static const int sheetCountCap = 64;

  /// 库里所有能读出来的宠物，先装的在前。
  Future<List<PetPack>> list() async {
    final root = await _root();
    if (!await root.exists()) return const [];
    final found = <(DateTime, PetPack)>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final id = _nameOf(entity);
      if (!isUserPet(id)) continue;
      try {
        found.add((
          await File('${entity.path}/pack.json').lastModified(),
          await load(id),
        ));
      } on Object {
        // 半截目录或者坏的包：不列出来。
      }
    }
    found.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, pack) in found) pack];
  }

  /// 读一只导入的宠物。
  Future<PetPack> load(String id) async {
    if (!isUserPet(id)) {
      throw const FormatException('pack.json: id');
    }
    final dir = await folder(id);
    final raw = await File('${dir.path}/pack.json').readAsString();
    final json = jsonDecode(raw);
    if (json is! Map) throw const FormatException('pack.json');
    final pack = PetPack.parse({
      for (final entry in json.entries) '${entry.key}': entry.value,
    }, dir: dir.path);
    if (pack.id != id) throw const FormatException('pack.json: id');
    return pack;
  }

  Future<Directory> folder(String id) async =>
      Directory('${(await _root()).path}/$id');

  /// 装上 [zip]；同 id 的会被替换。返回本地 id 与是不是替换。
  Future<({String id, bool replaced})> install(File zip) async {
    final bytes = await _readCapped(zip, archiveByteCap);
    final ZipArchive archive;
    final String? manifestName;
    try {
      archive = ZipArchive.read(bytes);
      manifestName = archive.findTopLevel('pack.json');
    } on ZipFormatException {
      throw const PetImportException('这不是一个能读的 zip 文件（或者里面有两份 pack.json）');
    }
    if (manifestName == null) {
      throw const PetImportException('这个压缩包里没有 pack.json');
    }
    final manifestBytes = archive[manifestName]!;
    if (manifestBytes.length > packByteCap) {
      throw const PetImportException('pack.json 太大');
    }
    final decoded = jsonDecode(
      utf8.decode(manifestBytes, allowMalformed: true),
    );
    if (decoded is! Map) throw const PetImportException('pack.json 不是对象');
    final json = {
      for (final entry in decoded.entries) '${entry.key}': entry.value,
    };

    final PetPack parsed;
    try {
      parsed = PetPack.parse(json);
    } on FormatException catch (error) {
      throw PetImportException('pack.json 格式不对：${error.message}');
    }

    // pack.json 所在的文件夹（'' 或 'foo/'），表要和它放在同一层。
    final prefix = manifestName.substring(
      0,
      manifestName.length - 'pack.json'.length,
    );
    final sheets = <String, Uint8List>{};
    var totalBytes = 0;
    for (final sheet in {
      for (final anim in parsed.animations.values) anim.sheet,
    }) {
      if (!ZipArchive.isSafeName(sheet) || sheet.contains('/')) {
        throw PetImportException('表名不合法：$sheet');
      }
      final entry = archive['$prefix$sheet'];
      if (entry == null) throw PetImportException('压缩包里缺少 $sheet');
      if (entry.length > sheetByteCap) throw PetImportException('$sheet 太大');
      totalBytes += entry.length;
      if (totalBytes > sheetsByteCap) throw PetImportException('素材太大');
      sheets[sheet] = entry;
    }
    if (sheets.length > sheetCountCap) {
      throw const PetImportException('素材张数太多');
    }

    final id = userPetIdFor(parsed.id);
    final root = await _root();
    await root.create(recursive: true);
    final staging = Directory(
      '${root.path}/.staging-${DateTime.now().microsecondsSinceEpoch}',
    );
    await staging.create(recursive: true);
    try {
      for (final entry in sheets.entries) {
        await File('${staging.path}/${entry.key}')
            .writeAsBytes(entry.value, flush: true);
      }
      // 写回本地 id，下次列举时解析出来的 id 与目录名一致。
      await File('${staging.path}/pack.json')
          .writeAsString(jsonEncode({...json, 'id': id}), flush: true);
      final live = Directory('${root.path}/$id');
      final replaced = await live.exists();
      if (replaced) await live.delete(recursive: true);
      await staging.rename(live.path);
      return (id: id, replaced: replaced);
    } finally {
      if (await staging.exists()) await _discard(staging);
    }
  }

  /// 删掉一只导入的宠物。内置的删不了（前缀不对，直接忽略）。
  Future<void> remove(String id) async {
    if (!isUserPet(id)) return;
    final dir = await folder(id);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  static Future<Uint8List> _readCapped(File file, int cap) async {
    final length = await file.length();
    if (length > cap) throw const PetImportException('压缩包太大');
    final bytes = await file.readAsBytes();
    if (bytes.length > cap) throw const PetImportException('压缩包太大');
    return bytes;
  }

  static Future<void> _discard(Directory dir) async {
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // 忙或者没权限：下次装的时候覆盖写。
    }
  }

  static String _nameOf(FileSystemEntity entity) =>
      entity.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty);
}

/// 本地 id：`user-` 前缀，包 id 本身是合法目录名就直接沿用，否则做成
/// slug + 短哈希，免得「小猫」「小狗」撞在一起。
String userPetIdFor(String packId) {
  final bare = packId.startsWith(userPetPrefix)
      ? packId.substring(userPetPrefix.length)
      : packId;
  if (bare.length <= 48 && _plainId.hasMatch(bare)) {
    return '$userPetPrefix$bare';
  }
  var slug = bare
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.length > 32) {
    slug = slug.substring(0, 32).replaceAll(RegExp(r'-+$'), '');
  }
  final hash = _fnv1a(packId);
  return '$userPetPrefix${slug.isEmpty ? 'pet' : slug}-$hash';
}

final _plainId = RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$');

/// 给任意 id 一个稳定短哈希（只是用来区分同名，不需要密码学强度）。
String _fnv1a(String value) {
  var hash = 0x811c9dc5;
  for (final byte in utf8.encode(value)) {
    hash ^= byte;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

final petLibraryProvider = Provider<PetLibrary>(
  (ref) => PetLibrary(
    () async =>
        Directory('${(await getApplicationSupportDirectory()).path}/pets'),
  ),
);

/// 已经导入的宠物。
final userPetsProvider = FutureProvider<List<PetPack>>(
  (ref) => ref.watch(petLibraryProvider).list(),
);

/// 某一只宠物的包：内置的读 bundle，导入的读磁盘；
/// 「不显示」和读不出来的都返回 null。
final petPackProvider = FutureProvider.family<PetPack?, String>((
  ref,
  id,
) async {
  if (id == noPetId) return null;
  if (builtInPets.contains(id)) {
    try {
      return await PetPack.loadAsset(id);
    } on Object {
      return null;
    }
  }
  if (!isUserPet(id)) return null;
  try {
    return await ref.watch(petLibraryProvider).load(id);
  } on Object {
    return null;
  }
});

/// 当前选中的那只（没选 / 读不出来是 null）。
///
/// 只跟着「选了哪只」重算：改大小、安静模式、位置时不用重新读包。
final currentPetPackProvider = FutureProvider<PetPack?>((ref) async {
  final petId = ref.watch(
    petPrefsProvider.select((prefs) => prefs.value?.petId ?? defaultPetId),
  );
  if (petId == noPetId) return null;
  return ref.watch(petPackProvider(petId).future);
});
