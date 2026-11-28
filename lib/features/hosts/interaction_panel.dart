import 'package:material_ui/material_ui.dart';

import '../../ui/deeplink_ui.dart';
import 'host_interactions.dart';

/// 审批 / 提问的卡片。**放在会话页内部**（输入框上方），不是全屏弹层：
/// 这样切会话时会随页面一起消失，不会盖住会话列表。
class InteractionPanel extends StatelessWidget {
  const InteractionPanel({
    super.key,
    this.approval,
    this.question,
    this.onApproval,
    this.onAnswer,
    this.onSkip,
  }) : assert(approval != null || question != null, '需要一条待处理请求');

  final HostApproval? approval;
  final HostQuestionRequest? question;
  final ValueChanged<bool>? onApproval;
  final ValueChanged<List<HostAnswer>>? onAnswer;
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: DlShape.radiusMd,
          border: Border.all(color: scheme.primary.withValues(alpha: 0.25)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 8, 2),
              child: Row(
                children: [
                  Icon(
                    approval != null
                        ? Icons.verified_user_outlined
                        : Icons.help_outline,
                    size: 16,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      approval != null
                          ? '需要你的确认 · ${approval!.toolName}'
                          : '主机在问你',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  if (onSkip != null)
                    TextButton(
                      onPressed: onSkip,
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        minimumSize: const Size(0, 30),
                      ),
                      child: const Text('稍后'),
                    ),
                ],
              ),
            ),
            if (approval != null)
              _ApprovalBody(approval: approval!, onDecide: onApproval)
            else
              _QuestionBody(request: question!, onSubmit: onAnswer),
          ],
        ),
      ),
    );
  }
}

class _ApprovalBody extends StatelessWidget {
  const _ApprovalBody({required this.approval, required this.onDecide});

  final HostApproval approval;
  final ValueChanged<bool>? onDecide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (approval.reason.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                approval.reason,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: onDecide == null ? null : () => onDecide!(false),
                  child: const Text('拒绝'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: onDecide == null ? null : () => onDecide!(true),
                  child: const Text('允许一次'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _QuestionBody extends StatefulWidget {
  const _QuestionBody({required this.request, required this.onSubmit});

  final HostQuestionRequest request;
  final ValueChanged<List<HostAnswer>>? onSubmit;

  @override
  State<_QuestionBody> createState() => _QuestionBodyState();
}

class _QuestionBodyState extends State<_QuestionBody> {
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 260),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
            children: [
              for (final (index, question) in widget.request.questions.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (question.header.isNotEmpty)
                        Text(
                          question.header,
                          style: DlType.eyebrow(scheme.onSurfaceVariant),
                        ),
                      Text(
                        question.question,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                      if (question.detail.isNotEmpty)
                        Text(
                          question.detail,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      const SizedBox(height: 4),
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
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              children: [
                                Icon(
                                  question.multiSelect
                                      ? (_selected[index].contains(option.label)
                                            ? Icons.check_box
                                            : Icons.check_box_outline_blank)
                                      : (_selected[index].contains(option.label)
                                            ? Icons.radio_button_checked
                                            : Icons.radio_button_off),
                                  size: 17,
                                  color: scheme.primary,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    option.label,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      TextField(
                        controller: _custom[index],
                        minLines: 1,
                        maxLines: 2,
                        onChanged: (_) => setState(() {}),
                        style: theme.textTheme.bodySmall,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: question.options.isEmpty
                              ? '输入你的回答'
                              : '或者自己写一句',
                          filled: true,
                          fillColor: scheme.onSurface.withValues(alpha: 0.04),
                          border: const OutlineInputBorder(
                            borderSide: BorderSide.none,
                            borderRadius: DlShape.radiusSm,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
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
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: FilledButton(
            onPressed: !_canSubmit || widget.onSubmit == null
                ? null
                : () => widget.onSubmit!([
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
    );
  }
}
