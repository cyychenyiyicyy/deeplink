import '../search/web_search.dart';

enum MessageRole { user, assistant }

enum ReplyStatus { complete, generating, stopped, failed }

enum ThinkingEffort {
  none('关闭'),
  low('低'),
  medium('中'),
  high('高'),
  max('最高');

  const ThinkingEffort(this.label);
  final String label;
}

class ModelOption {
  const ModelOption(this.id, this.name, this.efforts, {this.contextSize});

  final String id;
  final String name;
  final List<ThinkingEffort> efforts;
  final int? contextSize;

  factory ModelOption.fromJson(Map<String, dynamic> data) => ModelOption(
    data['id'] as String,
    data['name'] as String,
    (data['efforts'] as List)
        .cast<String>()
        .map(ThinkingEffort.values.byName)
        .toList(growable: false),
    contextSize: data['context'] as int?,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'efforts': [for (final effort in efforts) effort.name],
    'context': contextSize,
  };

  static const deepSeekEfforts = [
    ThinkingEffort.none,
    ThinkingEffort.low,
    ThinkingEffort.high,
    ThinkingEffort.max,
  ];

  static const defaults = [
    ModelOption('deepseek-flash', 'DeepSeek Flash', deepSeekEfforts),
    ModelOption('deepseek-v4-pro', 'DeepSeek V4 Pro', deepSeekEfforts),
  ];
}

enum ModelProtocol { openai, anthropic }

class ModelEndpoint {
  const ModelEndpoint(
    this.id,
    this.name,
    this.baseUrl,
    this.protocol, {
    this.catalogId,
    this.manualModel = '',
  });

  final String id;
  final String name;
  final String baseUrl;
  final ModelProtocol protocol;
  final String? catalogId;
  final String manualModel;

  static const deepSeek = ModelEndpoint(
    'deepseek',
    'DeepSeek',
    'https://api.deepseek.com',
    ModelProtocol.openai,
    catalogId: 'deepseek',
  );

  static const openCodeGo = ModelEndpoint(
    'opencode-go',
    'OpenCode Go',
    'https://opencode.ai/inference/go/openai/v1',
    ModelProtocol.openai,
    catalogId: 'opencode-go',
  );

  bool get isOpenCodeGo {
    final uri = Uri.tryParse(baseUrl.trim());
    if (uri == null || uri.scheme != 'https' || uri.host != 'opencode.ai') {
      return false;
    }
    return uri.path.startsWith('/zen/go/') ||
        uri.path.startsWith('/inference/go/');
  }

  Uri url(String resource) {
    final base = Uri.tryParse(baseUrl.trim());
    if (base == null ||
        !const ['https', 'http'].contains(base.scheme) ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment) {
      throw const FormatException('请输入完整的 HTTP 或 HTTPS API 地址。');
    }
    var path = base.path.replaceFirst(RegExp(r'/+$'), '');
    if (isOpenCodeGo &&
        protocol == ModelProtocol.openai &&
        (path == '/zen/go/v1' || path == '/zen/go/v1/chat/completions')) {
      path = '/inference/go/openai/v1';
    }
    final endpoint = protocol == ModelProtocol.anthropic
        ? 'messages'
        : 'chat/completions';
    if (path.endsWith('/$endpoint')) {
      path = path.substring(0, path.length - endpoint.length - 1);
    }
    if (protocol == ModelProtocol.anthropic && path.isEmpty) path = '/v1';
    return base.replace(path: '$path/$resource');
  }

  factory ModelEndpoint.fromJson(Map<String, dynamic> value) => ModelEndpoint(
    value['id'] as String,
    value['name'] as String,
    value['baseUrl'] as String,
    ModelProtocol.values.byName(value['protocol'] as String),
    catalogId: value['catalogId'] as String?,
    manualModel: value['manualModel'] as String? ?? '',
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'baseUrl': baseUrl,
    'protocol': protocol.name,
    'catalogId': catalogId,
    'manualModel': manualModel,
  };
}

class ModelConnection {
  const ModelConnection(this.endpoint, this.models);

  final ModelEndpoint endpoint;
  final List<ModelOption> models;
}

class ChatMessage {
  const ChatMessage({
    required this.role,
    this.text = '',
    this.reasoning = '',
    this.status = ReplyStatus.complete,
    this.error = '',
    this.searches = const [],
    this.images = const [],
  });

  final MessageRole role;
  final String text;
  final String reasoning;
  final ReplyStatus status;
  final String error;
  final List<SearchActivity> searches;

  /// 用户随消息发出去的图片（应用私有目录里的绝对路径）。
  final List<String> images;

  ChatMessage copyWith({
    String? text,
    String? reasoning,
    ReplyStatus? status,
    String? error,
    List<SearchActivity>? searches,
    List<String>? images,
  }) {
    return ChatMessage(
      role: role,
      text: text ?? this.text,
      reasoning: reasoning ?? this.reasoning,
      status: status ?? this.status,
      error: error ?? this.error,
      searches: searches ?? this.searches,
      images: images ?? this.images,
    );
  }

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final status = ReplyStatus.values.byName(json['status'] as String);
    final searches = json['searches'];
    return ChatMessage(
      role: MessageRole.values.byName(json['role'] as String),
      text: json['text'] as String,
      reasoning: json['reasoning'] as String? ?? '',
      status: status == ReplyStatus.generating ? ReplyStatus.stopped : status,
      error: json['error'] as String? ?? '',
      images: switch (json['images']) {
        final List list => [
          for (final item in list)
            if (item is String) item,
        ],
        _ => const [],
      },
      searches: searches is List
          ? searches.map(SearchActivity.parse).nonNulls.toList(growable: false)
          : [?SearchActivity.parse(json['search'])],
    );
  }

  Map<String, Object> toJson() => {
    'role': role.name,
    'text': text,
    'reasoning': reasoning,
    'status': status.name,
    'error': error,
    if (images.isNotEmpty) 'images': [for (final path in images) path],
    if (searches.isNotEmpty)
      'searches': [for (final search in searches) search.toJson()],
  };
}

class ChatSession {
  const ChatSession({
    required this.id,
    required this.updatedAt,
    this.title = '新对话',
    this.providerId = 'deepseek',
    this.modelId = 'deepseek-flash',
    this.effort = ThinkingEffort.none,
    this.draft = '',
    this.searchEnabled = false,
    this.messages = const [],
  });

  final String id;
  final DateTime updatedAt;
  final String title;
  final String providerId;
  final String modelId;
  final ThinkingEffort effort;
  final String draft;
  final bool searchEnabled;
  final List<ChatMessage> messages;

  ChatSession copyWith({
    DateTime? updatedAt,
    String? title,
    String? providerId,
    String? modelId,
    ThinkingEffort? effort,
    String? draft,
    bool? searchEnabled,
    List<ChatMessage>? messages,
  }) {
    return ChatSession(
      id: id,
      updatedAt: updatedAt ?? this.updatedAt,
      title: title ?? this.title,
      providerId: providerId ?? this.providerId,
      modelId: modelId ?? this.modelId,
      effort: effort ?? this.effort,
      draft: draft ?? this.draft,
      searchEnabled: searchEnabled ?? this.searchEnabled,
      messages: messages ?? this.messages,
    );
  }
}
