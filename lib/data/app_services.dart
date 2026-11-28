import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../features/chat/deepseek_client.dart';
import '../features/hosts/dsh_client.dart';
import 'session_store.dart';

final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final sessionStoreProvider = Provider<SessionStore>((ref) {
  final store = SessionStore();
  ref.onDispose(() => unawaited(store.close()));
  return store;
});

final secretsProvider = Provider((ref) => const FlutterSecureStorage());

final deepSeekClientProvider = Provider(
  (ref) => DeepSeekClient(ref.watch(httpClientProvider)),
);

final dshClientProvider = Provider(
  (ref) => DshClient(ref.watch(httpClientProvider)),
);
