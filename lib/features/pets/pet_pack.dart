import 'dart:convert';
import 'dart:ui' show Rect, Size;

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// 一帧：用表里的第 [index] 格，停 [ms] 毫秒。
class PetFrame {
  const PetFrame(this.index, this.ms);

  final int index;
  final int ms;
}

/// 一段动画：一张按格排开的表（每行 [cols] 格），裁到 [box]，按 [frames] 播。
class PetAnimation {
  const PetAnimation({
    required this.name,
    required this.sheet,
    required this.frameWidth,
    required this.frameHeight,
    required this.cols,
    required this.box,
    required this.frames,
    this.loop = true,
  });

  final String name;

  /// 和 pack.json 放在一起的图片文件名。
  final String sheet;

  /// 表格里一格的大小（表格像素）。
  final int frameWidth;
  final int frameHeight;

  /// 每行几格。
  final int cols;

  /// 这一格画在画布上的位置（美术像素）。
  final Rect box;
  final List<PetFrame> frames;
  final bool loop;

  /// 播完一遍要多久。
  int get durationMs => frames.fold(0, (sum, frame) => sum + frame.ms);

  /// 第 [index] 格在表里的位置。
  Rect sourceRect(int index) => Rect.fromLTWH(
    ((index % cols) * frameWidth).toDouble(),
    ((index ~/ cols) * frameHeight).toDouble(),
    frameWidth.toDouble(),
    frameHeight.toDouble(),
  );
}

/// 一只宠物：素材 + 状态到动画的映射。
///
/// 格式与 dsh-Go 的 `pack.json`（schema 1）一致，只读展示要用的字段：画布、
/// 站立点、内容框、动画表、状态映射。dsh-Go 里悬浮窗/工坊才用得到的
/// hitBoxes、tiers、bonus、roam 等字段这里不解析——读到也不报错，只是不用。
class PetPack {
  const PetPack({
    required this.id,
    required this.name,
    required this.canvas,
    required this.anchorX,
    required this.baseline,
    required this.contentBox,
    required this.animations,
    required this.states,
    this.author,
    this.license,
    this.source,
    this.pixelArt = true,
    this.dir,
    this.assetDir,
  });

  /// 包名。内置的用 `assets/pets/<id>/`，导入的放在 `<应用支持目录>/pets/<id>/`。
  final String id;

  /// 显示名。
  final String name;

  /// 作者 / 许可 / 来源，宠物设置里如实写出来。
  final String? author;
  final String? license;
  final String? source;

  /// 像素画：整像素缩放、最近邻采样。
  final bool pixelArt;

  /// 画布大小（美术像素）：精灵画多大，站立点在这张画布里的位置。
  final Size canvas;

  /// 脚点：身体中线（镜像轴）与站立线，美术像素。
  final double anchorX;
  final double baseline;

  /// 待机时身体的范围（美术像素）。身体高度就按它算。
  final Rect contentBox;

  final Map<String, PetAnimation> animations;

  /// 状态名 → 动画名（第一个是主要的）。
  final Map<String, List<String>> states;

  /// 导入的宠物：素材所在文件夹。
  final String? dir;

  /// 内置宠物：bundle 里的文件夹。
  final String? assetDir;

  static const int schema = 1;

  static String assetFolder(String id) => 'assets/pets/$id';

  /// 这个包有没有 [state]。
  bool hasState(String state) => states[state]?.isNotEmpty ?? false;

  /// [state] 的动画，没有就退回 idle。
  PetAnimation get animForIdle => animationFor('idle')!;

  PetAnimation? animationFor(String state) {
    final name = states[state]?.firstOrNull;
    final anim = name == null ? null : animations[name];
    if (anim != null) return anim;
    final idle = states['idle']?.firstOrNull;
    return idle == null ? animations.values.firstOrNull : animations[idle];
  }

  /// 读 `assets/pets/<id>/pack.json`。
  static Future<PetPack> loadAsset(String id, [AssetBundle? bundle]) async {
    final folder = assetFolder(id);
    final raw = await (bundle ?? rootBundle).loadString('$folder/pack.json');
    final json = jsonDecode(raw);
    if (json is! Map) throw const FormatException('pack.json');
    return PetPack.parse({
      for (final entry in json.entries) '${entry.key}': entry.value,
    }, assetDir: folder);
  }

  /// 解析 pack.json。格式不对就抛 [FormatException]（坏的包整个不加载）。
  factory PetPack.parse(
    Map<String, Object?> json, {
    String? dir,
    String? assetDir,
  }) {
    if (json['schema'] != schema) {
      throw const FormatException('pack.json: schema');
    }
    final id = _string(json['id']);
    if (id == null || id.isEmpty) throw const FormatException('pack.json: id');
    final canvasJson = _map(json['canvas']);
    final width = _number(canvasJson['w']);
    final height = _number(canvasJson['h']);
    if (width == null || height == null || width <= 0 || height <= 0) {
      throw const FormatException('pack.json: canvas');
    }
    final contentBox = _rect(json['contentBox']);
    if (contentBox == null) {
      throw const FormatException('pack.json: contentBox');
    }
    final anchor = _map(json['anchor']);

    final animations = <String, PetAnimation>{};
    for (final entry in _map(json['animations']).entries) {
      final raw = _map(entry.value);
      final sheet = _string(raw['sheet']);
      final frameWidth = _number(raw['frameW'])?.round();
      final frameHeight = _number(raw['frameH'])?.round();
      final cols = _number(raw['cols'])?.round();
      final box = _rect(raw['box']);
      final frames = <PetFrame>[
        for (final item in _list(raw['frames']))
          if (_map(item) case final frame
              when _number(frame['i']) != null && _number(frame['ms']) != null)
            PetFrame(
              _number(frame['i'])!.round(),
              _number(frame['ms'])!.round(),
            ),
      ];
      if (sheet == null ||
          frameWidth == null ||
          frameHeight == null ||
          cols == null ||
          box == null) {
        throw FormatException('pack.json: animation ${entry.key}');
      }
      if (frameWidth <= 0 ||
          frameHeight <= 0 ||
          cols <= 0 ||
          frames.isEmpty ||
          frames.any((frame) => frame.index < 0 || frame.ms <= 0)) {
        throw FormatException('pack.json: frames of ${entry.key}');
      }
      animations[entry.key] = PetAnimation(
        name: entry.key,
        sheet: sheet,
        frameWidth: frameWidth,
        frameHeight: frameHeight,
        cols: cols,
        box: box,
        frames: frames,
        loop: raw['loop'] != false,
      );
    }
    if (animations.isEmpty) {
      throw const FormatException('pack.json: animations');
    }

    String known(Object? name, String where) {
      if (name is String && animations.containsKey(name)) {
        return name;
      }
      throw FormatException('pack.json: $where → $name');
    }

    final states = <String, List<String>>{
      for (final entry in _map(json['states']).entries)
        entry.key: [
          for (final name in _list(entry.value))
            known(name, 'states.${entry.key}'),
        ],
    }..removeWhere((_, names) => names.isEmpty);
    if (!states.containsKey('idle')) {
      throw const FormatException('pack.json: states.idle');
    }

    return PetPack(
      id: id,
      name: _string(json['name']) ?? id,
      author: _string(json['author']),
      license: _string(json['license']),
      source: _string(json['source']),
      pixelArt: json['pixelArt'] != false,
      canvas: Size(width, height),
      anchorX: _number(anchor['x']) ?? width / 2,
      baseline: _number(anchor['baseline']) ?? height,
      contentBox: contentBox,
      animations: animations,
      states: states,
      dir: dir,
      assetDir: assetDir,
    );
  }

  /// 素材的定位键：同一个包里每张表的唯一前缀。
  String get sourceKey => dir ?? assetDir ?? id;

  /// 画到屏幕上时，一个美术像素等于多少逻辑像素。
  ///
  /// [bodyHeight] 是想要的身体高度（dp），也就是 [contentBox] 画多高。像素画
  /// 只按整数个设备像素放大，免得糊边；非像素画照实缩放。
  double scaleFor(double bodyHeight, double devicePixelRatio) {
    final target = bodyHeight * devicePixelRatio;
    if (!pixelArt) return bodyHeight / contentBox.height;
    final whole = (target / contentBox.height).round().clamp(1, 96);
    return whole / devicePixelRatio;
  }

  static String? _string(Object? value) => value is String ? value : null;

  static double? _number(Object? value) {
    if (value is! num) return null;
    final number = value.toDouble();
    if (!number.isFinite) throw const FormatException('pack.json: non-finite');
    return number;
  }

  static Map<String, Object?> _map(Object? value) => value is Map
      ? {for (final entry in value.entries) '${entry.key}': entry.value}
      : const {};

  static List<Object?> _list(Object? value) => value is List ? value : const [];

  static Rect? _rect(Object? value) {
    final map = _map(value);
    final x = _number(map['x']);
    final y = _number(map['y']);
    final w = _number(map['w']);
    final h = _number(map['h']);
    if (x == null || y == null || w == null || h == null || w <= 0 || h <= 0) {
      return null;
    }
    return Rect.fromLTWH(x, y, w, h);
  }
}
