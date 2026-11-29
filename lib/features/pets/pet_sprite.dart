import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import 'pet_pack.dart';
import 'pet_state.dart';

/// 宠物表的解码缓存。
///
/// 一只宠物的同一张表只解一次；换宠物、进设置页来回切也复用。图不大
/// （一张表几十到几百 KB），不做过期淘汰。
abstract final class PetSheets {
  static final Map<String, ui.Image> _images = {};
  static final Map<String, Future<ui.Image?>> _pending = {};

  static String keyFor(PetPack pack, String sheet) =>
      '${pack.sourceKey}/$sheet';

  static ui.Image? imageOf(PetPack pack, String sheet) =>
      _images[keyFor(pack, sheet)];

  /// 把 [sheets] 里的表都解出来（已经有的跳过）。
  static Future<void> ensure(PetPack pack, Iterable<String> sheets) async {
    for (final sheet in sheets) {
      final key = keyFor(pack, sheet);
      if (_images.containsKey(key) || _pending.containsKey(key)) continue;
      final pending = _load(pack, sheet);
      _pending[key] = pending;
      try {
        final image = await pending;
        if (image != null) _images[key] = image;
      } finally {
        _pending.remove(key);
      }
    }
  }

  static Future<ui.Image?> _load(PetPack pack, String sheet) async {
    final bytes = await _bytesOf(pack, sheet);
    if (bytes == null) return null;
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      return frame.image;
    } on Object {
      return null;
    }
  }

  static Future<Uint8List?> _bytesOf(PetPack pack, String sheet) async {
    try {
      final dir = pack.dir;
      if (dir != null) return await File('$dir/$sheet').readAsBytes();
      final assetDir = pack.assetDir;
      if (assetDir != null) {
        final data = await rootBundle.load('$assetDir/$sheet');
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      }
    } on Object {
      return null;
    }
    return null;
  }

  /// 测试用：清掉缓存。
  static void clear() {
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
    _pending.clear();
  }
}

/// 画一只宠物：按 [mood] 挑动画，按 [scale]（一个美术像素多少逻辑像素）缩放。
///
/// 尺寸是整张画布，脚点在画布里的 `(anchorX, baseline)`。放哪儿由外面决定
/// （会话页里是站在输入框上方胶囊的顶边）。
class PetSprite extends StatefulWidget {
  const PetSprite({
    super.key,
    required this.pack,
    required this.mood,
    required this.scale,
    this.onFinished,
  });

  final PetPack pack;
  final PetMood mood;
  final double scale;

  /// 一遍播完（不循环的动画）时回调，用来从「摸一下」回到待机。
  final VoidCallback? onFinished;

  @override
  State<PetSprite> createState() => _PetSpriteState();
}

class _PetSpriteState extends State<PetSprite> {
  Timer? _timer;
  int _frame = 0;
  ui.Image? _image;
  String? _loadedSheet;
  int _generation = 0;
  bool _reduceMotion = false;

  PetAnimation get _anim => widget.pack.animationFor(widget.mood.name)!;

  @override
  void initState() {
    super.initState();
    _restart();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduce != _reduceMotion) {
      _reduceMotion = reduce;
      _restart();
    }
  }

  @override
  void didUpdateWidget(PetSprite oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mood != widget.mood ||
        oldWidget.pack.id != widget.pack.id ||
        oldWidget.scale != widget.scale) {
      _restart();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _restart() {
    final generation = ++_generation;
    final anim = _anim;
    _frame = 0;
    _timer?.cancel();
    unawaited(_loadSheet(anim.sheet, generation));
    if (!_reduceMotion && anim.frames.length > 1) _schedule(anim);
  }

  Future<void> _loadSheet(String sheet, int generation) async {
    final cached = PetSheets.imageOf(widget.pack, sheet);
    if (cached != null) {
      if (mounted && generation == _generation) {
        setState(() {
          _image = cached;
          _loadedSheet = sheet;
        });
      }
      return;
    }
    await PetSheets.ensure(widget.pack, [sheet]);
    if (!mounted || generation != _generation) return;
    final image = PetSheets.imageOf(widget.pack, sheet);
    if (image == null) return;
    setState(() {
      _image = image;
      _loadedSheet = sheet;
    });
  }

  void _schedule(PetAnimation anim) {
    _timer?.cancel();
    final frame = anim.frames[_frame.clamp(0, anim.frames.length - 1)];
    _timer = Timer(Duration(milliseconds: frame.ms), () {
      if (!mounted) return;
      final atEnd = _frame + 1 >= anim.frames.length;
      if (atEnd && !anim.loop) {
        widget.onFinished?.call();
        return;
      }
      setState(() => _frame = atEnd ? 0 : _frame + 1);
      _schedule(anim);
    });
  }

  @override
  Widget build(BuildContext context) {
    final pack = widget.pack;
    final scale = widget.scale;
    final size = Size(pack.canvas.width * scale, pack.canvas.height * scale);
    final anim = _anim;
    final image = _loadedSheet == anim.sheet ? _image : null;
    return SizedBox(
      width: size.width,
      height: size.height,
      child: CustomPaint(
        painter: _PetPainter(
          image: image,
          animation: anim,
          frame: _frame,
          scale: scale,
          pixelArt: pack.pixelArt,
        ),
      ),
    );
  }
}

class _PetPainter extends CustomPainter {
  const _PetPainter({
    required this.image,
    required this.animation,
    required this.frame,
    required this.scale,
    required this.pixelArt,
  });

  final ui.Image? image;
  final PetAnimation animation;
  final int frame;
  final double scale;
  final bool pixelArt;

  @override
  void paint(Canvas canvas, Size size) {
    final image = this.image;
    if (image == null) return;
    final cell = animation.frames[frame.clamp(0, animation.frames.length - 1)];
    final source = animation.sourceRect(cell.index);
    // 表可能比声明的格数多一点少一点：越界的帧不画，别让 drawImageRect 抛。
    if (source.right > image.width || source.bottom > image.height) return;
    final target = Rect.fromLTWH(
      animation.box.left * scale,
      animation.box.top * scale,
      animation.box.width * scale,
      animation.box.height * scale,
    );
    canvas.drawImageRect(
      image,
      source,
      target,
      Paint()
        ..filterQuality = pixelArt ? FilterQuality.none : FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_PetPainter old) =>
      old.image != image ||
      old.animation != animation ||
      old.frame != frame ||
      old.scale != scale ||
      old.pixelArt != pixelArt;
}

/// 选择器里的静态预览：待机动画，身体高度 [bodyHeight]（dp）。
///
/// 画的是整张画布，但**脚踩在框的底边**上——外面紧接着画一条小胶囊，就是宠物
/// 站在上面的样子（跟会话页里同一个姿势）。
class PetPreview extends StatelessWidget {
  const PetPreview({
    super.key,
    required this.pack,
    required this.bodyHeight,
    this.maxHeight = 72,
  });

  final PetPack pack;
  final double bodyHeight;

  /// 预览框给多高：太大就按框缩小，别把格子撑破。
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    if (!pack.hasState(PetMood.idle.name)) return const SizedBox.shrink();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    var scale = pack.scaleFor(bodyHeight, dpr);
    final drawn = pack.canvas.height * scale;
    if (drawn > maxHeight) scale *= maxHeight / drawn;
    // 画布底边比站立线低一点（多数包留了几个美术像素的留白），把整张画布往下
    // 挪这一段，脚就落在框的底边上。
    final belowFeet = (pack.canvas.height - pack.baseline) * scale;
    return SizedBox(
      height: maxHeight,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Transform.translate(
          offset: Offset(0, belowFeet),
          child: PetSprite(pack: pack, mood: PetMood.idle, scale: scale),
        ),
      ),
    );
  }
}
