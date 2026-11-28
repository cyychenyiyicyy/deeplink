import 'dart:async';

// MarkdownBody still uses the Flutter SDK's Material types.
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as core;
// ignore: deprecated_member_use
import 'package:flutter_localizations/flutter_localizations.dart' as core_l10n;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_markdown_plus_latex/flutter_markdown_plus_latex.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

Uri? messageWebLink(String? value) {
  final uri = value == null ? null : Uri.tryParse(value);
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

Future<void> openMessageLink(BuildContext context, Uri address) async {
  var opened = false;
  try {
    opened = await launchUrl(address, mode: LaunchMode.externalApplication);
  } catch (_) {
    // Some devices do not have a registered browser.
  }
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('无法打开链接')));
  }
}

class MessageContent extends StatefulWidget {
  const MessageContent(
    this.text, {
    super.key,
    this.secondary = false,
    this.streaming = false,
    this.color,
  });

  final String text;
  final bool secondary;
  final bool streaming;
  final Color? color;

  @override
  State<MessageContent> createState() => _MessageContentState();
}

class _MessageContentState extends State<MessageContent> {
  late String _rendered = widget.text;
  Timer? _update;

  @override
  void didUpdateWidget(MessageContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.streaming) {
      _update?.cancel();
      _update = null;
      _rendered = widget.text;
    } else if (_rendered != widget.text) {
      _update ??= Timer(const Duration(milliseconds: 65), () {
        _update = null;
        if (mounted) setState(() => _rendered = widget.text);
      });
    }
  }

  @override
  void dispose() {
    _update?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text =
        (widget.secondary
                ? theme.textTheme.bodySmall
                : theme.textTheme.bodyLarge)
            ?.copyWith(
              height: 1.55,
              color:
                  widget.color ??
                  (widget.secondary
                      ? scheme.onSurfaceVariant
                      : scheme.onSurface),
            );
    final markdownTheme = core.ThemeData(
      colorScheme: core.ColorScheme.fromSeed(
        seedColor: scheme.primary,
        brightness: theme.brightness,
      ),
      textTheme: core.TextTheme(
        bodyMedium: text ?? const TextStyle(fontSize: 14),
        bodyLarge: text,
        bodySmall: theme.textTheme.bodySmall,
        headlineSmall: widget.secondary ? text : theme.textTheme.headlineSmall,
        titleLarge: widget.secondary ? text : theme.textTheme.titleLarge,
        titleMedium: widget.secondary ? text : theme.textTheme.titleMedium,
      ),
    );
    final defaults = MarkdownStyleSheet.fromTheme(markdownTheme);
    final body = MarkdownBody(
      data: _rendered,
      selectable: true,
      extensionSet: md.ExtensionSet(
        [LatexBlockSyntax(), ...md.ExtensionSet.gitHubFlavored.blockSyntaxes],
        [LatexInlineSyntax(), ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes],
      ),
      builders: {
        'latex': LatexElementBuilder(textStyle: text ?? const TextStyle()),
      },
      styleSheet: defaults.copyWith(
        p: text,
        code: theme.textTheme.bodySmall?.copyWith(
          fontFamily: 'monospace',
          height: 1.45,
        ),
        blockSpacing: widget.secondary ? 8 : 12,
        codeblockDecoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
        ),
      ),
      onTapLink: (_, href, _) {
        final uri = messageWebLink(href);
        if (uri != null) unawaited(openMessageLink(context, uri));
      },
      imageBuilder: (address, _, alt) {
        final uri = messageWebLink(address.toString());
        final description = alt?.isNotEmpty == true ? alt! : '打开图片';
        return uri == null
            ? Text(description)
            : TextButton.icon(
                icon: const Icon(Icons.image_outlined, size: 16),
                label: Text(description),
                onPressed: () => openMessageLink(context, uri),
              );
      },
    );
    return Localizations.override(
      context: context,
      delegates: const [
        // ignore: deprecated_member_use
        core_l10n.GlobalMaterialLocalizations.delegate,
      ],
      child: core.Theme(data: markdownTheme, child: body),
    );
  }
}

class MessageActivity extends StatefulWidget {
  const MessageActivity({
    super.key,
    required this.icon,
    required this.title,
    this.detail,
    this.status,
    this.failed = false,
    this.initiallyExpanded = false,
    this.children = const [],
  });

  final IconData icon;
  final String title;
  final String? detail;
  final String? status;
  final bool failed;
  final bool initiallyExpanded;
  final List<Widget> children;

  @override
  State<MessageActivity> createState() => _MessageActivityState();
}

class _MessageActivityState extends State<MessageActivity> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final canExpand = widget.children.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              expanded: canExpand ? _expanded : null,
              child: InkWell(
                onTap: canExpand
                    ? () => setState(() => _expanded = !_expanded)
                    : null,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        widget.icon,
                        size: 17,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: widget.title,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (widget.detail case final detail?)
                                TextSpan(text: '  ·  $detail'),
                            ],
                          ),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (widget.status case final status?)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(
                            status,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: widget.failed
                                  ? scheme.error
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      if (canExpand)
                        Icon(
                          _expanded ? Icons.expand_less : Icons.expand_more,
                          size: 18,
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (_expanded && canExpand)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: widget.children,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class MessageReasoning extends StatelessWidget {
  const MessageReasoning(this.text, {super.key, required this.streaming});

  final String text;
  final bool streaming;

  @override
  Widget build(BuildContext context) => MessageActivity(
    icon: Icons.psychology_outlined,
    title: streaming ? '正在思考' : '思考过程',
    children: [MessageContent(text, secondary: true, streaming: streaming)],
  );
}
