import 'dart:convert';

import '../chat_models.dart';

/// DeepSeek 官方导出包的格式版本（`manifest.json` 里的 `export_format_version`）。
const deepseekExportFormatVersion = 3;

/// 包不对（不是官方导出、版本不对、结构坏）。
class DeepSeekArchiveException implements Exception {
  const DeepSeekArchiveException(this.message);

  final String message;

  @override
  String toString() => 'DeepSeekArchiveException($message)';
}

/// `chat_sessions/{id}.json` 里的一条消息（消息树的节点）。
class DeepSeekMessage {
  DeepSeekMessage({
    required this.id,
    required this.parentId,
    required this.isUser,
    required this.status,
    required this.searchEnabled,
    required this.fragments,
  });

  final int id;
  final int? parentId;
  final bool isUser;
  final String status;
  final bool searchEnabled;
  final List<Map<String, Object?>> fragments;

  /// 用户的提问正文。
  String get request => _join('REQUEST');

  /// 模型的回答正文。
  String get response => _join('RESPONSE');

  /// 服务端模板（过载、过滤、超长提示）。
  String get template => _join('TEMPLATE_RESPONSE');

  /// 思考过程。
  String get reasoning {
    final parts = [
      for (final fragment in fragments)
        if (fragment['type'] == 'THINK')
          if (fragment['content'] case final String text when text.isNotEmpty)
            text,
    ];
    return parts.join('\n\n');
  }

  /// 这条消息引用到的图片条目名（`FILE.export_path`）。
  List<String> get imagePaths {
    final paths = <String>[];
    for (final fragment in fragments) {
      if (fragment['type'] != 'FILE') continue;
      final files = fragment['files'];
      if (files is! List) continue;
      for (final file in files) {
        if (file is! Map) continue;
        if (file['is_image'] != true) continue;
        final path = file['export_path'];
        if (path is String && path.isNotEmpty) paths.add(path);
      }
    }
    return paths;
  }

  /// 非图片附件的名字（官方包只带元数据，本体不在里面）。
  List<String> get otherFileNames {
    final names = <String>[];
    for (final fragment in fragments) {
      if (fragment['type'] != 'FILE') continue;
      final files = fragment['files'];
      if (files is! List) continue;
      for (final file in files) {
        if (file is! Map || file['is_image'] == true) continue;
        final name = file['file_name'];
        if (name is String && name.isNotEmpty) names.add(name);
      }
    }
    return names;
  }

  String _join(String type) {
    final parts = [
      for (final fragment in fragments)
        if (fragment['type'] == type)
          if (fragment['content'] case final String text when text.isNotEmpty)
            text,
    ];
    return parts.join('\n\n');
  }
}

/// `chat_sessions/{id}.json`。
class DeepSeekSessionFile {
  DeepSeekSessionFile({
    required this.id,
    required this.title,
    required this.currentMessageId,
    required this.updatedAt,
    required this.messages,
  });

  final String id;
  final String? title;
  final int currentMessageId;
  final DateTime updatedAt;
  final List<DeepSeekMessage> messages;

  /// 整个会话里声明过的非图片附件名（官方包只带元数据，原件不在包里）。
  Iterable<String> get otherFileNames =>
      messages.expand((message) => message.otherFileNames);

  /// 当前分支上从头到尾的消息。
  ///
  /// 官方规则：`current_message_id` 决定当前分支；父消息 ID 小于子消息 ID，角色交替，
  /// 根是提问。`current_message_id` 对不上时退到「ID 最大的那条叶子」。
  List<DeepSeekMessage> linearBranch() {
    final byId = {for (final message in messages) message.id: message};
    var current = byId[currentMessageId];
    if (current == null) {
      if (messages.isEmpty) return const [];
      current = messages.reduce((a, b) => a.id >= b.id ? a : b);
    }
    final chain = <DeepSeekMessage>[];
    final seen = <int>{};
    while (current != null && seen.add(current.id)) {
      chain.add(current);
      final parentId = current.parentId;
      current = parentId == null ? null : byId[parentId];
    }
    return chain.reversed.toList(growable: false);
  }

  /// 标题：包里的标题，没有就用第一个提问的头几个字。
  String get displayTitle {
    final given = title?.trim();
    if (given != null && given.isNotEmpty) return given;
    for (final message in linearBranch()) {
      final text = message.request.trim();
      if (text.isEmpty) continue;
      final flat = text.replaceAll(RegExp(r'\s+'), ' ');
      final chars = flat.runes.toList();
      return chars.length <= 24
          ? flat
          : '${String.fromCharCodes(chars.take(24))}…';
    }
    return '导入的对话';
  }

  /// 变成 App 里的本地会话。[imagePaths] 是 `export_path` → 本地图片路径。
  ChatSession toChatSession(Map<String, String> imagePaths) {
    final branch = linearBranch();
    final messages = <ChatMessage>[];
    for (final message in branch) {
      final images = [for (final path in message.imagePaths) ?imagePaths[path]];
      if (message.isUser) {
        final text = message.request;
        if (text.trim().isEmpty && images.isEmpty) continue;
        messages.add(
          ChatMessage(
            role: MessageRole.user,
            text: text,
            images: images,
            /* 用户消息没有状态 */
          ),
        );
        continue;
      }
      final template = message.template;
      final status = _statusOf(message.status, template.isNotEmpty);
      final text = template.isNotEmpty ? template : message.response;
      if (text.trim().isEmpty &&
          message.reasoning.trim().isEmpty &&
          images.isEmpty) {
        continue;
      }
      messages.add(
        ChatMessage(
          role: MessageRole.assistant,
          text: text,
          reasoning: message.reasoning,
          status: status,
          error: status == ReplyStatus.failed && template.isNotEmpty
              ? template
              : '',
          images: images,
        ),
      );
    }
    // 联网开关记在发起那条提问上，取分支里最后一条提问的。
    final lastUser = branch.lastWhere(
      (message) => message.isUser,
      orElse: () => branch.last,
    );
    final searchEnabled = lastUser.searchEnabled;
    return ChatSession(
      id: id,
      title: displayTitle,
      updatedAt: updatedAt,
      searchEnabled: searchEnabled,
      messages: messages,
    );
  }

  static ReplyStatus _statusOf(String status, bool templated) {
    if (templated) return ReplyStatus.failed;
    return switch (status) {
      'FINISHED' => ReplyStatus.complete,
      'WIP' || 'INCOMPLETE' => ReplyStatus.stopped,
      // FAILED / CONTEXT_LENGTH_EXCEEDED / TIMEOUT / CONTENT_FILTER / 未知
      _ => ReplyStatus.failed,
    };
  }
}

/// 解析 `manifest.json`，顺便校验版本。
void parseDeepSeekManifest(Object? json) {
  if (json is! Map) {
    throw const DeepSeekArchiveException(
      'manifest.json 不是对象，不像 DeepSeek 导出的包。',
    );
  }
  final version = json['export_format_version'];
  if (version == null) {
    throw const DeepSeekArchiveException(
      'manifest.json 里没有 export_format_version，不像 DeepSeek 导出的包。',
    );
  }
  if (version != deepseekExportFormatVersion) {
    throw DeepSeekArchiveException(
      '这个包是 DeepSeek 导出格式 v$version，App 目前只认 v$deepseekExportFormatVersion。',
    );
  }
}

/// 解析 `chat_sessions/{id}.json`。
DeepSeekSessionFile parseDeepSeekSession(Object? json) {
  if (json is! Map) {
    throw const DeepSeekArchiveException('会话文件不是对象。');
  }
  final id = json['id'];
  if (id is! String || id.isEmpty) {
    throw const DeepSeekArchiveException('会话文件没有 id。');
  }
  final messages = <DeepSeekMessage>[];
  final rawMessages = json['messages'];
  if (rawMessages is List) {
    for (final item in rawMessages) {
      if (item is! Map) continue;
      final messageId = item['id'];
      if (messageId is! num) continue;
      messages.add(
        DeepSeekMessage(
          id: messageId.toInt(),
          parentId: switch (item['parent_id']) {
            final num parent => parent.toInt(),
            _ => null,
          },
          isUser: item['role'] == 'USER',
          status: '${item['status'] ?? ''}',
          searchEnabled: item['search_enabled'] == true,
          fragments: [
            for (final fragment in (item['fragments'] as List? ?? const []))
              if (fragment is Map)
                {
                  for (final entry in fragment.entries)
                    '${entry.key}': entry.value,
                },
          ],
        ),
      );
    }
  }
  if (messages.isEmpty) {
    throw DeepSeekArchiveException('会话 $id 里没有消息。');
  }
  return DeepSeekSessionFile(
    id: id,
    title: switch (json['title']) {
      final String title => title,
      _ => null,
    },
    currentMessageId: switch (json['current_message_id']) {
      final num value => value.toInt(),
      _ => messages.last.id,
    },
    updatedAt: _time(json['updated_at']) ?? DateTime.now(),
    messages: messages,
  );
}

/// `chat_session_index.json`：会话列表（标题、时间、顺序）。
List<({String id, String? title, DateTime? updatedAt})> parseDeepSeekIndex(
  Object? json,
) {
  final list = json is List
      ? json
      : json is Map
      ? json['sessions']
      : null;
  if (list is! List) return const [];
  return [
    for (final item in list)
      if (item is Map && item['id'] is String)
        (
          id: item['id'] as String,
          title: switch (item['title']) {
            final String title => title,
            _ => null,
          },
          updatedAt: _time(item['updated_at']),
        ),
  ];
}

DateTime? _time(Object? value) {
  if (value is! String || value.isEmpty) return null;
  return DateTime.tryParse(value)?.toLocal();
}

/// 会话文件名 `<id>.json` → id。
String? sessionIdFromEntry(String name) {
  const prefix = 'chat_sessions/';
  if (!name.startsWith(prefix) || !name.endsWith('.json')) return null;
  final middle = name.substring(prefix.length, name.length - 5);
  if (middle.isEmpty || middle.contains('/')) return null;
  return middle;
}

/// 图片条目 `chat_sessions/{id}_files/xxx.png` → 会话 id。
String? sessionIdFromFile(String name) {
  const prefix = 'chat_sessions/';
  if (!name.startsWith(prefix) || !name.contains('_files/')) return null;
  final rest = name.substring(prefix.length);
  final cut = rest.indexOf('_files/');
  if (cut <= 0) return null;
  return rest.substring(0, cut);
}

const _imageExtensions = ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'];

bool looksLikeImage(String name) {
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return false;
  return _imageExtensions.contains(name.substring(dot + 1).toLowerCase());
}

/// 给图片一个安全的文件名。
String safeFileName(String name) {
  final base = name.split('/').last;
  final cleaned = base.replaceAll(RegExp(r'[^\w.\-]+'), '_');
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') return 'image';
  return cleaned.length <= 120
      ? cleaned
      : cleaned.substring(cleaned.length - 120);
}

/// 解 JSON 的小工具（交给调用方决定错误文案）。
Object? decodeJsonBytes(List<int> bytes) => jsonDecode(utf8.decode(bytes));
