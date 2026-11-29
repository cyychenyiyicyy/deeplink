import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../data/app_services.dart';
import '../../../data/zip_stream.dart';
import '../../../platform/media_picker.dart';
import '../../../ui/deeplink_ui.dart';
import '../chat_controller.dart';
import 'deepseek_archive.dart';
import 'deepseek_import.dart';

/// 打开「导入 DeepSeek 历史」。
///
/// 用对话框而不是底部弹层：历史列表本身有时就在一个底部弹层里，弹层上再弹一层
/// 很别扭；对话框可以直接盖在上面。
Future<void> showDeepSeekImport(BuildContext context, WidgetRef ref) =>
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => const _ImportDialog(),
    );

class _ImportDialog extends ConsumerStatefulWidget {
  const _ImportDialog();

  @override
  ConsumerState<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends ConsumerState<_ImportDialog> {
  bool _running = false;
  bool _cancelRequested = false;
  bool _copying = false;
  ImportProgress? _progress;
  ImportReport? _report;
  String? _error;

  Future<void> _start() async {
    if (_running) return;
    final picked = await MediaPicker.pickArchive();
    if (picked == null || !mounted) return;
    setState(() {
      _copying = false;
      _running = true;
      _cancelRequested = false;
      _error = null;
      _report = null;
      _progress = const ImportProgress(phase: ImportPhase.opening);
    });
    try {
      final importer = DeepSeekImporter(store: ref.read(sessionStoreProvider));
      final report = await importer.run(
        picked.file,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() => _progress = progress);
        },
        cancelled: () => _cancelRequested,
      );
      if (!mounted) return;
      setState(() => _report = report);
      // 让会话列表从库里重新读一遍。
      ref.invalidate(chatProvider);
    } on ImportCancelled {
      if (!mounted) return;
      setState(() => _error = '已取消。已经写进去的会话没有回滚。');
    } on DeepSeekArchiveException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on ZipStreamException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on Object catch (error) {
      if (mounted) setState(() => _error = '导入失败：$error');
    } finally {
      // 包是拷进沙盒的临时文件，读完就删。
      unawaited(picked.file.delete().then((_) {}, onError: (_) {}));
      if (mounted) {
        setState(() {
          _running = false;
          _copying = false;
        });
      }
    }
  }

  void _cancel() {
    if (!_running) return;
    setState(() => _cancelRequested = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.move_to_inbox_outlined,
                      size: 20,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text('导入 DeepSeek 历史', style: theme.textTheme.titleMedium),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '选 DeepSeek 官方 App「历史导入导出」产出的 deepseek_data-日期.zip。'
                  '包多大都行：解析是流式的，不会整包读进内存；会话、思考、图片都会进来。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 14),
                if (_running) ...[
                  LinearProgressIndicator(
                    value: _progress?.fraction,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _phaseLabel(_progress),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if ((_progress?.entry ?? '').isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      _progress!.entry,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    _countsLabel(_progress),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _cancelRequested ? null : _cancel,
                      child: Text(_cancelRequested ? '正在停下…' : '取消'),
                    ),
                  ),
                ] else if (_report case final report?) ...[
                  _ReportCard(report: report),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('完成'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.tonal(
                          onPressed: _start,
                          child: const Text('再导一个'),
                        ),
                      ),
                    ],
                  ),
                ] else ...[
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        error,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.error,
                          height: 1.5,
                        ),
                      ),
                    ),
                  FilledButton.icon(
                    onPressed: _start,
                    icon: const Icon(Icons.folder_open_outlined),
                    label: Text(_copying ? '正在拷进沙盒…' : '选择压缩包'),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '包里非图片的附件只有元数据，官方导出不带原件，这类会跳过。',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _phaseLabel(ImportProgress? progress) {
    final phase = progress?.phase;
    final suffix = '${((progress?.fraction ?? 0) * 100).round()}%';
    return switch (phase) {
      ImportPhase.opening => '正在打开压缩包…',
      ImportPhase.scanning => '正在扫条目 · $suffix',
      ImportPhase.reading => '正在解析 · $suffix',
      ImportPhase.saving => '正在写入本地会话 · $suffix',
      ImportPhase.done => '完成',
      null => '准备中…',
    };
  }

  String _countsLabel(ImportProgress? progress) {
    final value = progress;
    if (value == null) return '';
    final parts = <String>[];
    if (value.bytesDone > 0) {
      parts.add(
        value.bytesTotal > 0
            ? '已读 ${_size(value.bytesDone)} / ${_size(value.bytesTotal)}'
            : '已读 ${_size(value.bytesDone)}',
      );
    }
    if (value.sessions > 0) parts.add('${value.sessions} 个会话');
    if (value.messages > 0) parts.add('${value.messages} 条消息');
    if (value.images > 0) parts.add('${value.images} 张图片');
    return parts.join(' · ');
  }

  static String _size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.report});

  final ImportReport report;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final rows = <(String, String)>[
      ('会话', '${report.sessions}'),
      ('消息', '${report.messages}'),
      ('图片', '${report.images}'),
      if (report.replaced > 0) ('覆盖了同名的旧会话', '${report.replaced}'),
      if (report.skippedFiles > 0) ('跳过非图片附件', '${report.skippedFiles}'),
      if (report.skippedEntries > 0) ('跳过的其他条目', '${report.skippedEntries}'),
      ('读取', _ImportDialogState._size(report.bytes)),
      ('用时', '${(report.elapsed.inMilliseconds / 1000).toStringAsFixed(1)} 秒'),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: DlShape.radiusMd,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_outline, size: 18, color: scheme.primary),
              const SizedBox(width: 6),
              Text('导入完成', style: theme.textTheme.titleSmall),
            ],
          ),
          const SizedBox(height: 8),
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 1),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Text(value, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
