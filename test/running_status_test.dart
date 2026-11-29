import 'dart:math';

import 'package:deeplink/features/hosts/dsh_timeline.dart';
import 'package:deeplink/features/hosts/running_status.dart';
import 'package:flutter_test/flutter_test.dart';

DshTimelineRow _row(
  DshRowKind kind, {
  String title = '',
  String text = '',
  String reasoning = '',
  String detail = '',
  String state = '',
}) => DshTimelineRow(
  id: '$kind',
  kind: kind,
  turn: '1',
  title: title,
  text: text,
  reasoning: reasoning,
  detail: detail,
  state: state,
);

void main() {
  test('阶段跟着最后一行走', () {
    expect(runningPhaseOf(const []), RunningPhase.waiting);

    // 在跑一个工具：按工具名分工种。
    expect(
      runningPhaseOf([_row(DshRowKind.tool, title: 'read', state: 'running')]),
      RunningPhase.reading,
    );
    expect(
      runningPhaseOf([_row(DshRowKind.tool, title: 'edit', state: 'running')]),
      RunningPhase.editing,
    );
    expect(
      runningPhaseOf([_row(DshRowKind.tool, title: 'bash', state: 'running')]),
      RunningPhase.running,
    );
    expect(
      runningPhaseOf([_row(DshRowKind.tool, title: 'grep', state: 'running')]),
      RunningPhase.searching,
    );
    expect(
      runningPhaseOf([_row(DshRowKind.tool, title: 'web_fetch')]),
      RunningPhase.browsing,
    );
    expect(
      runningPhaseOf([_row(DshRowKind.tool, title: 'todo')]),
      RunningPhase.planning,
    );
    expect(
      runningPhaseOf([_row(DshRowKind.tool, title: 'mystery')]),
      RunningPhase.tool,
    );

    // 工具结果回来了：那是在等模型接着说。
    expect(
      runningPhaseOf([
        _row(
          DshRowKind.tool,
          title: 'read',
          detail: '3 files',
          state: 'running',
        ),
      ]),
      RunningPhase.waiting,
    );

    // 助手正在流式：有正文=在写，只有思考=在想。
    expect(
      runningPhaseOf([
        _row(DshRowKind.assistant, text: '正在输出', state: 'streaming'),
      ]),
      RunningPhase.writing,
    );
    expect(
      runningPhaseOf([
        _row(DshRowKind.assistant, reasoning: '想一想', state: 'streaming'),
      ]),
      RunningPhase.thinking,
    );
  });

  test('每个阶段都有话说，而且各不相同', () {
    final random = Random(7);
    for (final phase in RunningPhase.values) {
      final samples = {
        for (var i = 0; i < 40; i++)
          runningPhrase(phase, random, now: DateTime(2026, 11, 29, 14)),
      };
      expect(samples, isNotEmpty, reason: '$phase');
      expect(samples.every((line) => line.trim().isNotEmpty), isTrue);
      // 一个阶段里至少要有几句能换着说，别只有一句。
      expect(samples.length, greaterThan(2), reason: '$phase 的文案太少');
    }
    // 不同阶段的池子不共用（同一句话不会到处出现）。
    final thinking = {
      for (var i = 0; i < 200; i++)
        runningPhrase(
          RunningPhase.thinking,
          random,
          now: DateTime(2026, 11, 29, 14),
        ),
    };
    final writing = {
      for (var i = 0; i < 200; i++)
        runningPhrase(
          RunningPhase.writing,
          random,
          now: DateTime(2026, 11, 29, 14),
        ),
    };
    expect(thinking.intersection(writing), isEmpty);
  });

  test('深夜有彩蛋', () {
    final random = Random(3);
    final lines = {
      for (var i = 0; i < 300; i++)
        runningPhrase(
          RunningPhase.thinking,
          random,
          now: DateTime(2026, 11, 29, 2),
        ),
    };
    expect(lines.any((line) => line.contains('夜')), isTrue);
    // 白天不该冒出深夜的句子。
    final daytime = {
      for (var i = 0; i < 300; i++)
        runningPhrase(
          RunningPhase.thinking,
          random,
          now: DateTime(2026, 11, 29, 14),
        ),
    };
    expect(daytime.any((line) => line.contains('夜')), isFalse);
  });
}
