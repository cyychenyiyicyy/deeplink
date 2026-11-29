import 'package:deeplink/features/hosts/dsh_client.dart';
import 'package:deeplink/features/hosts/session_control_sheets.dart';
import 'package:deeplink/features/hosts/session_controls.dart';
import 'package:deeplink/features/hosts/session_controls.dart'
    show SessionControls;
import 'package:deeplink/ui/deeplink_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

DshHostConnection _link() => DshHostConnection(
  origin: Uri.https('example.test'),
  transport: '示例主机',
  call: (endpoint, args) async => null,
  watch: (endpoint, args) async* {},
  close: () async {},
);

void main() {
  testWidgets('胶囊那一排撑满整行、贴着左边（不居中）', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controls = SessionControls(_link());
    addTearDown(controls.dispose);
    // 不联网：直接当作已经读完（模型/权限都还是默认文案）。
    controls.loading = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const Spacer(),
              // 和会话页一样：Column 默认居中放子项。
              RemoteControlBar(
                controls: controls,
                composing: false,
                enabled: true,
              ),
              const SizedBox(height: 60),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    final bar = tester.getRect(find.byType(RemoteControlBar));
    final first = tester.getRect(find.byType(DlCapsule).first);
    // 整行撑满：否则横向滚动视图会缩到内容宽度，被 Column 居中。
    expect(bar.left, 0);
    expect(bar.width, 420);
    // 第一个胶囊就贴在行首的 12px 内边距上。
    expect(first.left, closeTo(12, 1));
  });
}
