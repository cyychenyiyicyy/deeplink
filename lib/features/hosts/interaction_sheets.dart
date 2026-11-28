import 'package:material_ui/material_ui.dart';

import '../../ui/deeplink_ui.dart';
import 'host_interactions.dart';

/// 权限审批：允许一次 / 拒绝。返回 null 表示先放一放（卡片还在排队里）。
Future<bool?> showApprovalSheet(BuildContext context, HostApproval approval) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  return showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.verified_user_outlined,
                  size: 18,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Text('需要你的确认', style: theme.textTheme.titleSmall),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: DlShape.radiusMd,
              ),
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    approval.toolName,
                    style: DlType.mono(color: scheme.onSurface, size: 13),
                  ),
                  if (approval.reason.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      approval.reason,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(sheet).pop(false),
                    child: const Text('拒绝'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.of(sheet).pop(true),
                    child: const Text('允许一次'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Center(
              child: Text(
                '这次允许只管这一次调用。',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 提问：选项 + 手动输入。返回 null 表示先放一放。
Future<List<HostAnswer>?> showQuestionSheet(
  BuildContext context,
  HostQuestionRequest request,
) => showModalBottomSheet<List<HostAnswer>>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _QuestionSheet(request: request),
);

class _QuestionSheet extends StatefulWidget {
  const _QuestionSheet({required this.request});

  final HostQuestionRequest request;

  @override
  State<_QuestionSheet> createState() => _QuestionSheetState();
}

class _QuestionSheetState extends State<_QuestionSheet> {
  late final List<Set<String>> _selected = [
    for (final question in widget.request.questions)
      <String>{
        if (!question.multiSelect && question.options.isNotEmpty)
          question.options.first.label,
      },
  ];
  late final List<TextEditingController> _custom = [
    for (final _ in widget.request.questions) TextEditingController(),
  ];

  @override
  void dispose() {
    for (final controller in _custom) {
      controller.dispose();
    }
    super.dispose();
  }

  bool get _canSubmit => [
    for (var index = 0; index < widget.request.questions.length; index++)
      _selected[index].isNotEmpty || _custom[index].text.trim().isNotEmpty,
  ].every((value) => value);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Row(
                children: [
                  Icon(Icons.help_outline, size: 18, color: scheme.primary),
                  const SizedBox(width: 8),
                  Text('主机在问你', style: theme.textTheme.titleSmall),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                children: [
                  for (final (index, question)
                      in widget.request.questions.indexed)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (question.header.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                question.header,
                                style: DlType.eyebrow(scheme.onSurfaceVariant),
                              ),
                            ),
                          Text(
                            question.question,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (question.detail.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              question.detail,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                          const SizedBox(height: 6),
                          for (final option in question.options)
                            InkWell(
                              onTap: () => setState(() {
                                final set = _selected[index];
                                if (question.multiSelect) {
                                  if (!set.remove(option.label)) {
                                    set.add(option.label);
                                  }
                                } else {
                                  set
                                    ..clear()
                                    ..add(option.label);
                                }
                              }),
                              borderRadius: DlShape.radiusSm,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 6,
                                  horizontal: 2,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      question.multiSelect
                                          ? (_selected[index].contains(
                                                  option.label,
                                                )
                                                ? Icons.check_box
                                                : Icons.check_box_outline_blank)
                                          : (_selected[index].contains(
                                                  option.label,
                                                )
                                                ? Icons.radio_button_checked
                                                : Icons.radio_button_off),
                                      size: 18,
                                      color: scheme.primary,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            option.label,
                                            style: theme.textTheme.bodyMedium,
                                          ),
                                          if (option.description.isNotEmpty)
                                            Text(
                                              option.description,
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                    color:
                                                        scheme.onSurfaceVariant,
                                                  ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _custom[index],
                            minLines: 1,
                            maxLines: 3,
                            onChanged: (_) => setState(() {}),
                            style: theme.textTheme.bodyMedium,
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: question.options.isEmpty
                                  ? '输入你的回答'
                                  : '或者自己写一句',
                              filled: true,
                              fillColor: scheme.onSurface.withValues(
                                alpha: 0.04,
                              ),
                              border: const OutlineInputBorder(
                                borderSide: BorderSide.none,
                                borderRadius: DlShape.radiusSm,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('稍后'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: !_canSubmit
                          ? null
                          : () => Navigator.of(context).pop([
                              for (final (index, question)
                                  in widget.request.questions.indexed)
                                HostAnswer(
                                  questionId: question.id,
                                  selected: _selected[index].toList(),
                                  custom: _custom[index].text,
                                ),
                            ]),
                      child: const Text('提交'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
