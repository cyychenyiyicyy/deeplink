import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../features/chat/chat_models.dart';

class SessionStore extends GeneratedDatabase {
  SessionStore({QueryExecutor? executor}) : super(executor ?? _openDatabase());

  static LazyDatabase _openDatabase() => LazyDatabase(() async {
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return NativeDatabase.createInBackground(
      File(path.join(directory.path, 'deeplink.sqlite')),
    );
  });

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) => customStatement('''
    CREATE TABLE conversations (
      id TEXT PRIMARY KEY NOT NULL,
      title TEXT NOT NULL,
      model_id TEXT NOT NULL,
      effort TEXT NOT NULL,
      draft TEXT NOT NULL,
      updated_at INTEGER NOT NULL,
      messages TEXT NOT NULL
    )
  '''),
  );

  Future<List<ChatSession>> readSessions() async {
    final rows = await customSelect(
      'SELECT * FROM conversations ORDER BY updated_at DESC',
    ).get();
    return [
      for (final row in rows)
        ChatSession(
          id: row.read<String>('id'),
          title: row.read<String>('title'),
          modelId: row.read<String>('model_id'),
          effort: ThinkingEffort.values.byName(row.read<String>('effort')),
          draft: row.read<String>('draft'),
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            row.read<int>('updated_at'),
          ),
          messages: [
            for (final message
                in jsonDecode(row.read<String>('messages')) as List)
              ChatMessage.fromJson(message as Map<String, dynamic>),
          ],
        ),
    ];
  }

  Future<void> saveSession(ChatSession session) => customStatement(
    '''
    INSERT INTO conversations (id, title, model_id, effort, draft, updated_at, messages)
    VALUES (?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET
      title = excluded.title, model_id = excluded.model_id, effort = excluded.effort,
      draft = excluded.draft, updated_at = excluded.updated_at, messages = excluded.messages
  ''',
    [
      session.id,
      session.title,
      session.modelId,
      session.effort.name,
      session.draft,
      session.updatedAt.millisecondsSinceEpoch,
      jsonEncode([for (final message in session.messages) message.toJson()]),
    ],
  );
}
