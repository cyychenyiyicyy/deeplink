import 'package:deeplink/features/chat/chat_controller.dart';
import 'package:deeplink/features/chat/chat_models.dart';
import 'package:deeplink/features/models/model_catalog.dart';
import 'package:deeplink/features/settings/settings_page.dart';
import 'package:deeplink/main.dart';
import 'package:deeplink/ui/deeplink_ui.dart';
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

class _OnlineDirectory extends ModelCatalogController {
  @override
  Future<ModelCatalog> build() async => const ModelCatalog(
    {
      'openai': ModelEndpoint(
        'openai',
        'OpenAI',
        'https://api.openai.com/v1',
        ModelProtocol.openai,
        catalogId: 'openai',
      ),
    },
    {},
    isOnline: true,
  );

  @override
  Future<void> refreshDirectory({bool force = false}) async {}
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
      await tester.tap(find.byType(DlCapsule).first);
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

  testWidgets('advanced provider fields line up on a narrow phone', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(320, 560));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          chatProvider.overrideWith(_ExampleChat.new),
          modelCatalogProvider.overrideWith(_OnlineDirectory.new),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsPage())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加供应商'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OpenAI'));
    await tester.pumpAndSettle();
    expect(find.text('API 地址'), findsNothing);
    await tester.tap(find.text('高级选项'));
    await tester.pumpAndSettle();
    final input = find.widgetWithText(TextField, 'API 地址');
    final protocol = find.byType(DropdownButtonFormField<ModelProtocol>);
    expect(input, findsOneWidget);
    expect(protocol, findsOneWidget);
    expect(tester.getSize(input).width, tester.getSize(protocol).width);
    expect(tester.takeException(), isNull);
  });
}
