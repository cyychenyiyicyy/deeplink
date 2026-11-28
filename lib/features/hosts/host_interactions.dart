import 'dart:async';

import 'dsh_client.dart';

/// 主机的「要人回答」请求：权限审批与提问。
///
/// 这两类请求只从 mux 的 `$events` 流来（`session/follow` 里的
/// `approval/asked` 只是审计，没有 eventId，回不了话）。
/// 回话走 `$events/result`：`{clientId, eventId, outcome}`。

class HostApproval {
  const HostApproval({
    required this.eventId,
    required this.sessionId,
    required this.toolName,
    required this.callId,
    required this.reason,
  });

  final String eventId;
  final String sessionId;
  final String toolName;
  final String callId;
  final String reason;

  static HostApproval? parse(Object? value) {
    if (value is! Map) return null;
    final eventId = value['eventId'];
    if (eventId is! String || eventId.isEmpty) return null;
    final request = value['request'] ?? value['args'] ?? value;
    final map = request is Map ? request : const {};
    final display = map['displayReason'];
    final reason =
        map['reason'] ??
        (display is Map ? display['zh'] ?? display['en'] : null) ??
        '';
    return HostApproval(
      eventId: eventId,
      sessionId: '${value['agentId'] ?? value['sessionId'] ?? ''}',
      toolName: '${map['toolName'] ?? map['name'] ?? 'tool'}',
      callId: '${map['callId'] ?? ''}',
      reason: reason is String ? reason : '',
    );
  }
}

class HostQuestionOption {
  const HostQuestionOption(this.label, this.description);
  final String label;
  final String description;

  static HostQuestionOption? parse(Object? value) {
    if (value is String) {
      return value.trim().isEmpty ? null : HostQuestionOption(value.trim(), '');
    }
    if (value is! Map) return null;
    final label = value['label'] ?? value['value'] ?? value['text'];
    if (label is! String || label.trim().isEmpty) return null;
    final description = value['description'];
    return HostQuestionOption(
      label.trim(),
      description is String ? description : '',
    );
  }
}

class HostQuestion {
  const HostQuestion({
    required this.id,
    required this.question,
    this.detail = '',
    this.header = '',
    this.options = const [],
    this.multiSelect = false,
  });

  final String id;
  final String question;
  final String detail;
  final String header;
  final List<HostQuestionOption> options;
  final bool multiSelect;

  static HostQuestion? parse(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final question = value['question'] ?? value['text'] ?? value['title'];
    if (id is! String || question is! String) return null;
    final options = value['options'];
    return HostQuestion(
      id: id,
      question: question,
      detail: value['detail'] is String ? value['detail'] as String : '',
      header: value['header'] is String ? value['header'] as String : '',
      options: options is List
          ? options
                .map(HostQuestionOption.parse)
                .nonNulls
                .toList(growable: false)
          : const [],
      multiSelect: value['multiSelect'] == true || value['multiple'] == true,
    );
  }
}

class HostQuestionRequest {
  const HostQuestionRequest({
    required this.eventId,
    required this.sessionId,
    required this.questions,
  });

  final String eventId;
  final String sessionId;
  final List<HostQuestion> questions;

  static HostQuestionRequest? parse(Object? value) {
    if (value is! Map) return null;
    final eventId = value['eventId'];
    if (eventId is! String || eventId.isEmpty) return null;
    final request = value['request'] ?? value['args'] ?? value;
    final map = request is Map ? request : const {};
    final raw = map['questions'] ?? map['items'];
    final questions = raw is List
        ? raw.map(HostQuestion.parse).nonNulls.toList(growable: false)
        : const <HostQuestion>[];
    if (questions.isEmpty) return null;
    return HostQuestionRequest(
      eventId: eventId,
      sessionId: '${value['agentId'] ?? value['sessionId'] ?? ''}',
      questions: questions,
    );
  }
}

/// 一条答案：`{id, selected: [选项 label], custom?}`。
class HostAnswer {
  const HostAnswer({
    required this.questionId,
    this.selected = const [],
    this.custom = '',
  });
  final String questionId;
  final List<String> selected;
  final String custom;

  Map<String, Object?> toJson() => {
    'id': questionId,
    'selected': selected,
    if (custom.trim().isNotEmpty) 'custom': custom.trim(),
  };
}

class DshHostInteractions {
  DshHostInteractions(this.connection);

  final DshHostConnection connection;

  final approvals = StreamController<HostApproval>.broadcast();
  final questions = StreamController<HostQuestionRequest>.broadcast();
  final connected = StreamController<String>.broadcast();

  StreamSubscription<Object?>? _subscription;
  String? clientId;
  bool _started = false;
  bool _closed = false;
  Timer? _retry;
  int _attempts = 0;

  void start() {
    if (_started || _closed) return;
    _started = true;
    _subscription = connection
        .watch(r'$events', const <String, Object?>{})
        .listen(
          _frame,
          onError: (Object _) => _restart(),
          onDone: _restart,
          cancelOnError: false,
        );
  }

  void _restart() {
    if (_closed) return;
    unawaited(_subscription?.cancel());
    _subscription = null;
    _started = false;
    // 主机可能只是换代了：退避重订阅（1s → 30s），断线不会打得太密。
    _retry?.cancel();
    final delay = Duration(seconds: (1 << _attempts).clamp(1, 30));
    if (_attempts < 5) _attempts++;
    _retry = Timer(delay, () {
      if (!_closed) start();
    });
  }

  void _frame(Object? value) {
    if (value is! Map) return;
    final type = value['type'];
    if (type == 'ready') {
      final id = value['clientId'];
      if (id is String) {
        clientId = id;
        _attempts = 0;
        if (!connected.isClosed) connected.add(id);
      }
      return;
    }
    if (type != 'emit' && type != 'waterfall') return;
    final name = switch (value['event']) {
      final String text => text,
      final Map map => '${map['name'] ?? map['event'] ?? ''}',
      _ => '${value['name'] ?? ''}',
    };
    switch (name) {
      case 'approval/request':
        final approval = HostApproval.parse(value);
        if (approval != null && !approvals.isClosed) approvals.add(approval);
      case 'user-questions/request':
      case 'userQuestions/request':
        final request = HostQuestionRequest.parse(value);
        if (request != null && !questions.isClosed) questions.add(request);
    }
  }

  Future<void> answerApproval(HostApproval approval, {required bool allow}) =>
      _respond(approval.eventId, {
        'kind': 'result',
        'value': allow ? 'allowed-once' : 'rejected',
      });

  /// 「让别人答」：不阻塞，交给主机下一个应答者。
  Future<void> passApproval(HostApproval approval) =>
      _respond(approval.eventId, {'kind': 'next'});

  Future<void> answerQuestions(
    HostQuestionRequest request,
    List<HostAnswer> answers,
  ) => _respond(request.eventId, {
    'kind': 'result',
    'value': {
      'answers': [for (final answer in answers) answer.toJson()],
    },
  });

  Future<void> rejectQuestions(HostQuestionRequest request) =>
      _respond(request.eventId, {
        'kind': 'rejected',
        'error': {
          'name': 'UserQuestionError',
          'message': '用户取消了回答',
          'code': 'ASK_CANCELLED',
        },
      });

  Future<void> _respond(String eventId, Map<String, Object?> outcome) async {
    final id = clientId;
    if (id == null || id.isEmpty) throw const DshException('控制通道还没准备好。');
    for (var attempt = 0; ; attempt++) {
      try {
        await connection.call(r'$events/result', {
          'clientId': id,
          'eventId': eventId,
          'outcome': outcome,
        });
        return;
      } catch (error) {
        final stale =
            error is DshException &&
            error.message.contains('identifies no active event stream');
        if (!stale || attempt >= 2) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
  }

  void dispose() {
    _closed = true;
    _retry?.cancel();
    unawaited(_subscription?.cancel());
    approvals.close();
    questions.close();
    connected.close();
  }
}
