import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../ui/deeplink_ui.dart';
import 'dsh_timeline.dart';

/// 一轮正在跑的时候，主机的「此刻在干嘛」。
///
/// 分组按阶段来：在等模型开口、在想、在写、在跑某个工具。工具再按名字细分，
/// 这样「正在翻文件」和「正在跑命令」就分得开。
enum RunningPhase {
  waiting,
  thinking,
  writing,
  reading,
  editing,
  running,
  searching,
  browsing,
  planning,
  tool,
}

/// 这一轮最后一行在干什么。行是时间线的最后一行，[DshTimelineRow.state] 里
/// 只有工具行会停在 running/streaming。
RunningPhase runningPhaseOf(Iterable<DshTimelineRow> rows) {
  if (rows.isEmpty) return RunningPhase.waiting;
  final last = rows.last;
  switch (last.kind) {
    case DshRowKind.tool:
      // 工具结果已经回来了（detail 有内容）：那是在等模型接着说。
      if (last.detail.trim().isNotEmpty) return RunningPhase.waiting;
      return _phaseForTool(last.title);
    case DshRowKind.assistant:
      if (last.text.trim().isNotEmpty) return RunningPhase.writing;
      if (last.reasoning.trim().isNotEmpty) return RunningPhase.thinking;
      return RunningPhase.thinking;
    case DshRowKind.context:
      return last.state == 'streaming'
          ? RunningPhase.thinking
          : RunningPhase.waiting;
    case DshRowKind.user:
    case DshRowKind.delivery:
    case DshRowKind.notice:
      return RunningPhase.waiting;
  }
}

RunningPhase _phaseForTool(String name) {
  final tool = name.toLowerCase();
  bool has(Set<String> keys) => keys.any(tool.contains);
  if (has({'read', 'view', 'open', 'cat', 'ls', 'list'})) {
    return RunningPhase.reading;
  }
  if (has({'edit', 'write', 'patch', 'apply', 'replace'})) {
    return RunningPhase.editing;
  }
  if (has({'grep', 'find', 'search', 'glob', 'lookup'})) {
    return RunningPhase.searching;
  }
  if (has({'web', 'fetch', 'http', 'curl', 'browser', 'url'})) {
    return RunningPhase.browsing;
  }
  if (has({'plan', 'todo', 'task', 'goal', 'think'})) {
    return RunningPhase.planning;
  }
  if (has({'bash', 'shell', 'exec', 'run', 'command', 'terminal'})) {
    return RunningPhase.running;
  }
  return RunningPhase.tool;
}

/// 每个阶段一组短句。全是自己写的：要短、像人说话、有一点幽默，但别抢戏。
const _phrases = <RunningPhase, List<String>>{
  RunningPhase.waiting: [
    '等模型开口',
    '模型在路上了',
    '在等第一句话',
    '敲了敲模型的门',
    '等它伸个懒腰',
    '它说马上',
    '排个队，轮到它了',
  ],
  RunningPhase.thinking: [
    '正在想',
    '脑子转起来了',
    '让我捋一捋',
    '在想呢，别催',
    '思路加载中',
    '脑内跑马灯',
    '在草稿纸上画',
    '把线索串起来',
    '正在探索外太空',
    '在数据海里潜水',
    '嗯…有点意思',
    '正在搭模型',
    '脑细胞在排队',
    '这题得绕一圈',
  ],
  RunningPhase.writing: ['正在码字', '字一个个往外蹦', '在组织语言', '落笔中', '一句一句写', '马上就要写完了'],
  RunningPhase.reading: ['正在翻文件', '翻开看一眼', '在读那几行', '翻到那一页了', '先看清楚再动手'],
  RunningPhase.editing: ['正在改代码', '落笔改文件', '改一行试试', '把这段换掉', '小手术中'],
  RunningPhase.running: ['正在跑命令', '让命令飞一会儿', '终端里敲敲打打', '命令还在跑', '等这一步跑完'],
  RunningPhase.searching: ['正在翻箱倒柜', '在仓库里找那行字', '找找线索', '挨个看过去', '有点眉目了'],
  RunningPhase.browsing: ['上网翻翻', '正在查资料', '出去看一眼', '把网页抓回来'],
  RunningPhase.planning: ['正在排步骤', '先列个清单', '把活拆小一点', '想好顺序再动手'],
  RunningPhase.tool: ['正在干活', '手上忙着', '动用工具中', '借个铲子挖一挖'],
};

/// 时间点的小彩蛋：偶尔出现在「思考」里，别一直刷。
const _lateNight = ['夜深了，还在折腾', '半夜的代码最香', '小心头发'];

const _earlyMorning = ['早，开工', '天刚亮就开始', '先喝口水再说'];

/// 挑一句。[random] 传进来方便测试；[now] 决定要不要冒时间彩蛋。
String runningPhrase(RunningPhase phase, math.Random random, {DateTime? now}) {
  if (phase == RunningPhase.thinking && now != null && random.nextInt(6) == 0) {
    final hour = now.hour;
    final pool = hour >= 0 && hour < 5
        ? _lateNight
        : hour >= 5 && hour < 8
        ? _earlyMorning
        : null;
    if (pool != null) return pool[random.nextInt(pool.length)];
  }
  final pool = _phrases[phase]!;
  return pool[random.nextInt(pool.length)];
}

/// 输入框上方那行「它在干嘛」：一个呼吸点 + 一句话，每隔几秒换一句。
///
/// 阶段一变立刻换（不用等计时器），同一阶段里 6–10 秒换一次，换的时候淡入淡出。
class RunningStatusLine extends StatefulWidget {
  const RunningStatusLine({super.key, required this.phase});

  final RunningPhase phase;

  @override
  State<RunningStatusLine> createState() => _RunningStatusLineState();
}

class _RunningStatusLineState extends State<RunningStatusLine> {
  final _random = math.Random();
  late String _text = runningPhrase(widget.phase, _random, now: DateTime.now());
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(RunningStatusLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.phase != widget.phase) {
      _timer?.cancel();
      setState(() {
        _text = runningPhrase(widget.phase, _random, now: DateTime.now());
      });
      _schedule();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _schedule() {
    _timer?.cancel();
    // 6–10 秒换一句：够看两眼，又不至于像幻灯片。
    final wait = Duration(milliseconds: 6000 + _random.nextInt(4000));
    _timer = Timer(wait, () {
      if (!mounted) return;
      setState(() {
        _text = runningPhrase(widget.phase, _random, now: DateTime.now());
      });
      _schedule();
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 12, 2),
      child: Row(
        children: [
          const DlStatusDot(size: 6),
          const SizedBox(width: 6),
          Flexible(
            child: AnimatedSwitcher(
              duration: DlMotion.of(context, DlMotion.quick),
              switchInCurve: DlMotion.std,
              switchOutCurve: DlMotion.std,
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.centerLeft,
                children: [...previous, ?current],
              ),
              child: Text(
                _text,
                key: ValueKey(_text),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
