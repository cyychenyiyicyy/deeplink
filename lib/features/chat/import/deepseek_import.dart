import 'dart:typed_data';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../../data/session_store.dart';
import '../../../data/zip_stream.dart';
import 'deepseek_archive.dart';

/// 导入走到哪一步了。
enum ImportPhase { opening, scanning, reading, saving, done }

/// 一次导入的进度。UI 直接用 [fraction] 画进度条，其余字段写状态行。
class ImportProgress {
  const ImportProgress({
    required this.phase,
    this.done = 0,
    this.total = 0,
    this.bytesDone = 0,
    this.bytesTotal = 0,
    this.entry = '',
    this.sessions = 0,
    this.messages = 0,
    this.images = 0,
  });

  final ImportPhase phase;

  /// 已处理条目 / 总条目。
  final int done;
  final int total;
  final int bytesDone;
  final int bytesTotal;

  /// 当前条目名（状态行里显示）。
  final String entry;
  final int sessions;
  final int messages;
  final int images;

  /// 0–1。没扫到总量之前按 0 算。
  double get fraction {
    if (phase == ImportPhase.done) return 1;
    if (total > 0) return (done / total).clamp(0.0, 1.0);
    if (bytesTotal > 0) return (bytesDone / bytesTotal).clamp(0.0, 1.0);
    return 0;
  }
}

/// 导入结果。
class ImportReport {
  const ImportReport({
    required this.sessions,
    required this.messages,
    required this.images,
    required this.replaced,
    required this.skippedFiles,
    required this.skippedEntries,
    required this.bytes,
    required this.elapsed,
  });

  final int sessions;
  final int messages;
  final int images;

  /// 覆盖了本地已有的同名会话（再导一次同一个包）。
  final int replaced;

  /// 非图片附件（官方包只带元数据，本体不在包里）。
  final int skippedFiles;

  /// 包里跟导入无关的条目（目录、user.json、未知文件）。
  final int skippedEntries;
  final int bytes;
  final Duration elapsed;

  int get total => sessions + messages + images;
}

/// 用户点了取消。
class ImportCancelled implements Exception {
  const ImportCancelled();
}

/// 把 DeepSeek 官方导出的历史包导进本地会话。
///
/// 全程流式：中央目录读一次，条目按 64KB 一块地读、边读边解压，图片直接落盘，
/// 所以包多大都不会整包进内存（峰值只有一个块缓冲 + 单个会话 JSON）。
class DeepSeekImporter {
  DeepSeekImporter({
    required this.store,
    Future<Directory> Function()? imagesRoot,
  }) : _imagesRoot = imagesRoot ?? _defaultImagesRoot;

  final SessionStore store;
  final Future<Directory> Function() _imagesRoot;

  static Future<Directory> _defaultImagesRoot() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/imported_images');
  }

  /// 单个会话 JSON 的大小上限：官方一个会话通常几十 KB，给到 256MB 已经很宽松。
  static const int sessionJsonCap = 256 * 1024 * 1024;

  Future<ImportReport> run(
    File zip, {
    required void Function(ImportProgress progress) onProgress,
    bool Function()? cancelled,
  }) async {
    final clock = Stopwatch()..start();
    final reader = await ZipStreamReader.open(zip);
    final writtenDirs = <String, Directory>{};
    var bytesRead = 0;
    var entriesDone = 0;
    var images = 0;
    var skippedFiles = 0;
    var skippedEntries = 0;

    void report(
      ImportPhase phase,
      String entry, {
      int total = 0,
      int bytesTotal = 0,
      int sessions = 0,
      int messages = 0,
    }) {
      onProgress(
        ImportProgress(
          phase: phase,
          done: entriesDone,
          total: total,
          bytesDone: bytesRead,
          bytesTotal: bytesTotal,
          entry: entry,
          sessions: sessions,
          messages: messages,
          images: images,
        ),
      );
    }

    void checkCancelled() {
      if (cancelled?.call() ?? false) throw const ImportCancelled();
    }

    try {
      report(ImportPhase.opening, '正在读压缩包目录…');

      final manifest = _manifestOf(reader.entries);
      if (manifest == null) {
        throw const DeepSeekArchiveException(
          '包里没有 manifest.json。这个包不是 DeepSeek 官方导出的历史包。',
        );
      }
      parseDeepSeekManifest(
        decodeJsonBytes(await reader.readAll(manifest, maxBytes: 1024 * 1024)),
      );

      // 先把要读的条目和字节总量数出来，进度条才有分母。
      final wanted = <ZipStreamEntry>[
        for (final entry in reader.entries)
          if (entry.name != manifest.name) entry,
      ];
      var bytesTotal = 0;
      for (final entry in wanted) {
        bytesTotal += entry.uncompressedSize;
      }
      report(
        ImportPhase.scanning,
        '共 ${wanted.length} 个条目',
        total: wanted.length,
        bytesTotal: bytesTotal,
      );

      final parsed = <String, DeepSeekSessionFile>{};
      final indexOrder = <String>[];
      final indexTitles = <String, String>{};
      final imagePaths = <String, String>{};
      final sessionsRoot = await _imagesRoot();

      for (final entry in wanted) {
        checkCancelled();
        final sessionId = sessionIdFromEntry(entry.name);
        if (entry.name == 'chat_session_index.json') {
          final index = parseDeepSeekIndex(
            decodeJsonBytes(
              await _readCounting(entry, reader, (n) => bytesRead += n),
            ),
          );
          for (final item in index) {
            if (item.id.isEmpty) continue;
            indexOrder.add(item.id);
            if (item.title != null && item.title!.trim().isNotEmpty) {
              indexTitles[item.id] = item.title!.trim();
            }
          }
        } else if (sessionId != null) {
          try {
            final data = await reader.readAll(entry, maxBytes: sessionJsonCap);
            bytesRead += data.length;
            parsed[sessionId] = parseDeepSeekSession(decodeJsonBytes(data));
          } on DeepSeekArchiveException {
            // 单个会话坏了不拖垮整包，跳过它继续。
            skippedEntries++;
          } on FormatException {
            skippedEntries++;
          }
        } else if (sessionIdFromFile(entry.name) case final owner?
            when looksLikeImage(entry.name)) {
          final dir = writtenDirs.putIfAbsent(
            owner,
            () =>
                Directory('${sessionsRoot.path}/$owner')
                  ..createSync(recursive: true),
          );
          final target = File('${dir.path}/${safeFileName(entry.name)}');
          final sink = target.openWrite();
          var entryBytes = 0;
          var lastReport = DateTime.now();
          try {
            await for (final chunk in reader.read(entry)) {
              sink.add(chunk);
              entryBytes += chunk.length;
              bytesRead += chunk.length;
              // 大图要读一会儿：每 120ms 报一次，进度条不掉帧。
              final now = DateTime.now();
              if (now.difference(lastReport) >
                  const Duration(milliseconds: 120)) {
                lastReport = now;
                report(
                  ImportPhase.reading,
                  entry.name,
                  total: wanted.length,
                  bytesTotal: bytesTotal,
                );
              }
            }
          } finally {
            await sink.close();
          }
          if (target.existsSync() || entryBytes > 0) {
            imagePaths[entry.name] = target.path;
            images++;
          }
        } else if (sessionIdFromFile(entry.name) != null) {
          // 非图片附件只有元数据，本体不在包里。
          skippedFiles++;
        } else {
          skippedEntries++;
        }
        entriesDone++;
        report(
          ImportPhase.reading,
          entry.name,
          total: wanted.length,
          bytesTotal: bytesTotal,
          sessions: parsed.length,
        );
      }

      checkCancelled();
      // 官方导出的非图片附件只有元数据（本体不在包里），按会话里的声明记数。
      for (final file in parsed.values) {
        skippedFiles += file.otherFileNames.length;
      }
      report(
        ImportPhase.saving,
        '正在保存会话…',
        total: wanted.length,
        bytesTotal: bytesTotal,
        sessions: parsed.length,
      );

      // 索引里的顺序就是导出时的顺序；索引没列到的会话按文件顺序补在后面。
      final order = <String>[
        ...indexOrder.where(parsed.containsKey),
        for (final id in parsed.keys)
          if (!indexOrder.contains(id)) id,
      ];
      final existing = {for (final s in await store.readSessions()) s.id};
      var savedSessions = 0;
      var savedMessages = 0;
      var replaced = 0;
      for (final id in order) {
        final file = parsed[id]!;
        final fromFile = file.toChatSession(imagePaths);
        // 索引里的标题是用户当时看到的，优先用它。
        final chat = switch (indexTitles[id]) {
          final title? when title.isNotEmpty => fromFile.copyWith(title: title),
          _ => fromFile,
        };
        await store.saveSession(chat);
        savedSessions++;
        savedMessages += chat.messages.length;
        if (existing.contains(chat.id)) replaced++;
        report(
          ImportPhase.saving,
          chat.title,
          total: wanted.length,
          bytesTotal: bytesTotal,
          sessions: savedSessions,
          messages: savedMessages,
        );
      }

      onProgress(
        ImportProgress(
          phase: ImportPhase.done,
          done: wanted.length,
          total: wanted.length,
          bytesDone: bytesRead,
          bytesTotal: bytesTotal,
          entry: '完成',
          sessions: savedSessions,
          messages: savedMessages,
          images: images,
        ),
      );
      return ImportReport(
        sessions: savedSessions,
        messages: savedMessages,
        images: images,
        replaced: replaced,
        skippedFiles: skippedFiles,
        skippedEntries: skippedEntries,
        bytes: bytesRead,
        elapsed: clock.elapsed,
      );
    } catch (_) {
      // 半截导入留下的图片目录清掉，别在磁盘上留垃圾。
      for (final dir in writtenDirs.values) {
        try {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        } on FileSystemException {
          // 删不掉就算了。
        }
      }
      rethrow;
    } finally {
      await reader.close();
    }
  }

  static ZipStreamEntry? _manifestOf(List<ZipStreamEntry> entries) {
    for (final entry in entries) {
      if (entry.name == 'manifest.json') return entry;
      if (entry.name.endsWith('/manifest.json')) return entry;
    }
    return null;
  }

  static Future<List<int>> _readCounting(
    ZipStreamEntry entry,
    ZipStreamReader reader,
    void Function(int) add,
  ) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in reader.read(entry)) {
      builder.add(chunk);
      add(chunk.length);
    }
    return builder.takeBytes();
  }
}
