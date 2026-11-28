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

import '../../ui/deeplink_ui.dart';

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
    final scale = DlTypeScale.of(context);
    final text = DlType.chatBody(
      context,
      scale: widget.secondary ? scale * 0.9 : scale,
      height: widget.secondary ? 1.55 : 1.62,
      color:
          widget.color ??
          (widget.secondary ? scheme.onSurfaceVariant : scheme.onSurface),
    );
    final size = text.fontSize ?? DlType.chatBase;
    TextStyle heading(double factor) => text.copyWith(
      fontSize: size * factor,
      fontWeight: FontWeight.w600,
      height: 1.35,
    );
    final markdownTheme = core.ThemeData(
      colorScheme: core.ColorScheme.fromSeed(
        seedColor: scheme.primary,
        brightness: theme.brightness,
      ),
      textTheme: core.TextTheme(
        bodyMedium: text,
        bodyLarge: text,
        bodySmall: text.copyWith(fontSize: size * 0.88),
        headlineSmall: widget.secondary ? text : heading(1.16),
        titleLarge: widget.secondary ? text : heading(1.1),
        titleMedium: widget.secondary ? text : heading(1.04),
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
      builders: {'latex': LatexElementBuilder(textStyle: text)},
      styleSheet: defaults.copyWith(
        p: text,
        h1: heading(1.3),
        h1Padding: const EdgeInsets.only(top: 10),
        h2: heading(1.18),
        h3: heading(1.08),
        listBullet: text,
        code: DlType.mono(
          size: size * 0.88,
          color: scheme.onSurface,
          height: 1.45,
        ),
        blockquote: text.copyWith(color: scheme.onSurfaceVariant),
        blockquoteDecoration: BoxDecoration(
          border: Border(
            left: BorderSide(color: scheme.outlineVariant, width: 3),
          ),
        ),
        blockquotePadding: const EdgeInsets.fromLTRB(10, 2, 0, 2),
        blockSpacing: widget.secondary ? 7 : 10,
        codeblockPadding: const EdgeInsets.all(11),
        codeblockDecoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: DlShape.radiusSm,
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
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            expanded: canExpand ? _expanded : null,
            button: canExpand,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                onTap: canExpand
                    ? () => setState(() => _expanded = !_expanded)
                    : null,
                borderRadius: DlShape.radiusSm,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 30),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          widget.icon,
                          size: 15,
                          color: widget.failed
                              ? scheme.error
                              : scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(text: widget.title),
                                if (widget.detail case final detail?
                                    when detail.isNotEmpty)
                                  TextSpan(
                                    text: '  $detail',
                                    style: TextStyle(
                                      color: scheme.onSurfaceVariant.withValues(
                                        alpha: 0.72,
                                      ),
                                      fontWeight: FontWeight.w400,
                                    ),
                                  ),
                              ],
                            ),
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontSize: 12.5,
                              color: scheme.onSurfaceVariant,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (widget.status case final status?)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Text(
                              status,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 11,
                                color: widget.failed
                                    ? scheme.error
                                    : scheme.onSurfaceVariant.withValues(
                                        alpha: 0.8,
                                      ),
                              ),
                            ),
                          ),
                        if (canExpand)
                          AnimatedRotation(
                            turns: _expanded ? 0.5 : 0,
                            duration: DlMotion.of(context, DlMotion.standard),
                            curve: DlMotion.std,
                            child: Icon(
                              Icons.expand_more,
                              size: 16,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (canExpand)
            DlReveal(
              expanded: _expanded,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: widget.children,
                ),
              ),
            ),
        ],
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
