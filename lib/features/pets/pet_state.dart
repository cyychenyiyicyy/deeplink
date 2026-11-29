/// 随包发布的内置宠物，按选择器里的顺序。
const builtInPets = ['indigo-whale', 'pixel-fish', 'cloud-puff'];

/// 默认宠物。
const defaultPetId = 'indigo-whale';

/// 「不显示」这一项。
const noPetId = 'none';

/// 宠物在做什么。状态名与 dsh-Go 的 `pack.json` 的 `states` 键一致，
/// 所以 dsh-Go 的宠物包可以直接拿过来用。
enum PetMood {
  /// 什么都不干，待机。
  idle,

  /// 一轮正在生成。
  thinking,

  /// 有审批或提问在等人。
  attention,

  /// 这一轮出错 / 连接断了。
  error,

  /// 摸它一下。
  happy,

  /// 很久没动静。
  sleeping,
}

/// 宠物大小：三个预设 + 拖出来的自定义高度（dp）。
enum PetSize {
  small,
  standard,
  large,
  custom;

  /// 三个有自己高度的。
  static const presets = [small, standard, large];

  /// 自定义的范围：标准（30）的一半到三倍。
  static const customMin = 15.0;
  static const customMax = 90.0;

  /// [custom] 没有自己的高度，用 [PetPrefs.customHeight]。
  double get bodyHeight => switch (this) {
    small => 22,
    standard || custom => 30,
    large => 40,
  };

  String get label => switch (this) {
    small => '小',
    standard => '标准',
    large => '大',
    custom => '自定义',
  };

  static PetSize fromName(String? name) =>
      values.where((size) => size.name == name).firstOrNull ?? standard;
}

/// 宠物设置：选哪只、多大、安不安静、站在胶囊的哪个位置。
class PetPrefs {
  const PetPrefs({
    this.petId = defaultPetId,
    this.size = PetSize.standard,
    this.customHeight = 30,
    this.quiet = false,
    this.position = defaultPosition,
    this.loaded = false,
  });

  /// 一只新宠物站的位置：胶囊从左往右四分之一处，不挡右下角的键。
  static const defaultPosition = 0.25;

  /// 选中的宠物，或 [noPetId]。
  final String petId;
  final PetSize size;

  /// 自定义的身体高度（dp），换成预设后仍然留着，切回来还是这个高度。
  final double customHeight;

  /// 安静模式：只做动作，不冒气泡。
  final bool quiet;

  /// 脚沿胶囊的位置，按胶囊宽度的比例。
  final double position;

  /// 存着的值读完了（读完之前不画，免得先用默认值闪一下）。
  final bool loaded;

  /// 要画的身体高度（dp）。
  double get bodyHeight =>
      size == PetSize.custom ? customHeight : size.bodyHeight;

  /// 有没有宠物要显示。
  bool get enabled => petId != noPetId;

  PetPrefs copyWith({
    String? petId,
    PetSize? size,
    double? customHeight,
    bool? quiet,
    double? position,
    bool? loaded,
  }) => PetPrefs(
    petId: petId ?? this.petId,
    size: size ?? this.size,
    customHeight: customHeight ?? this.customHeight,
    quiet: quiet ?? this.quiet,
    position: position ?? this.position,
    loaded: loaded ?? this.loaded,
  );

  @override
  bool operator ==(Object other) =>
      other is PetPrefs &&
      other.petId == petId &&
      other.size == size &&
      other.customHeight == customHeight &&
      other.quiet == quiet &&
      other.position == position &&
      other.loaded == loaded;

  @override
  int get hashCode =>
      Object.hash(petId, size, customHeight, quiet, position, loaded);
}

/// 把自定义高度夹回范围并按 5% 取整。
double snapCustomHeight(double dp) {
  final step = PetSize.standard.bodyHeight / 20;
  final snapped = (dp / step).round() * step;
  return snapped.clamp(PetSize.customMin, PetSize.customMax).toDouble();
}

/// 自定义高度的百分比写法（相对标准）。
String customHeightLabel(double dp) =>
    '${(dp / PetSize.standard.bodyHeight * 100).round()}%';
