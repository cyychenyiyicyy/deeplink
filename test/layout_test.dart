import 'package:deeplink/features/chat/chat_controller.dart';
import 'package:deeplink/features/chat/chat_models.dart';
import 'package:deeplink/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ExampleChat extends ChatController {
  @override
  Future<ChatState> build() async => ChatState(
    sessions: [ChatSession(id: 'sample', updatedAt: DateTime(2026, 11, 28))],
    activeId: 'sample',
    hasKey: false,
  );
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
    expect(find.byTooltip('会话历史'), findsOneWidget);
    expect(find.text('配置 API Key'), findsOneWidget);

    await tester.binding.setSurfaceSize(const Size(1160, 760));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('搜索会话'), findsOneWidget);
    expect(find.byTooltip('会话历史'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
