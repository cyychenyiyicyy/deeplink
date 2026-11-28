import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'host_ui.dart';
import 'relay_dsh.dart';

class RelayLoginDialog extends StatefulWidget {
  const RelayLoginDialog({
    super.key,
    required this.client,
    required this.authorization,
    required this.providerName,
    required this.showQr,
  });

  final RelayDshClient client;
  final RelayAuthorization authorization;
  final String providerName;
  final bool showQr;

  @override
  State<RelayLoginDialog> createState() => _RelayLoginDialogState();
}

class _RelayLoginDialogState extends State<RelayLoginDialog> {
  late bool _showQr = widget.showQr;
  String? _browserError;
  String? _error;
  bool _opening = false;

  bool get _active => mounted && ModalRoute.of(context)?.isCurrent == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_active) return;
      if (!_showQr) unawaited(_openBrowser());
      unawaited(_poll());
    });
  }

  Future<void> _openBrowser() async {
    if (_opening || _error != null) return;
    setState(() {
      _opening = true;
      _browserError = null;
    });
    var opened = false;
    try {
      opened = await launchUrl(
        widget.authorization.url,
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      // Keep the same authorization available for scanning.
    }
    if (mounted) {
      setState(() {
        _opening = false;
        if (!opened) {
          _browserError = '无法打开浏览器，可以改用另一台设备扫码。';
          _showQr = true;
        }
      });
    }
  }

  Future<void> _poll() async {
    try {
      while (_active) {
        final account = await widget.client.pollAuthorization(
          widget.authorization,
          active: () => _active,
        );
        if (!mounted || !_active) return;
        if (account != null) {
          Navigator.of(context).pop(account);
          return;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    } catch (error) {
      if (_active) setState(() => _error = hostError(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text('使用 ${widget.providerName} 登录'),
      content: SizedBox(
        width: 320,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_error case final message?)
              Text(message, style: TextStyle(color: theme.colorScheme.error))
            else ...[
              Text(_showQr ? '用另一台设备扫描并完成授权。' : '在浏览器完成授权后返回。'),
              if (_browserError case final message?) Text(message),
              if (_showQr) ...[
                const SizedBox(height: 12),
                QrImageView(
                  data: widget.authorization.url.toString(),
                  size: 176,
                  backgroundColor: Colors.white,
                  errorStateBuilder: (_, _) => const Text('无法显示二维码，请使用浏览器。'),
                ),
              ],
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_error == null ? '取消' : '关闭'),
        ),
        if (_error == null) ...[
          if (!_showQr)
            TextButton(
              onPressed: () => setState(() => _showQr = true),
              child: const Text('显示二维码'),
            ),
          FilledButton.tonal(
            onPressed: _opening ? null : _openBrowser,
            child: const Text('打开浏览器'),
          ),
        ],
      ],
    );
  }
}
