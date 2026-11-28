import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as paths;
import 'package:path_provider/path_provider.dart';

import '../messages/message_content.dart';
import 'dsh_client.dart';
import 'host_ui.dart';

const _documents = MethodChannel('app.deeplink.mobile/documents');

String? workspaceRelativePath(DshSession session, String requested) {
  var path = requested.replaceAll('\\', '/').trim();
  final root = session.cwd
      ?.replaceAll('\\', '/')
      .replaceFirst(RegExp(r'/+$'), '');
  if (root != null && root.isNotEmpty) {
    final prefix = '$root/';
    final windows = RegExp(r'^[A-Za-z]:').hasMatch(root);
    if ((windows ? path.toLowerCase() : path).startsWith(
      windows ? prefix.toLowerCase() : prefix,
    )) {
      path = path.substring(prefix.length);
    }
  }
  if (path.isEmpty ||
      path.startsWith('/') ||
      RegExp(r'[:\x00-\x1f\x7f]').hasMatch(path) ||
      path.split('/').contains('..')) {
    return null;
  }
  return path.replaceFirst(RegExp(r'^\./'), '');
}

Future<void> openWorkspaceFile(
  BuildContext context,
  DshHostConnection connection,
  DshSession session,
  String path,
) async {
  final url = messageWebLink(path);
  if (url != null) {
    await openMessageLink(context, url);
    return;
  }
  final relative = workspaceRelativePath(session, path);
  if (relative == null || relative.isEmpty || relative == '.') {
    showHostError(context, const DshException('此文件不在当前会话的工作区内。'));
    return;
  }
  await Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute(
      builder: (_) => WorkspaceFilePage(
        connection: connection,
        session: session,
        path: relative,
      ),
    ),
  );
}

class WorkspaceFileClient {
  const WorkspaceFileClient(this.connection, this.session, this.path);
  final DshHostConnection connection;
  final DshSession session;
  final String path;

  Map<String, Object?> get _args => {
    'workspaceFileScopeId': session.id,
    'path': path,
  };

  Future<(String, bool)> text() async {
    final result = await connection.call('workspaceFiles/read', {
      ..._args,
      'range': {'offset': 1, 'limit': 250},
    });
    if (result case {'text': final String value}) {
      return (value, (result as Map)['eof'] == true);
    }
    throw const DshException('主机没有返回可读的文本。');
  }

  Future<void> downloadTo(
    File file, {
    required int maxBytes,
    required bool Function() cancelled,
    void Function(int, int?)? progress,
  }) async {
    final stat = await connection.call('workspaceFiles/stat', _args);
    final statMap = stat is Map ? stat : null;
    final total = statMap?['bytes'] is int ? statMap!['bytes'] as int : null;
    var version = statMap?['version'];
    if (total != null && total > maxBytes) {
      throw const DshException('文件超过当前大小上限。');
    }
    final output = file.openWrite();
    var offset = 0;
    try {
      while (true) {
        if (cancelled()) throw const DshException('下载已取消。');
        final length = (maxBytes - offset).clamp(0, 256 * 1024);
        if (length == 0) throw const DshException('文件超过当前大小上限。');
        final reply = await connection.call('workspaceFiles/readBytes', {
          ..._args,
          'range': {'offset': offset, 'length': length},
        });
        if (cancelled()) throw const DshException('下载已取消。');
        if (reply is! Map ||
            (reply['offset'] != null && reply['offset'] != offset)) {
          throw const DshException('主机返回的文件偏移不匹配。');
        }
        final raw = reply['data'];
        final bytes = switch (raw) {
          String() => base64Decode(raw),
          List() => raw.cast<int>(),
          _ => throw const DshException('主机没有返回文件块。'),
        };
        if (bytes.length > length ||
            (reply['version'] != null &&
                version != null &&
                version != reply['version'])) {
          throw const DshException('文件已变化，请重新下载。');
        }
        version ??= reply['version'];
        output.add(bytes);
        offset += bytes.length;
        progress?.call(offset, total);
        if (reply['eof'] == true) break;
        if (bytes.isEmpty) throw const DshException('主机没有返回完整文件。');
      }
      if (total != null && offset != total) {
        throw const DshException('文件长度已变化，请重新下载。');
      }
      if (statMap != null && version != null) {
        final after = await connection.call('workspaceFiles/stat', _args);
        if (after is! Map || after['version'] != version) {
          throw const DshException('文件已变化，请重新下载。');
        }
      }
      await output.flush();
    } finally {
      await output.close();
    }
  }
}

enum _Format { text, markdown, image, pdf, other }

class WorkspaceFilePage extends StatefulWidget {
  const WorkspaceFilePage({
    super.key,
    required this.connection,
    required this.session,
    required this.path,
  });
  final DshHostConnection connection;
  final DshSession session;
  final String path;

  @override
  State<WorkspaceFilePage> createState() => _WorkspaceFilePageState();
}

class _WorkspaceFilePageState extends State<WorkspaceFilePage> {
  late final _client = WorkspaceFileClient(
    widget.connection,
    widget.session,
    widget.path,
  );
  late final _name = paths.posix.basename(widget.path);
  late final _extension = paths.posix.extension(_name).toLowerCase();
  late final _format = switch (_extension) {
    '.md' || '.markdown' => _Format.markdown,
    '.png' || '.jpg' || '.jpeg' || '.gif' || '.webp' || '.bmp' => _Format.image,
    '.pdf' => _Format.pdf,
    '.zip' ||
    '.gz' ||
    '.tar' ||
    '.doc' ||
    '.docx' ||
    '.xls' ||
    '.xlsx' ||
    '.ppt' ||
    '.pptx' ||
    '.exe' ||
    '.dll' ||
    '.apk' ||
    '.mp3' ||
    '.mp4' ||
    '.mov' ||
    '.wav' ||
    '.7z' => _Format.other,
    _ => _Format.text,
  };
  late final Future<Object?> _preview = _loadPreview();
  File? _previewFile;
  Future<Map?>? _pdfPage;
  int _page = 0;
  double? _progress;
  bool _saving = false;

  Future<File> _temporary() async {
    final cache = await getTemporaryDirectory();
    final folder = await cache.createTemp('deeplink-file-');
    return File(paths.join(folder.path, 'data'));
  }

  Future<Object?> _loadPreview() async => switch (_format) {
    _Format.text || _Format.markdown => _client.text(),
    _Format.image || _Format.pdf => _fetchPreviewFile(),
    _Format.other => null,
  };

  Future<File> _fetchPreviewFile() async {
    final file = await _temporary();
    try {
      await _client.downloadTo(
        file,
        maxBytes: (_format == _Format.image ? 8 : 32) * 1024 * 1024,
        cancelled: () => !mounted,
      );
      if (!mounted) throw const DshException('预览已关闭。');
      _previewFile = file;
      return file;
    } catch (_) {
      await _remove(file);
      rethrow;
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _progress = null;
    });
    File? file;
    try {
      file = await _temporary();
      await _client.downloadTo(
        file,
        maxBytes: 128 * 1024 * 1024,
        cancelled: () => !mounted,
        progress: (read, total) {
          if (mounted) {
            setState(
              () =>
                  _progress = total == null || total == 0 ? null : read / total,
            );
          }
        },
      );
      if (!mounted) return;
      final saved = await _documents.invokeMethod<bool>('save', {
        'source': file.path,
        'name': _name,
      });
      if (saved == true && mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已保存文件')));
      }
    } catch (error) {
      if (mounted) showHostError(context, error);
    } finally {
      if (file != null) await _remove(file);
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _remove(File file) async {
    try {
      await file.delete();
      await file.parent.delete();
    } catch (_) {}
  }

  Future<Map?> _render(File file, int index) =>
      _documents.invokeMapMethod<String, Object?>('pdfPage', {
        'source': file.path,
        'index': index,
      });

  void _showPage(File file, int index) => setState(() {
    _page = index;
    _pdfPage = _render(file, index);
  });

  @override
  void dispose() {
    final file = _previewFile;
    if (file != null) _remove(file);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        IconButton(
          tooltip: '下载文件',
          icon: const Icon(Icons.download_outlined),
          onPressed: _saving ? null : _save,
        ),
      ],
    ),
    body: Column(
      children: [
        if (_saving) LinearProgressIndicator(value: _progress?.clamp(0, 1)),
        Expanded(
          child: FutureBuilder<Object?>(
            future: _preview,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(child: Text(hostError(snapshot.error!)));
              }
              if (snapshot.data case (final String text, final bool eof)) {
                return ListView(
                  padding: const EdgeInsets.all(18),
                  children: [
                    if (!eof)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 10),
                        child: Text('预览前 250 行'),
                      ),
                    if (_format == _Format.markdown)
                      MessageContent(text)
                    else
                      SelectableText(text),
                  ],
                );
              }
              if (snapshot.data case final File file) {
                if (_format == _Format.image) {
                  return InteractiveViewer(
                    child: Center(
                      child: Image.file(
                        file,
                        cacheWidth: 1800,
                        errorBuilder: (_, _, _) => const Text('无法显示此图片'),
                      ),
                    ),
                  );
                }
                return _pdf(file);
              }
              return Center(
                child: FilledButton.tonalIcon(
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('下载文件'),
                ),
              );
            },
          ),
        ),
      ],
    ),
  );

  Widget _pdf(File file) => FutureBuilder<Map?>(
    future: _pdfPage ??= _render(file, 0),
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Center(child: Text('无法预览此 PDF，可下载后打开。'));
      }
      if (snapshot.data case {
        'bytes': final Uint8List bytes,
        'count': final int count,
      }) {
        return Column(
          children: [
            Expanded(
              child: InteractiveViewer(
                child: Center(child: Image.memory(bytes)),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: '上一页',
                  onPressed: _page == 0
                      ? null
                      : () => _showPage(file, _page - 1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('${_page + 1} / $count'),
                IconButton(
                  tooltip: '下一页',
                  onPressed: _page >= count - 1
                      ? null
                      : () => _showPage(file, _page + 1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ],
        );
      }
      return const Center(child: CircularProgressIndicator());
    },
  );
}
