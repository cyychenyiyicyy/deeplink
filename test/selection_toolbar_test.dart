// ignore_for_file: deprecated_member_use
import 'package:deeplink/app_localizations.dart';
import 'package:deeplink/features/messages/message_content.dart';
import 'package:flutter/material.dart' as sdk_ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('长按消息正文能出选择条，而不是盖一层灰屏', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: const [Locale('zh')],
        localizationsDelegates: deeplinkLocalizationsDelegates,
        home: const Scaffold(
          body: SingleChildScrollView(
            child: MessageContent(
              '长按这段正文应该能选中文字。\n\n'
              '第二段里有 English words，也有 inline code。',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.byType(sdk_ui.SelectableText).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 0.2.0-dev.13 的真机 bug：正文用的是 flutter_markdown_plus 里那份 SDK Material，
    // 选择条又被插到根 Overlay 上，取不到 SDK 的 MaterialLocalizations 就 build 失败；
    // 选择条那层是全屏 _CaptureAll，于是 release 下整屏糊上一层 0xF0C0C0C0 的灰底，
    // 点什么都没反应，只能按返回键。
    expect(tester.takeException(), isNull);
    expect(find.byType(ErrorWidget), findsNothing);
    expect(find.byType(sdk_ui.TextSelectionToolbar), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
  });
}
