import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../platform/media_picker.dart';
import '../../ui/deeplink_ui.dart';
import 'pet_library.dart';
import 'pet_prefs.dart';
import 'pet_state.dart';
import 'pet_sprite.dart';

/// 选择器里用的名字：包还没读出来时也有名字可显示。
const _builtInNames = {
  'indigo-whale': '靛蓝小鲸',
  'pixel-fish': '小像素鱼',
  'cloud-puff': '云朵团',
};

/// 选宠物：内置的、导入的、「不显示」，还有一格是「导入」。
///
/// 每格是宠物站在一条小胶囊上（跟会话页里一样），选中的描一圈主色。
class PetPicker extends ConsumerStatefulWidget {
  const PetPicker({
    super.key,
    this.importable = true,
    this.padding = const EdgeInsets.fromLTRB(16, 4, 16, 4),
  });

  /// 要不要「导入」那一格（长按菜单里的快速切换不要）。
  final bool importable;
  final EdgeInsetsGeometry padding;

  static const gap = 12.0;
  static const perRow = 3;

  @override
  ConsumerState<PetPicker> createState() => _PetPickerState();
}

class _PetPickerState extends ConsumerState<PetPicker> {
  bool _importing = false;

  Future<void> _pick(String id) =>
      ref.read(petPrefsProvider.notifier).setPet(id);

  Future<void> _import() async {
    if (_importing) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _importing = true);
    PickedMedia? zip;
    try {
      final picked = await MediaPicker.pickFiles(max: 1);
      if (picked.isEmpty || !mounted) return;
      zip = picked.first;
      final library = ref.read(petLibraryProvider);
      final result = await library.install(zip.file);
      if (!mounted) return;
      ref.invalidate(userPetsProvider);
      ref.invalidate(petPackProvider(result.id));
      await _pick(result.id);
      final name = await _nameOf(result.id);
      messenger?.showSnackBar(
        SnackBar(content: Text(result.replaced ? '已替换「$name」' : '已导入「$name」')),
      );
    } on PetImportException catch (error) {
      messenger?.showSnackBar(SnackBar(content: Text(error.message)));
    } on Object {
      messenger?.showSnackBar(const SnackBar(content: Text('导入失败，看看是不是宠物包')));
    } finally {
      // 选择器落盘的是附件目录里的临时副本，装完就删。
      await zip?.file.delete().then((_) {}, onError: (_) {});
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<String> _nameOf(String id) async {
    try {
      return (await ref.read(petPackProvider(id).future))?.name ?? id;
    } on Object {
      return id;
    }
  }

  Future<void> _remove(String id, String name) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('删除「$name」？'),
        content: const Text('只会删掉这台手机上导入的这份素材。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final prefs = ref.read(petPrefsProvider).value ?? const PetPrefs();
    try {
      await ref.read(petLibraryProvider).remove(id);
    } on Object {
      messenger?.showSnackBar(const SnackBar(content: Text('删不掉，再试一次')));
      return;
    }
    ref.invalidate(userPetsProvider);
    ref.invalidate(petPackProvider(id));
    // 删的是正在用的那只：换成默认的。
    if (prefs.petId == id) {
      await ref.read(petPrefsProvider.notifier).setPet(defaultPetId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(petPrefsProvider).value?.petId ?? defaultPetId;
    final brought = ref.watch(userPetsProvider).value ?? const [];
    final tiles = <Widget>[
      for (final id in builtInPets)
        _Option(
          key: ValueKey('pet-option-$id'),
          name: _name(id),
          id: id,
          selected: id == selected,
          onTap: () => unawaited(_pick(id)),
        ),
      for (final pack in brought)
        _Option(
          key: ValueKey('pet-option-${pack.id}'),
          name: pack.name,
          id: pack.id,
          selected: pack.id == selected,
          onTap: () => unawaited(_pick(pack.id)),
          onLongPress: () => unawaited(_remove(pack.id, pack.name)),
        ),
      _Option(
        key: const ValueKey('pet-option-$noPetId'),
        name: '不显示',
        id: noPetId,
        selected: selected == noPetId,
        onTap: () => unawaited(_pick(noPetId)),
      ),
      if (widget.importable)
        _ImportOption(busy: _importing, onTap: () => unawaited(_import())),
    ];
    const perRow = PetPicker.perRow;
    return Padding(
      padding: widget.padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var start = 0; start < tiles.length; start += perRow) ...[
            if (start > 0) const SizedBox(height: PetPicker.gap),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = start; i < start + perRow; i++) ...[
                  if (i > start) const SizedBox(width: PetPicker.gap),
                  Expanded(
                    child: i < tiles.length
                        ? tiles[i]
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _name(String id) => _builtInNames[id] ?? id;
}

/// 一格：宠物站在小胶囊上，选中的描一圈。
class _Option extends ConsumerWidget {
  const _Option({
    super.key,
    required this.name,
    required this.id,
    required this.selected,
    required this.onTap,
    this.onLongPress,
  });

  final String name;
  final String id;
  final bool selected;
  final VoidCallback onTap;

  /// 导入的宠物：长按删除。
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pack = id == noPetId ? null : ref.watch(petPackProvider(id)).value;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: AnimatedContainer(
                duration: DlMotion.of(context, DlMotion.quick),
                curve: DlMotion.std,
                decoration: BoxDecoration(
                  color: selected
                      ? scheme.primaryContainer.withValues(alpha: 0.45)
                      : scheme.onSurface.withValues(alpha: 0.04),
                  borderRadius: DlShape.radiusMd,
                  border: Border.all(
                    color: selected ? scheme.primary : scheme.outlineVariant,
                    width: selected ? 2 : 1,
                  ),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (pack == null)
                      Icon(
                        Icons.pets_outlined,
                        size: 22,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
                      ),
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Spacer(flex: 2),
                        if (pack != null)
                          ExcludeSemantics(
                            child: PetPreview(
                              pack: pack,
                              bodyHeight: PetSize.standard.bodyHeight,
                              maxHeight: 62,
                            ),
                          )
                        else
                          const SizedBox(height: 62),
                        const SizedBox(height: 2),
                        Container(
                          width: 40,
                          height: 4,
                          decoration: ShapeDecoration(
                            color: scheme.onSurface.withValues(alpha: 0.10),
                            shape: const StadiumBorder(),
                          ),
                        ),
                        const Spacer(flex: 2),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              name,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                fontSize: 11.5,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「导入」那一格。
class _ImportOption extends StatelessWidget {
  const _ImportOption({required this.busy, required this.onTap});

  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return GestureDetector(
      onTap: busy ? null : onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: DlShape.radiusMd,
                border: Border.all(color: scheme.outlineVariant),
              ),
              child: Center(
                child: busy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(Icons.add, size: 22, color: scheme.onSurfaceVariant),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '导入',
            textAlign: TextAlign.center,
            style: theme.textTheme.labelMedium?.copyWith(
              fontSize: 11.5,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
