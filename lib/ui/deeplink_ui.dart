import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Deeplink 的界面 token。
///
/// 只有一处定义，页面里不要再写字号、圆角、时长的字面量。
/// 口径参考 dsh-Go（MIT）的 `AppType` / `AppShape` / `AppMotion`，
/// 但整体收小一档：手机阅读为主，信息密度优先。

/// 间距阶梯（4 的倍数为主）。
abstract final class DlSpace {
  static const xxs = 2.0;
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const xxl = 24.0;
  static const xxxl = 32.0;

  /// 页面左右留白。
  static const gutter = 16.0;

  /// 同一轮内部（工具行 ↔ 正文）。
  static const inTurn = 8.0;

  /// 换轮。
  static const betweenTurns = 22.0;

  /// 正文最大阅读宽度。
  static const readingWidth = 760.0;
}

/// 圆角词汇：五档 + 胶囊。
abstract final class DlShape {
  static const xs = 6.0;
  static const sm = 10.0;
  static const md = 14.0;
  static const lg = 18.0;
  static const xl = 26.0;

  static const radiusXs = BorderRadius.all(Radius.circular(xs));
  static const radiusSm = BorderRadius.all(Radius.circular(sm));
  static const radiusMd = BorderRadius.all(Radius.circular(md));
  static const radiusLg = BorderRadius.all(Radius.circular(lg));
  static const radiusXl = BorderRadius.all(Radius.circular(xl));

  /// 卡片 / 代码井。
  static const card = radiusMd;

  /// 用户气泡。
  static const bubble = radiusLg;

  /// 输入条 / 对话框。
  static const composer = radiusXl;

  /// 胶囊（半圆端头）。
  static const pill = StadiumBorder();
}

/// 动效 token：安静、短、跟手。
abstract final class DlMotion {
  /// 按压缩放。
  static const press = Duration(milliseconds: 90);

  /// 淡入淡出、图标交叉切换。
  static const quick = Duration(milliseconds: 160);

  /// 列表项进出、小折叠。
  static const standard = Duration(milliseconds: 240);

  /// 大块折叠展开（工具详情、思考块）。
  static const collapse = Duration(milliseconds: 280);

  /// 页面级过场、抽屉落位。
  static const emphasized = Duration(milliseconds: 340);

  /// 运行中呼吸点周期。
  static const breath = Duration(milliseconds: 2400);

  static const std = Curves.easeInOutCubic;

  /// 进场：快出慢停。
  static const enter = Cubic(0.06, 0.72, 0.12, 1);

  /// 退场：慢起快走。
  static const exit = Cubic(0.3, 0, 0.82, 0.12);

  /// 跟手后落位。
  static const glide = Cubic(0.32, 0.72, 0, 1);

  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// 系统要求「移除动画」时返回 0。
  static Duration of(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;
}

/// 字体。
///
/// 中文只靠 400 / 600 两档字重 + 字号 + 颜色分层（AOSP 只有 Regular，
/// w500 会被就近映射回去，看不出差别）。
abstract final class DlType {
  /// 聊天正文基准字号。整体比默认的 16 小一档，比较耐看；
  /// 用户可在「设置 → 外观 → 对话字号」里按倍数放大。
  static const chatBase = 15.0;

  static TextStyle chatBody(
    BuildContext context, {
    double scale = 1,
    double? height,
    Color? color,
  }) {
    final base = Theme.of(context).textTheme.bodyLarge;
    return TextStyle(
      fontSize: chatBase * scale,
      height: height ?? 1.62,
      fontWeight: FontWeight.w400,
      color: color ?? Theme.of(context).colorScheme.onSurface,
      leadingDistribution: TextLeadingDistribution.even,
      fontFamily: base?.fontFamily,
    );
  }

  static TextStyle mono({
    double size = 12.5,
    Color? color,
    FontWeight? weight,
    double height = 1.5,
  }) => TextStyle(
    fontFamily: 'monospace',
    fontSize: size,
    height: height,
    color: color,
    fontWeight: weight,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// 分区小标题（「置顶」「今天」）。
  static TextStyle eyebrow(Color color) => TextStyle(
    fontSize: 11.5,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.8,
    height: 1.35,
    color: color,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// Material 3 字阶，整体收一档。
  static const textTheme = TextTheme(
    displaySmall: TextStyle(
      fontSize: 26,
      fontWeight: FontWeight.w300,
      height: 1.25,
    ),
    headlineMedium: TextStyle(
      fontSize: 21,
      fontWeight: FontWeight.w600,
      height: 1.3,
    ),
    headlineSmall: TextStyle(
      fontSize: 18,
      fontWeight: FontWeight.w600,
      height: 1.35,
    ),
    titleLarge: TextStyle(
      fontSize: 17,
      fontWeight: FontWeight.w600,
      height: 1.4,
    ),
    titleMedium: TextStyle(
      fontSize: 15.5,
      fontWeight: FontWeight.w600,
      height: 1.4,
    ),
    titleSmall: TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
      height: 1.4,
    ),
    bodyLarge: TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w400,
      height: 1.6,
    ),
    bodyMedium: TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w400,
      height: 1.5,
    ),
    bodySmall: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w400,
      height: 1.45,
    ),
    labelLarge: TextStyle(
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
      height: 1.35,
    ),
    labelMedium: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      height: 1.3,
    ),
    labelSmall: TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w400,
      height: 1.3,
    ),
  );
}

/// 对话字号倍数（设置里可改，默认 1）。
class DlTypeScale extends InheritedWidget {
  const DlTypeScale({super.key, required this.chatScale, required super.child});

  final double chatScale;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DlTypeScale>()?.chatScale ?? 1;

  @override
  bool updateShouldNotify(DlTypeScale oldWidget) =>
      oldWidget.chatScale != chatScale;
}

/// 分区小标题。
class DlSectionLabel extends StatelessWidget {
  const DlSectionLabel(this.text, {super.key, this.padding});

  final String text;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding ?? const EdgeInsets.fromLTRB(10, 14, 10, 4),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: DlType.eyebrow(Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}

/// 状态点：运行中呼吸，其余静止。
class DlStatusDot extends StatefulWidget {
  const DlStatusDot({
    super.key,
    this.color,
    this.size = 7,
    this.running = true,
  });

  final Color? color;
  final double size;

  /// 为 false 时只画一个静止的点（未读）。
  final bool running;

  @override
  State<DlStatusDot> createState() => _DlStatusDotState();
}

class _DlStatusDotState extends State<DlStatusDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: DlMotion.breath,
  );

  @override
  void initState() {
    super.initState();
    if (widget.running) _controller.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(DlStatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.running && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!widget.running && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 1;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    final dot = Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
    if (!widget.running) return dot;
    return FadeTransition(
      opacity: Tween<double>(
        begin: 0.35,
        end: 1,
      ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut)),
      child: dot,
    );
  }
}

/// 胶囊按钮（筛选 / 工作区 / 模型）。
class DlCapsule extends StatelessWidget {
  const DlCapsule({
    super.key,
    required this.label,
    this.icon,
    this.trailingIcon,
    this.selected = false,
    this.onTap,
    this.dense = false,
  });

  final String label;
  final IconData? icon;
  final IconData? trailingIcon;
  final bool selected;
  final VoidCallback? onTap;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final content = selected
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          customBorder: DlShape.pill,
          child: AnimatedContainer(
            duration: DlMotion.of(context, DlMotion.quick),
            curve: DlMotion.std,
            height: dense ? 28 : 32,
            padding: EdgeInsets.symmetric(horizontal: dense ? 9 : 11),
            decoration: ShapeDecoration(
              color: selected
                  ? scheme.secondaryContainer
                  : scheme.onSurface.withValues(alpha: 0.05),
              shape: DlShape.pill,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: dense ? 13 : 14, color: content),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: content, fontSize: dense ? 11.5 : 12),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 高度动画的展开容器（折叠详情、推送式展开）。
class DlReveal extends StatelessWidget {
  const DlReveal({
    super.key,
    required this.expanded,
    required this.child,
    this.duration,
    this.alignment = Alignment.topCenter,
  });

  final bool expanded;
  final Widget child;
  final Duration? duration;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: AnimatedSize(
      duration: DlMotion.of(context, duration ?? DlMotion.collapse),
      curve: DlMotion.std,
      alignment: alignment,
      child: AnimatedSwitcher(
        duration: DlMotion.of(context, DlMotion.quick),
        child: expanded
            ? child
            : const SizedBox(width: double.infinity, height: 0),
      ),
    ),
  );
}

/// 回到会话最底部的悬浮键：往上翻历史时出现，点一下回到底部并继续跟随。
///
/// 放在消息列表右下角（`Positioned` 里用），不抢输入框的位置。
class DlScrollToBottom extends StatelessWidget {
  const DlScrollToBottom({
    super.key,
    required this.visible,
    required this.onTap,
  });

  final bool visible;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final duration = DlMotion.of(context, DlMotion.quick);
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: duration,
        child: AnimatedScale(
          scale: visible ? 1 : 0.86,
          duration: duration,
          curve: DlMotion.glide,
          child: Tooltip(
            message: '回到底部',
            child: Material(
              color: scheme.surfaceContainerHigh,
              elevation: 1.5,
              shadowColor: scheme.shadow.withValues(alpha: 0.18),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: visible ? onTap : null,
                child: SizedBox.square(
                  dimension: 38,
                  child: Icon(
                    Icons.arrow_downward_rounded,
                    size: 19,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 首次出现时淡入 + 轻微上移。
class DlFadeIn extends StatefulWidget {
  const DlFadeIn({super.key, required this.child, this.delay = Duration.zero});

  final Widget child;
  final Duration delay;

  @override
  State<DlFadeIn> createState() => _DlFadeInState();
}

class _DlFadeInState extends State<DlFadeIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.delay == Duration.zero) {
      _controller.forward();
    } else {
      _timer = Timer(widget.delay, () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (DlMotion.reduced(context)) return widget.child;
    final curved = CurvedAnimation(parent: _controller, curve: DlMotion.enter);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.035),
          end: Offset.zero,
        ).animate(curved),
        child: widget.child,
      ),
    );
  }
}

/// 按下轻微缩小，松手弹回。
class DlPressable extends StatefulWidget {
  const DlPressable({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<DlPressable> createState() => _DlPressableState();
}

class _DlPressableState extends State<DlPressable> {
  bool _down = false;

  void _set(bool value) {
    if (widget.onTap == null || _down == value) return;
    setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTapDown: (_) => _set(true),
    onTapCancel: () => _set(false),
    onTapUp: (_) => _set(false),
    onTap: widget.onTap,
    child: AnimatedScale(
      scale: _down ? 0.97 : 1,
      duration: DlMotion.of(context, DlMotion.press),
      curve: DlMotion.glide,
      child: widget.child,
    ),
  );
}

/// 列表里的一行（会话、文件）：44 高，左内边距 10，右 10。
class DlRow extends StatelessWidget {
  const DlRow({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.height = 44,
    this.padding = const EdgeInsets.symmetric(horizontal: 10),
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final double height;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      container: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: DlShape.radiusMd,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: selected ? 1 : 0),
            duration: DlMotion.of(context, DlMotion.quick),
            curve: DlMotion.std,
            builder: (context, t, child) => Ink(
              decoration: BoxDecoration(
                color: scheme.secondaryContainer.withValues(alpha: 0.55 * t),
                borderRadius: DlShape.radiusMd,
              ),
              height: height,
              padding: padding,
              child: child,
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
