import 'dart:async';

import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:deeplink/features/hosts/host_interactions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('approvals and questions answer through \$events/result', () async {
    final calls = <Map<String, Object?>>[];
    final events = StreamController<Object?>.broadcast();
    addTearDown(events.close);
    final link = DshHostConnection(
      origin: Uri.https('example.test'),
      transport: '示例主机',
      call: (endpoint, args) async {
        calls.add({'endpoint': endpoint, ...args});
        return true;
      },
      watch: (endpoint, args) async* {
        expect(endpoint, r'$events');
        yield {
          'type': 'ready',
          'clientId': 'c1',
          'host': {'home': '/h'},
        };
        yield* events.stream;
      },
      close: () async {},
    );
    final interactions = DshHostInteractions(link);
    addTearDown(interactions.dispose);

    final approvals = <HostApproval>[];
    final questions = <HostQuestionRequest>[];
    final approvalSub = interactions.approvals.stream.listen(approvals.add);
    final questionSub = interactions.questions.stream.listen(questions.add);
    addTearDown(approvalSub.cancel);
    addTearDown(questionSub.cancel);

    interactions.start();
    await Future<void>.delayed(Duration.zero);
    expect(interactions.clientId, 'c1');

    events.add({
      'type': 'waterfall',
      'event': 'approval/request',
      'eventId': 'e1',
      'agentId': 's1',
      'request': {
        'toolName': 'bash',
        'callId': 'call-1',
        'reason': '要执行 rm -rf',
      },
    });
    await Future<void>.delayed(Duration.zero);
    expect(approvals.single.toolName, 'bash');
    expect(approvals.single.reason, '要执行 rm -rf');

    await interactions.answerApproval(approvals.single, allow: true);
    expect(calls.last['endpoint'], r'$events/result');
    expect(calls.last['clientId'], 'c1');
    expect(calls.last['eventId'], 'e1');
    expect(calls.last['outcome'], {'kind': 'result', 'value': 'allowed-once'});

    events.add({
      'type': 'waterfall',
      'event': 'user-questions/request',
      'eventId': 'e2',
      'agentId': 's1',
      'request': {
        'questions': [
          {
            'id': 'q1',
            'question': '用哪个方案？',
            'header': '方案',
            'options': [
              {'label': 'A', 'description': '快'},
              {'label': 'B'},
            ],
          },
          {'id': 'q2', 'question': '补充一句', 'options': []},
        ],
      },
    });
    await Future<void>.delayed(Duration.zero);
    final request = questions.single;
    expect(request.questions, hasLength(2));
    expect(request.questions.first.options.first.label, 'A');
    expect(request.questions.first.multiSelect, isFalse);

    await interactions.answerQuestions(request, const [
      HostAnswer(questionId: 'q1', selected: ['A']),
      HostAnswer(questionId: 'q2', custom: '用中文'),
    ]);
    final outcome = calls.last['outcome'] as Map;
    expect(calls.last['eventId'], 'e2');
    expect(calls.last['clientId'], 'c1');
    expect(outcome['kind'], 'result');
    expect(outcome['value'], {
      'answers': [
        {
          'id': 'q1',
          'selected': ['A'],
        },
        {'id': 'q2', 'selected': <String>[], 'custom': '用中文'},
      ],
    });
  });
}
