enum MessageRole { user, assistant }

enum ReplyStatus { complete, generating, stopped, failed }

enum ThinkingEffort {
  none('关闭'),
  low('低'),
  high('高'),
  max('最高');

  const ThinkingEffort(this.label);
  final String label;
}

class ModelOption {
  const ModelOption(this.id, this.name, this.efforts);

  final String id;
  final String name;
  final List<ThinkingEffort> efforts;

  static const defaults = [
    ModelOption('deepseek-flash', 'DeepSeek Flash', ThinkingEffort.values),
    ModelOption('deepseek-v4-pro', 'DeepSeek V4 Pro', ThinkingEffort.values),
  ];
}

class ChatMessage {
  const ChatMessage({
    required this.role,
    this.text = '',
    this.reasoning = '',
    this.status = ReplyStatus.complete,
    this.error = '',
  });

  final MessageRole role;
  final String text;
  final String reasoning;
  final ReplyStatus status;
  final String error;

  ChatMessage copyWith({
    String? text,
    String? reasoning,
    ReplyStatus? status,
    String? error,
  }) {
    return ChatMessage(
      role: role,
      text: text ?? this.text,
      reasoning: reasoning ?? this.reasoning,
      status: status ?? this.status,
      error: error ?? this.error,
    );
  }

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final status = ReplyStatus.values.byName(json['status'] as String);
    return ChatMessage(
      role: MessageRole.values.byName(json['role'] as String),
      text: json['text'] as String,
      reasoning: json['reasoning'] as String? ?? '',
      status: status == ReplyStatus.generating ? ReplyStatus.stopped : status,
      error: json['error'] as String? ?? '',
    );
  }

  Map<String, Object> toJson() => {
    'role': role.name,
    'text': text,
    'reasoning': reasoning,
    'status': status.name,
    'error': error,
  };
}

class ChatSession {
  const ChatSession({
    required this.id,
    required this.updatedAt,
    this.title = '新对话',
    this.modelId = 'deepseek-flash',
    this.effort = ThinkingEffort.none,
    this.draft = '',
    this.messages = const [],
  });

  final String id;
  final DateTime updatedAt;
  final String title;
  final String modelId;
  final ThinkingEffort effort;
  final String draft;
  final List<ChatMessage> messages;

  ChatSession copyWith({
    DateTime? updatedAt,
    String? title,
    String? modelId,
    ThinkingEffort? effort,
    String? draft,
    List<ChatMessage>? messages,
  }) {
    return ChatSession(
      id: id,
      updatedAt: updatedAt ?? this.updatedAt,
      title: title ?? this.title,
      modelId: modelId ?? this.modelId,
      effort: effort ?? this.effort,
      draft: draft ?? this.draft,
      messages: messages ?? this.messages,
    );
  }
}
