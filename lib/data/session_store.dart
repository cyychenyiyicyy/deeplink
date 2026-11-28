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
  int get schemaVersion => 3;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement('''
    CREATE TABLE conversations (
      id TEXT PRIMARY KEY NOT NULL,
      title TEXT NOT NULL,
      provider_id TEXT NOT NULL DEFAULT 'deepseek',
      model_id TEXT NOT NULL,
      effort TEXT NOT NULL,
      draft TEXT NOT NULL,
      search_enabled INTEGER NOT NULL DEFAULT 0,
      updated_at INTEGER NOT NULL,
      messages TEXT NOT NULL
    )
  ''');
      await _createRemoteCache();
    },
    onUpgrade: (_, from, to) async {
      if (from < 2) {
        await customStatement(
          "ALTER TABLE conversations ADD COLUMN provider_id TEXT NOT NULL DEFAULT 'deepseek'",
        );
      }
      if (from < 3) {
        await customStatement(
          'ALTER TABLE conversations ADD COLUMN search_enabled INTEGER NOT NULL DEFAULT 0',
        );
        await _createRemoteCache();
      }
    },
  );

  Future<void> _createRemoteCache() => customStatement('''
    CREATE TABLE remote_cache (
      scope TEXT NOT NULL,
      entry TEXT NOT NULL,
      payload TEXT NOT NULL,
      updated INTEGER NOT NULL,
      PRIMARY KEY (scope, entry)
    )
  ''');

  Future<Map?> readRemoteCache(String scope, String entry) async {
    final row = await customSelect(
      'SELECT payload FROM remote_cache WHERE scope = ? AND entry = ?',
      variables: [Variable.withString(scope), Variable.withString(entry)],
    ).getSingleOrNull();
    if (row == null) return null;
    final data = jsonDecode(row.read<String>('payload'));
    return data is Map ? data : null;
  }

  Future<void> saveRemoteCache(
    String scope,
    String entry,
    Map<String, Object?> data,
  ) async {
    final json = jsonEncode(data);
    if (json.length > 1800000) return;
    await transaction(() async {
      await customStatement(
        '''
        INSERT INTO remote_cache(scope,entry,payload,updated) VALUES (?, ?, ?, ?)
        ON CONFLICT(scope,entry) DO UPDATE SET payload=excluded.payload,updated=excluded.updated
      ''',
        [scope, entry, json, DateTime.now().millisecondsSinceEpoch],
      );
      await customStatement('''
        DELETE FROM remote_cache WHERE rowid IN (
          SELECT rowid FROM remote_cache ORDER BY updated DESC,rowid DESC LIMIT -1 OFFSET 96
        )
      ''');
    });
  }

  Future<int> remoteCacheCount() async => (await customSelect(
    'SELECT COUNT(*) AS total FROM remote_cache',
  ).getSingle()).read<int>('total');

  Future<void> clearRemoteCache() =>
      customStatement('DELETE FROM remote_cache');

  Future<List<ChatSession>> readSessions() async {
    final rows = await customSelect(
      'SELECT * FROM conversations ORDER BY updated_at DESC',
    ).get();
    return [
      for (final row in rows)
        ChatSession(
          id: row.read<String>('id'),
          title: row.read<String>('title'),
          providerId: row.read<String>('provider_id'),
          modelId: row.read<String>('model_id'),
          effort: ThinkingEffort.values.byName(row.read<String>('effort')),
          draft: row.read<String>('draft'),
          searchEnabled: row.read<int>('search_enabled') == 1,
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
    INSERT INTO conversations (id, title, provider_id, model_id, effort, draft, search_enabled, updated_at, messages)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET
      title = excluded.title, provider_id = excluded.provider_id, model_id = excluded.model_id, effort = excluded.effort,
      draft = excluded.draft, search_enabled = excluded.search_enabled, updated_at = excluded.updated_at, messages = excluded.messages
  ''',
    [
      session.id,
      session.title,
      session.providerId,
      session.modelId,
      session.effort.name,
      session.draft,
      session.searchEnabled ? 1 : 0,
      session.updatedAt.millisecondsSinceEpoch,
      jsonEncode([for (final message in session.messages) message.toJson()]),
    ],
  );
}
