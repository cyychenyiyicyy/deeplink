import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'pet_library.dart';
import 'pet_perch.dart';
import 'pet_prefs.dart';
import 'pet_settings_page.dart';
import 'pet_sprite.dart';
import 'pet_state.dart';

/// 会话页顶上的宠物层。
///
/// 站在「输入框上方胶囊」的最顶上：谁在上就站谁（胶囊那排还在就站胶囊，
/// 收起来了就站回输入框）。跟着 leader 层走，键盘弹出、胶囊变高时同一帧跟上，
/// 不会慢一帧。
///
/// 页面只告诉它现在是什么状态（[mood]）；气泡、拖动、长按菜单都在这里。
class PetStage extends ConsumerStatefulWidget {
  const PetStage({super.key, required this.mood});

  final PetMood mood;

  @override
  ConsumerState<PetStage> createState() => _PetStageState();
}

class _PetStageState extends ConsumerState<PetStage> {
  PetPerchRegistry? _registry;
  PetPerchSpot? _spot;

  /// 整条对话容器的宽度：宠物就在这个范围里左右走。
  double? _stageWidth;

  /// 拖动过程中的站位（0–1）；松手后落盘再清掉。
  double? _dragPosition;

  /// 「摸一下」临时播的动画。
  PetMood? _tapMood;

  /// 摸一次加一：同一段动画连着摸也要重播。
  int _tapToken = 0;
  Timer? _tapTimer;

  String? _bubble;
  Timer? _bubbleTimer;

  bool _measureScheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = PetPerchScope.maybeOf(context);
    if (registry != _registry) {
      _registry?.removeListener(_measureSoon);
      _registry = registry;
      _registry?.addListener(_measureSoon);
    }
    _measureSoon();
  }

  @override
  void didUpdateWidget(PetStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mood != widget.mood) {
      _followMood(oldWidget.mood, widget.mood);
    }
  }

  @override
  void dispose() {
    _registry?.removeListener(_measureSoon);
    _tapTimer?.cancel();
    _bubbleTimer?.cancel();
    super.dispose();
  }

  /// 状态变了：冒个气泡（安静模式不冒）。
  void _followMood(PetMood from, PetMood to) {
    if (ref.read(petPrefsProvider).value?.quiet ?? false) return;
    switch (to) {
      case PetMood.attention:
        _showBubble('等你确认');
      case PetMood.error:
        _showBubble('出错了');
      case PetMood.idle when from == PetMood.thinking:
        _showBubble('做完了');
      case PetMood.idle:
      case PetMood.thinking:
      case PetMood.happy:
      case PetMood.sleeping:
        break;
    }
  }

  void _showBubble(String text) {
    _bubbleTimer?.cancel();
    setState(() => _bubble = text);
    _bubbleTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _bubble = null);
    });
  }

  void _measureSoon() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      _measure();
    });
  }

  void _measure() {
    if (!mounted) return;
    final stage = context.findRenderObject();
    if (stage is! RenderBox || !stage.hasSize) return;
    final spot = _registry?.topmost(stage);
    final width = stage.size.width;
    if (spot == _spot && width == _stageWidth) return;
    setState(() {
      _spot = spot;
      _stageWidth = width;
    });
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(petPrefsProvider).value;
    final pack = ref.watch(currentPetPackProvider).value;
    final spot = _spot;
    if (prefs == null ||
        !prefs.loaded ||
        !prefs.enabled ||
        pack == null ||
        spot == null) {
      // 没有宠物时整层不存在，页面照旧。
      return const SizedBox.shrink();
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final scale = pack.scaleFor(prefs.bodyHeight, dpr);
    final position = (_dragPosition ?? prefs.position).clamp(0.0, 1.0);
    final mood = _tapMood ?? widget.mood;
    final canTap = pack.hasState(PetMood.happy.name);

    // 左右能走的是**整个对话容器**，不是脚下那条胶囊：0 贴左、1 贴右，
    // 中间任意位置都能停。胶囊只负责高度（脚踩在它的顶边上）。
    final stageWidth = _stageWidth ?? spot.rect.width;
    final petWidth = pack.canvas.width * scale;
    final travel = math.max(0.0, stageWidth - petWidth);
    final petLeft = travel == 0 ? 0.0 : position * travel;
    // follower 的坐标原点是胶囊左上角，换算成相对它的偏移量。
    final leftOffset = petLeft - spot.rect.left;
    // 气泡挂在宠物头上；靠边站的时候把它拉回容器里，别被屏幕切掉。
    const bubbleHalf = 90.0;
    final bubbleCenter = petLeft + petWidth / 2;
    final clampedCenter = stageWidth <= bubbleHalf * 2
        ? stageWidth / 2
        : bubbleCenter.clamp(bubbleHalf, stageWidth - bubbleHalf);
    final bubbleOffset = clampedCenter - spot.rect.left;

    return SizedBox.expand(
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topLeft,
        children: [
          CompositedTransformFollower(
            link: spot.link,
            showWhenUnlinked: false,
            offset: Offset(leftOffset, -pack.baseline * scale),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: canTap ? _tap : null,
              onLongPress: _menu,
              onHorizontalDragStart: _dragStart,
              onHorizontalDragUpdate: (details) =>
                  _dragUpdate(details.delta.dx, travel),
              onHorizontalDragEnd: (_) => _dragEnd(),
              onHorizontalDragCancel: _dragEnd,
              child: PetSprite(
                // 「摸一下」连着点也要重新播：换 key 让精灵从头开始。
                key: ValueKey('pet-$_tapToken'),
                pack: pack,
                mood: mood,
                scale: scale,
                onFinished: _tapMood == null
                    ? null
                    : () {
                        if (mounted) setState(() => _tapMood = null);
                      },
              ),
            ),
          ),
          if (_bubble case final text?)
            CompositedTransformFollower(
              link: spot.link,
              showWhenUnlinked: false,
              targetAnchor: Alignment.topLeft,
              followerAnchor: Alignment.bottomCenter,
              offset: Offset(
                bubbleOffset,
                (pack.contentBox.top - pack.baseline) * scale - 3,
              ),
              child: _Bubble(text: text, onTap: _dismissBubble),
            ),
        ],
      ),
    );
  }

  void _tap() {
    _dismissBubble();
    setState(() {
      _tapMood = PetMood.happy;
      _tapToken++;
    });
    _tapTimer?.cancel();
    // 动画播完会自己回到待机；兜一下：包里的 happy 是循环动画时也能回去。
    _tapTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && _tapMood != null) setState(() => _tapMood = null);
    });
  }

  void _dismissBubble() {
    _bubbleTimer?.cancel();
    if (_bubble != null) setState(() => _bubble = null);
  }

  void _dragStart(DragStartDetails details) {
    _dragPosition = ref.read(petPrefsProvider).value?.position;
  }

  void _dragUpdate(double delta, double travel) {
    if (travel <= 0) return;
    final current = _dragPosition ?? PetPrefs.defaultPosition;
    setState(() => _dragPosition = (current + delta / travel).clamp(0.0, 1.0));
  }

  void _dragEnd() {
    final position = _dragPosition;
    if (position == null) return;
    _dragPosition = null;
    unawaited(ref.read(petPrefsProvider.notifier).setPosition(position));
  }

  Future<void> _menu() async {
    final prefs = ref.read(petPrefsProvider).value ?? const PetPrefs();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              dense: true,
              leading: const Icon(Icons.pets_outlined),
              title: const Text('宠物设置'),
              onTap: () {
                Navigator.of(sheet).pop();
                PetSettingsPage.open(context);
              },
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.format_align_center),
              title: const Text('回到默认位置'),
              onTap: () {
                Navigator.of(sheet).pop();
                unawaited(ref.read(petPrefsProvider.notifier).resetPosition());
              },
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.visibility_off_outlined),
              title: const Text('不显示'),
              onTap: () {
                Navigator.of(sheet).pop();
                unawaited(ref.read(petPrefsProvider.notifier).setPet(noPetId));
              },
            ),
            if (prefs.petId != noPetId) const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }
}

/// 头顶的一句话，点一下收起来。
class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 180),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: ShapeDecoration(
          color: scheme.secondaryContainer,
          shape: const StadiumBorder(),
        ),
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: scheme.onSecondaryContainer, height: 1.25),
        ),
      ),
    );
  }
}
