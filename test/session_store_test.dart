import 'package:deeplink/data/session_store.dart';
import 'package:deeplink/features/chat/chat_models.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'SQLite restores drafts and marks interrupted replies as stopped',
    () async {
      final store = SessionStore(executor: NativeDatabase.memory());
      addTearDown(store.close);
      final session = ChatSession(
        id: 's1',
        updatedAt: DateTime(2026, 11, 28),
        title: '测试会话',
        modelId: 'deepseek-v4-pro',
        effort: ThinkingEffort.high,
        messages: const [
          ChatMessage(role: MessageRole.user, text: '你好'),
          ChatMessage(
            role: MessageRole.assistant,
            text: '部分内容',
            reasoning: '思考',
            status: ReplyStatus.generating,
          ),
        ],
      );
      await store.saveSession(session);
      await store.saveSession(session.copyWith(draft: '后续问题'));
      final restored = (await store.readSessions()).single;
      expect(restored.title, '测试会话');
      expect(restored.effort, ThinkingEffort.high);
      expect(restored.draft, '后续问题');
      expect(restored.messages.last.text, '部分内容');
      expect(restored.messages.last.status, ReplyStatus.stopped);
    },
  );
}
