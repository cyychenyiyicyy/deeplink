import 'package:material_ui/material_ui.dart';

/// 宠物能站的地方。
enum PetPerchKind {
  /// 输入框（或只读时替代它的那一条）：兜底。
  composer,

  /// 输入框上方那排设置胶囊。
  capsule,

  /// 状态条 / 提示条。
  banner,
}

/// 一个落点，[rect] 是它在舞台坐标里的位置。
@immutable
class PetPerchSpot {
  const PetPerchSpot(this.perch, this.rect);

  final PetPerchState perch;
  final Rect rect;

  PetPerchKind get kind => perch.widget.kind;
  LayerLink get link => perch.link;

  @override
  bool operator ==(Object other) =>
      other is PetPerchSpot && other.perch == perch && other.rect == rect;

  @override
  int get hashCode => Object.hash(perch, rect);
}

/// 一页里的所有落点。
///
/// 会话页把输入框和输入框上方那排胶囊分别包进 [PetPerch]，宠物层从这里拿到
/// 它们的位置，站到「看得见的最上面那一层」的顶边上——胶囊在就站胶囊，胶囊
/// 收起来了就站回输入框。
class PetPerchRegistry extends ChangeNotifier {
  final List<PetPerchState> _perches = [];

  /// 页面里所有在树上的落点，有尺寸的才算。
  List<PetPerchSpot> spotsIn(RenderBox reference) => [
    for (final perch in _perches)
      if (perch.widget.active)
        if (perch.rectIn(reference) case final rect?) PetPerchSpot(perch, rect),
  ];

  /// 最靠上的那个落点（没有落点返回 null）。
  PetPerchSpot? topmost(RenderBox reference) {
    PetPerchSpot? best;
    for (final spot in spotsIn(reference)) {
      if (best == null || spot.rect.top < best.rect.top) best = spot;
    }
    return best;
  }

  void _add(PetPerchState perch) {
    _perches.add(perch);
    notifyListeners();
  }

  void _remove(PetPerchState perch) {
    _perches.remove(perch);
    notifyListeners();
  }

  void _changed() => notifyListeners();
}

/// 把 [registry] 放到页面顶上，下面的 [PetPerch] 都报给它。
class PetPerchScope extends InheritedWidget {
  const PetPerchScope({
    super.key,
    required this.registry,
    required super.child,
  });

  final PetPerchRegistry registry;

  static PetPerchRegistry? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PetPerchScope>()?.registry;

  @override
  bool updateShouldNotify(PetPerchScope old) => old.registry != registry;
}

/// [box] 在 [reference] 的坐标里占哪一块。
///
/// 落点和宠物层是同一个 Stack 的兄弟节点，彼此没有祖先关系，所以两边都换算到
/// 全局坐标再相减——不能用 `localToGlobal(..., ancestor: reference)`。
Rect? _rectOf(BuildContext context, RenderBox reference) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  if (box.size.shortestSide < 1) return null;
  if (!reference.attached || !reference.hasSize) return null;
  try {
    final topLeft =
        box.localToGlobal(Offset.zero) - reference.localToGlobal(Offset.zero);
    return topLeft & box.size;
  } on Object {
    // 不在同一片坐标里（被 GlobalKey 挪走了）：这一帧不算落点。
    return null;
  }
}

/// 一个宠物能站的地方。[active] 为 false 时是正在退场的那一帧。
class PetPerch extends StatefulWidget {
  const PetPerch({
    super.key,
    required this.kind,
    this.active = true,
    required this.child,
  });

  final PetPerchKind kind;
  final bool active;
  final Widget child;

  @override
  State<PetPerch> createState() => PetPerchState();
}

class PetPerchState extends State<PetPerch> {
  final link = LayerLink();
  PetPerchRegistry? _registry;

  Rect? rectIn(RenderBox reference) => _rectOf(context, reference);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final registry = PetPerchScope.maybeOf(context);
    if (registry == _registry) return;
    _registry?._remove(this);
    _registry = registry;
    registry?._add(this);
  }

  @override
  void didUpdateWidget(PetPerch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active || oldWidget.kind != widget.kind) {
      _registry?._changed();
    }
  }

  @override
  void dispose() {
    _registry?._remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 没有宠物层（设置页预览、别的页面）时原样透传，不多加一层。
    if (_registry == null) return widget.child;
    return CompositedTransformTarget(link: link, child: widget.child);
  }
}
