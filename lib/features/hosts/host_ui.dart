import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'dsh_client.dart';

String hostError(Object error) => switch (error) {
  DshException() => error.message,
  TimeoutException() => '主机响应超时，请重试。',
  _ => '主机连接中断或返回了无效数据。',
};

void showHostError(BuildContext context, Object error) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(hostError(error))));

Future<String?> hostInput(
  BuildContext context,
  String title,
  String label, {
  String initial = '',
  bool allowEmpty = false,
}) async {
  var draft = initial;
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextFormField(
        initialValue: initial,
        autofocus: true,
        decoration: InputDecoration(labelText: label),
        onChanged: (value) => draft = value.trim(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (allowEmpty || draft.isNotEmpty) {
              Navigator.of(context).pop(draft);
            }
          },
          child: const Text('确认'),
        ),
      ],
    ),
  );
}
