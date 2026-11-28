import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../data/app_services.dart';
import '../../data/session_store.dart';

final hostCacheProvider = Provider(
  (ref) =>
      HostCache(ref.watch(sessionStoreProvider), ref.watch(secretsProvider)),
);

class HostCache {
  HostCache(this.store, this._settings);
  final SessionStore store;
  final FlutterSecureStorage _settings;
  static const _enabledKey = 'deeplink.remote.cache.enabled';
  bool? _enabled;

  Future<bool> get enabled async =>
      _enabled ??= await _settings.read(key: _enabledKey) != 'false';

  Future<void> setEnabled(bool value) async {
    await _settings.write(key: _enabledKey, value: '$value');
    _enabled = value;
  }

  Future<Map?> read(String scope, String entry) async {
    try {
      return await enabled ? await store.readRemoteCache(scope, entry) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(
    String scope,
    String entry,
    Map<String, Object?> value,
  ) async {
    try {
      if (await enabled) await store.saveRemoteCache(scope, entry, value);
    } catch (_) {
      // Cache failures never stop an authenticated remote session.
    }
  }
}
