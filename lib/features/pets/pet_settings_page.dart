import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/deeplink_ui.dart';
import 'pet_library.dart';
import 'pet_picker.dart';
import 'pet_prefs.dart';
import 'pet_sprite.dart';
import 'pet_state.dart';

/// 设置 › 宠物：选哪只、多大、安不安静、站在哪。
///
/// 与 dsh-Go 的「设置 › 宠物」对齐：先选宠物，下面的设置才出现；大小有
/// 小/标准/大/自定义（自定义拖动时上面实时预览）；导入就是选一个宠物包的
/// zip，长按已经导入的那只可以删掉。
class PetSettingsPage extends ConsumerWidget {
  const PetSettingsPage({super.key});

  static Future<void> open(BuildContext context) => Navigator.of(
    context,
    rootNavigator: true,
  ).push<void>(MaterialPageRoute(builder: (_) => const PetSettingsPage()));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final prefs = ref.watch(petPrefsProvider).value ?? const PetPrefs();
    final pack = ref.watch(currentPetPackProvider).value;
    return Scaffold(
      appBar: AppBar(title: const Text('宠物')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 8),
            child: Text(
              '选一只宠物陪你聊天：它站在输入框上方，一轮做完、出错或者等你确认时会冒个气泡。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
          const PetPicker(),
          if (pack != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: Text(
                _source(pack.author, pack.license, pack.source),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
            ),
          const SizedBox(height: 16),
          if (prefs.enabled) ...[
            _SectionTitle('大小'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<PetSize>(
                segments: [
                  for (final size in PetSize.values)
                    ButtonSegment(value: size, label: Text(size.label)),
                ],
                selected: {prefs.size},
                showSelectedIcon: false,
                onSelectionChanged: (selection) => unawaited(
                  ref.read(petPrefsProvider.notifier).setSize(selection.first),
                ),
              ),
            ),
            DlReveal(
              expanded: prefs.size == PetSize.custom,
              child: const _CustomSizePanel(),
            ),
            SwitchListTile(
              value: prefs.quiet,
              title: const Text('安静模式'),
              subtitle: const Text('只做动作，不冒气泡'),
              onChanged: (value) => unawaited(
                ref.read(petPrefsProvider.notifier).setQuiet(value),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.format_align_center),
              title: const Text('位置'),
              subtitle: Text(
                '左右拖动宠物就能换位置，现在是 ${(prefs.position * 100).round()}%',
              ),
              trailing: TextButton(
                onPressed: () => unawaited(
                  ref.read(petPrefsProvider.notifier).resetPosition(),
                ),
                child: const Text('回到默认'),
              ),
            ),
            const SizedBox(height: 16),
          ],
          _SectionTitle('导入宠物'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
            child: Text(
              '宠物包是一个 zip：里面有 pack.json 和它点名的 PNG 帧表，和 dsh-Go 的宠物包同格式。'
              '在上面点「导入」选它，装好就出现在列表里；长按导入的那只可以删掉。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _source(String? author, String? license, String? source) => [
    if (author != null && author.trim().isNotEmpty) '作者：$author',
    if (license != null && license.trim().isNotEmpty) '许可：$license',
    if (source != null && source.trim().isNotEmpty) '来源：$source',
  ].join('\n');
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// 自定义大小：上面是宠物按拖动的高度站在小胶囊上，下面是滑条（标准的 50%–300%）。
class _CustomSizePanel extends ConsumerStatefulWidget {
  const _CustomSizePanel();

  @override
  ConsumerState<_CustomSizePanel> createState() => _CustomSizePanelState();
}

class _CustomSizePanelState extends ConsumerState<_CustomSizePanel> {
  /// 手指在滑条上时的临时高度。
  double? _draft;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final prefs = ref.watch(petPrefsProvider).value ?? const PetPrefs();
    final pack = ref.watch(currentPetPackProvider).value;
    final height = _draft ?? prefs.customHeight;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pack != null)
          SizedBox(
            height: 96,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ExcludeSemantics(
                  child: PetPreview(
                    pack: pack,
                    bodyHeight: height,
                    maxHeight: 72,
                  ),
                ),
                const SizedBox(height: 2),
                Container(
                  width: 46,
                  height: 4,
                  decoration: ShapeDecoration(
                    color: scheme.onSurface.withValues(alpha: 0.10),
                    shape: const StadiumBorder(),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '身体高度',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
              ),
              Text(
                customHeightLabel(height),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        Slider(
          value: height.clamp(PetSize.customMin, PetSize.customMax),
          min: PetSize.customMin,
          max: PetSize.customMax,
          divisions: ((PetSize.customMax - PetSize.customMin) / 1.5).round(),
          label: customHeightLabel(height),
          onChanged: (value) =>
              setState(() => _draft = snapCustomHeight(value)),
          onChangeEnd: (value) => unawaited(
            ref
                .read(petPrefsProvider.notifier)
                .setCustomHeight(value)
                .whenComplete(() {
                  if (mounted) setState(() => _draft = null);
                }),
          ),
        ),
      ],
    );
  }
}
