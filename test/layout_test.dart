import 'package:deeplink/features/chat/chat_controller.dart';
import 'package:deeplink/features/chat/chat_models.dart';
import 'package:deeplink/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ExampleChat extends ChatController {
  ThinkingEffort? selected;

  @override
  Future<ChatState> build() async => ChatState(
    sessions: [ChatSession(id: 'sample', updatedAt: DateTime(2026, 11, 28))],
    activeId: 'sample',
  );

  @override
  void setEffort(ThinkingEffort effort) {
    selected = effort;
    final current = state.requireValue;
    state = AsyncData(
      current.copyWith(sessions: [current.active.copyWith(effort: effort)]),
    );
  }
}

void main() {
  testWidgets('chat exposes history on phones and a side pane on tablets', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(390, 780));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [chatProvider.overrideWith(_ExampleChat.new)],
        child: const DeeplinkApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byTooltip('Deeplink'), findsNothing);
    expect(find.byTooltip('会话历史'), findsOneWidget);
    expect(find.text('配置 API Key'), findsOneWidget);

    await tester.binding.setSurfaceSize(const Size(1160, 760));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byTooltip('Deeplink'), findsOneWidget);
    expect(find.text('搜索会话'), findsOneWidget);
    expect(find.byTooltip('会话历史'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the model sheet changes effort and opens the model list separately',
    (tester) async {
      final chat = _ExampleChat();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [chatProvider.overrideWith(() => chat)],
          child: const DeeplinkApp(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ActionChip));
      await tester.pumpAndSettle();
      final slider = tester.widget<Slider>(find.byType(Slider));
      expect(slider.divisions, 3);
      slider.onChanged!(2);
      await tester.pumpAndSettle();
      expect(chat.selected, ThinkingEffort.high);
      await tester.tap(find.widgetWithText(ListTile, 'DeepSeek Flash'));
      await tester.pumpAndSettle();
      expect(find.byType(Slider), findsNothing);
      expect(find.text('选择模型'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
