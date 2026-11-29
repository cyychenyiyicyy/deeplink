import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app_info.dart';
import '../../data/app_services.dart';
import '../../data/update_settings.dart';
import 'update_service.dart';

final updateServiceProvider = Provider(
  (ref) => UpdateService(ref.watch(httpClientProvider)),
);

/// 手动检查更新（设置页）。返回是否发现新版本。
Future<bool> checkForUpdates(BuildContext context, {bool quiet = false}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final settings =
      container.read(updateSettingsProvider).value ?? const UpdateSettings();
  ScaffoldMessenger.of(context).removeCurrentSnackBar();
  try {
    final release = await container
        .read(updateServiceProvider)
        .latest(includePreview: settings.previewChannel);
    if (!context.mounted) return false;
    if (release == null) {
      if (!quiet) {
        showUpdateMessage(
          context,
          message: settings.previewChannel
              ? '已经是最新的（含预览版）：$appVersion'
              : '已经是最新的正式版：$appVersion',
        );
      }
      return false;
    }
    await showUpdateDialog(context, release);
    return true;
  } catch (error) {
    if (!quiet && context.mounted) {
      showUpdateMessage(
        context,
        message: switch (error) {
          UpdateException() => error.message,
          TimeoutException() => '检查更新超时，请稍后再试。',
          _ => '检查更新失败，请检查网络。',
        },
      );
    }
    return false;
  }
}

void showUpdateMessage(BuildContext context, {required String message}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

Future<void> showUpdateDialog(BuildContext context, AppRelease release) {
  final notes = release.notes.trim();
  return showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text('发现新版本 ${release.label}'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('当前：$appVersion', style: Theme.of(dialog).textTheme.bodySmall),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: SingleChildScrollView(
                  child: Text(
                    notes,
                    style: Theme.of(dialog).textTheme.bodySmall,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(),
          child: const Text('稍后'),
        ),
        FilledButton(
          onPressed: () async {
            final uri = Uri.tryParse(release.url);
            Navigator.of(dialog).pop();
            if (uri != null) {
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            }
          },
          child: const Text('去下载'),
        ),
      ],
    ),
  );
}
