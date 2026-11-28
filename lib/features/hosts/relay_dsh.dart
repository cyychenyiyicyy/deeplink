import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'dsh_client.dart';
import 'noise_ik.dart';

const defaultRelayServer = 'https://dsh.r2049.cn';

class RelayLoginProvider {
  const RelayLoginProvider(this.id, this.name, this._qrPath);
  final String id;
  final String name;
  final Uri _qrPath;
}

class RelayAuthorization {
  const RelayAuthorization._(this._server, this._id, this.url, this.expiresAt);
  final Uri _server;
  final String _id;
  final Uri url;
  final DateTime expiresAt;
}

class _RelayHttpException extends DshException {
  _RelayHttpException(this.status) : super('Remote 服务返回 HTTP $status。');
  final int status;
}

class RelayDevice {
  const RelayDevice(this.id, this.name, this.platform);
  final String id;
  final String name;
  final String platform;
}

class RelayAccount {
  const RelayAccount._(
    this.server,
    this._access,
    this._device,
    this._identity,
    this.devices,
  );

  final Uri server;
  final String _access;
  final String _device;
  final SimpleKeyPair _identity;
  final List<RelayDevice> devices;
}

class RelayDshClient {
  RelayDshClient(this._http, this._secrets);

  final http.Client _http;
  final FlutterSecureStorage _secrets;
  static const _lastHostKey = 'deeplink.relay.last-host';
  static const _serverKey = 'deeplink.relay.recent-server';
  final _restoring = <String, Future<RelayAccount?>>{};

  String _loginKey(Uri server) =>
      'deeplink.relay.signed-in.${dshBase64(utf8.encode(server.toString()))}';

  Future<void> logout(String address) async {
    await _secrets.delete(key: _loginKey(_server(address)));
    await forgetLastHost();
  }

  Future<void> forgetLastHost() => _secrets.delete(key: _lastHostKey);
  Future<String?> recentServer() => _secrets.read(key: _serverKey);

  Future<void> rememberHost(RelayAccount account, RelayDevice host) =>
      _secrets.write(
        key: _lastHostKey,
        value: jsonEncode({
          'server': account.server.toString(),
          'device': account._device,
          'host': host.id,
          'name': host.name,
          'platform': host.platform,
        }),
      );

  Future<Map?> _lastHost() async {
    final saved = await _secrets.read(key: _lastHostKey);
    if (saved == null) return null;
    final data = jsonDecode(saved);
    if (data is! Map ||
        data['server'] is! String ||
        data['host'] is! String ||
        data['device'] is! String) {
      return null;
    }
    return data;
  }

  Future<DshHostConnection?> restoreLastHost() async {
    final data = await _lastHost();
    if (data == null) return null;
    final account = await restore(data['server'] as String);
    if (account == null || account._device != data['device']) return null;
    final host = account.devices
        .where((item) => item.id == data['host'])
        .firstOrNull;
    if (host == null) throw const DshException('上次连接的主机已不在账号列表中。');
    return connect(account, host, (_) async => false);
  }

  Future<DshHostConnection?> lastCachedHost() async {
    final data = await _lastHost();
    if (data == null) return null;
    final server = _server(data['server'] as String);
    final stored = await _secrets.read(key: _loginKey(server));
    if (stored == null) return null;
    final login = jsonDecode(stored);
    if (login is! Map || login['device'] != data['device']) return null;
    return DshHostConnection(
      origin: server,
      transport: 'DSH Remote · ${data['name'] ?? server.host}',
      cacheIdentity: 'relay:${data['device']}:${data['host']}',
      cachedOnly: true,
      call: (_, _) async => throw const DshException('主机暂未连接。'),
      watch: (_, _) => const Stream<Object?>.empty(),
      close: () async {},
      reconnect: () async =>
          await restoreLastHost() ??
          (throw const DshException('请重新登录。', retryable: false)),
    );
  }

  Future<RelayAccount?> restore(String address) async {
    final server = _server(address);
    final key = _loginKey(server);
    final operation = _restoring[key] ??= _restore(server, key);
    try {
      return await operation;
    } finally {
      if (identical(_restoring[key], operation)) _restoring.remove(key);
    }
  }

  Future<RelayAccount?> _restore(Uri server, String key) async {
    final saved = await _secrets.read(key: key);
    if (saved == null) return null;
    final data = jsonDecode(saved);
    if (data is! Map ||
        data['device'] is! String ||
        data['seed'] is! String ||
        data['access'] is! String ||
        data['refresh'] is! String) {
      return null;
    }
    final device = data['device'] as String;
    final seed = data['seed'] as String;
    var access = data['access'] as String;
    List<RelayDevice> hosts;
    try {
      hosts = await _loadHosts(server, access);
    } on _RelayHttpException catch (error) {
      if (error.status != 401) rethrow;
      final Map response;
      try {
        response = await _request(
          server,
          '/api/v1/auth/refresh',
          body: {'deviceId': device, 'refreshToken': data['refresh']},
        );
      } on _RelayHttpException catch (error) {
        if (error.status == 401 || error.status == 403) {
          throw const DshException('登录已过期，请重新登录。', retryable: false);
        }
        rethrow;
      }
      if (response case {
        'accessToken': final String next,
        'refreshToken': final String refresh,
      }) {
        access = next;
        if (await _secrets.read(key: key) != saved) return null;
        await _saveLogin(server, device, seed, access, refresh);
        hosts = await _loadHosts(server, access);
      } else {
        throw const DshException('服务器未能刷新登录状态。');
      }
    }
    return RelayAccount._(
      server,
      access,
      device,
      await X25519().newKeyPairFromSeed(dshUnbase64(seed)),
      hosts,
    );
  }

  Future<void> _saveLogin(
    Uri server,
    String device,
    String seed,
    String access,
    String refresh,
  ) async {
    await _secrets.write(
      key: _loginKey(server),
      value: jsonEncode({
        'device': device,
        'seed': seed,
        'access': access,
        'refresh': refresh,
      }),
    );
    await _secrets.write(key: _serverKey, value: server.toString());
  }

  Uri _server(String address) {
    final value = address.trim();
    final server = Uri.tryParse(value.isEmpty ? defaultRelayServer : value);
    if (server == null ||
        server.scheme != 'https' ||
        server.host.isEmpty ||
        server.userInfo.isNotEmpty ||
        server.hasQuery ||
        server.hasFragment) {
      throw const DshException('请输入 DSH Remote 的 HTTPS 服务地址。');
    }
    return server;
  }

  Future<List<RelayLoginProvider>> loginProviders(String address) async {
    final server = _server(address);
    try {
      final body = await _request(server, '/api/v1/auth/oauth/providers');
      if (body['items'] is! List) {
        throw const DshException('服务器没有返回登录方式。');
      }
      final providers = <String, RelayLoginProvider>{};
      for (final row in (body['items'] as List).whereType<Map>()) {
        final id = row['id'];
        final name = row['displayName'];
        final qr = _authPath(row['qrStartUrl']);
        if (id is String &&
            RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$').hasMatch(id) &&
            name is String &&
            name.trim().isNotEmpty &&
            qr != null) {
          providers[id] = RelayLoginProvider(id, name.trim(), qr);
        }
      }
      return providers.values.toList(growable: false);
    } on _RelayHttpException catch (error) {
      if (error.status != 404) rethrow;
      final results = await Future.wait([
        _legacyLogin(server, 'zhihu', '知乎', '/api/v1/auth/oauth/status'),
        _legacyLogin(
          server,
          'github',
          'GitHub',
          '/api/v1/auth/oauth/github/status',
        ),
      ]);
      return results.whereType<RelayLoginProvider>().toList(growable: false);
    }
  }

  Future<RelayLoginProvider?> _legacyLogin(
    Uri server,
    String id,
    String name,
    String path,
  ) async {
    try {
      final result = await _request(server, path);
      return result['configured'] == true
          ? RelayLoginProvider(
              id,
              name,
              Uri(
                path: '/api/v1/auth/oauth/qr/start',
                queryParameters: {'provider': id},
              ),
            )
          : null;
    } on _RelayHttpException catch (error) {
      if (error.status != 404) rethrow;
      return null;
    }
  }

  Future<RelayAuthorization> beginAuthorization(
    String address,
    RelayLoginProvider provider,
  ) async {
    final server = _server(address);
    final result = await _request(
      server,
      provider._qrPath.path,
      query: provider._qrPath.hasQuery
          ? provider._qrPath.queryParameters
          : null,
      body: {},
    );
    final id = result['qrId'];
    final expires = result['expiresIn'];
    final scan = result['scanUrl'];
    final url = scan is String && !RegExp(r'[\x00-\x20\x7f\\]').hasMatch(scan)
        ? Uri.tryParse(scan)
        : null;
    final prefix = server.path.replaceFirst(RegExp(r'/+$'), '');
    if (id is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{20,512}$').hasMatch(id) ||
        expires is! int ||
        expires < 1 ||
        (result['provider'] != null && result['provider'] != provider.id) ||
        url == null ||
        url.scheme != 'https' ||
        !url.hasAuthority ||
        url.origin != server.origin ||
        url.userInfo.isNotEmpty ||
        !url.path.startsWith('$prefix/')) {
      throw const DshException('授权会话格式有误，请重试。');
    }
    return RelayAuthorization._(
      server,
      id,
      url,
      DateTime.now().add(Duration(seconds: min(expires, 1800))),
    );
  }

  Future<RelayAccount?> pollAuthorization(
    RelayAuthorization authorization, {
    required bool Function() active,
  }) async {
    if (!active()) return null;
    if (!DateTime.now().isBefore(authorization.expiresAt)) {
      throw const DshException('授权已过期，请重新开始。');
    }
    final server = authorization._server;
    final result = await _request(
      server,
      '/api/v1/auth/oauth/qr/${authorization._id}',
    );
    if (!active() || result['status'] == 'pending') return null;
    if (result['status'] == 'expired') {
      throw const DshException('授权已过期，请重新开始。');
    }
    final token = result['token'];
    if (result['status'] != 'complete' ||
        token is! String ||
        token.length < 16) {
      throw const DshException('服务器没有返回有效的授权凭据。');
    }
    final profile = await _request(server, '/api/v1/auth/me', token: token);
    final account = profile['account'];
    if (!active()) return null;
    if (account is! String || account.trim().isEmpty) {
      throw const DshException('服务器没有返回账号信息。');
    }
    return _registerAndLoadHosts(server, account.trim(), token);
  }

  Future<RelayAccount> login(
    String address,
    String email,
    String password,
  ) async {
    final server = _server(address);
    if (email.trim().isEmpty || password.isEmpty) {
      throw const DshException('请输入邮箱和密码。');
    }
    final login = await _request(
      server,
      '/api/v1/auth/login',
      body: {'email': email.trim(), 'password': password},
    );
    if (login['token'] case final String token when token.isNotEmpty) {
      return _registerAndLoadHosts(server, email.trim(), token);
    }
    throw const DshException('DSH Remote 未返回有效的账号凭据。');
  }

  Future<RelayAccount> _registerAndLoadHosts(
    Uri server,
    String account,
    String accountToken,
  ) async {
    final key =
        'dsh.relay.device.${dshBase64(utf8.encode('$server|${account.toLowerCase()}'))}';
    final stored = await _secrets.read(key: key);
    final identityData = stored == null ? null : jsonDecode(stored);
    final device = identityData is Map
        ? identityData['id'] as String
        : dshRequestId(device: true);
    final identity = identityData is Map
        ? await X25519().newKeyPairFromSeed(
            dshUnbase64(identityData['seed'] as String),
          )
        : await X25519().newKeyPair();
    if (stored == null) {
      await _secrets.write(
        key: key,
        value: jsonEncode({
          'id': device,
          'seed': dshBase64(await identity.extractPrivateKeyBytes()),
        }),
      );
    }
    final response = await _request(
      server,
      '/api/v1/devices/register',
      token: accountToken,
      body: {
        'v': 1,
        'device': {
          'deviceId': device,
          'role': 'client',
          'name': 'Deeplink',
          'platform': Platform.isAndroid ? 'Android' : Platform.operatingSystem,
          'identityKey': dshBase64((await identity.extractPublicKey()).bytes),
          'clientVersion': '0.2.0',
        },
      },
    );
    if (response['accessToken'] case final String access) {
      if (response['refreshToken'] case final String refresh
          when refresh.isNotEmpty) {
        await _saveLogin(
          server,
          device,
          dshBase64(await identity.extractPrivateKeyBytes()),
          access,
          refresh,
        );
      }
      return RelayAccount._(
        server,
        access,
        device,
        identity,
        await _loadHosts(server, access),
      );
    }
    throw const DshException('DSH Remote 未返回有效的设备凭据。');
  }

  Future<List<RelayDevice>> _loadHosts(Uri server, String access) async {
    final hosts = <String, RelayDevice>{};
    String? cursor;
    for (var page = 0; page < 20; page++) {
      final result = await _request(
        server,
        '/api/v1/devices',
        token: access,
        query: {'limit': '100', 'cursor': ?cursor},
      );
      if (result['items'] is! List) {
        throw const DshException('Remote 服务没有返回设备列表。');
      }
      for (final row in result['items'] as List) {
        if (row case {'role': 'host', 'deviceId': final String id}) {
          hosts[id] = RelayDevice(
            id,
            row['name'] as String? ?? id,
            row['platform'] as String? ?? '',
          );
        }
      }
      final next = result['nextCursor'];
      if (next is! String || next.isEmpty || next == cursor) break;
      cursor = next;
    }
    return hosts.values.toList(growable: false);
  }

  Future<DshHostConnection> connect(
    RelayAccount account,
    RelayDevice host,
    Future<bool> Function(String fingerprint) trust,
  ) async {
    final body = await _request(
      account.server,
      '/api/v1/devices/${Uri.encodeComponent(host.id)}',
      token: account._access,
    );
    final device = body['device'] is Map ? body['device'] as Map : body;
    final value = device['identityKey'];
    if (device['deviceId'] != host.id || value is! String) {
      throw const DshException('主机身份资料不匹配。');
    }
    final publicKey = dshUnbase64(value);
    if (publicKey.length != 32) throw const DshException('主机 X25519 公钥格式有误。');
    final pin =
        'dsh.relay.host.${dshBase64(utf8.encode('${account.server}|${host.id}'))}';
    final known = await _secrets.read(key: pin);
    if (known != null && known != value) {
      throw const DshException('主机公钥已变化，请核对主机身份。', retryable: false);
    }
    if (known == null &&
        !await trust(
          'SHA256:${dshBase64((await Sha256().hash(publicKey)).bytes)}',
        )) {
      throw const DshException('未确认主机身份。', retryable: false);
    }
    final link = _RelayLink(account, host);
    try {
      await link.connect(SimplePublicKey(publicKey, type: KeyPairType.x25519));
      if (known == null) await _secrets.write(key: pin, value: value);
      return DshHostConnection(
        origin: account.server,
        transport: 'DSH Remote · ${host.name}',
        cacheIdentity: 'relay:${account._device}:${host.id}',
        closed: link.closed,
        reconnect: () async {
          final current = await restore(account.server.toString()) ?? account;
          if (current._device != account._device) {
            throw const DshException('当前登录账号已更换。', retryable: false);
          }
          return connect(current, host, (_) async => false);
        },
        call: (method, args) async => unwrapDshResult(
          await link.rpc('harness.remote.call', {
            'endpoint': method,
            'payload': {'args': args},
          }),
        ),
        watch: link.watch,
        close: link.close,
      );
    } catch (_) {
      await link.close();
      rethrow;
    }
  }

  Future<Map> _request(
    Uri server,
    String path, {
    String? token,
    Map<String, Object?>? body,
    Map<String, String>? query,
  }) async {
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      body == null ? 'GET' : 'POST',
      _endpoint(server, path).replace(queryParameters: query),
      abortTrigger: abort.future,
    )..followRedirects = false;
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    try {
      final result = await _http
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 20));
      if (result.statusCode < 200 || result.statusCode >= 300) {
        throw _RelayHttpException(result.statusCode);
      }
      final json = jsonDecode(utf8.decode(result.bodyBytes));
      if (json is! Map) throw const DshException('Remote 服务返回了无效数据。');
      return json;
    } finally {
      abort.complete();
    }
  }
}

Uri? _authPath(Object? value) {
  if (value is! String ||
      !value.startsWith('/api/v1/auth/') ||
      RegExp(r'[\x00-\x20\x7f\\#]').hasMatch(value) ||
      value
          .split('?')
          .first
          .split('/')
          .any(
            (segment) =>
                segment == '.' || segment == '..' || segment.contains('%'),
          )) {
    return null;
  }
  return Uri.tryParse(value);
}

Uri _endpoint(Uri server, String path) => server.replace(
  path: '${server.path.replaceFirst(RegExp(r'/+$'), '')}$path',
);

class _RelayLink {
  _RelayLink(this._account, this._host);

  final RelayAccount _account;
  final RelayDevice _host;
  final _incoming = StreamController<(WebSocket, Object?)>();
  late final _reader = StreamIterator(_incoming.stream);
  final _sockets = <WebSocket>[];
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _pending = <String, Completer<Object?>>{};
  final _streams = <String, StreamController<Object?>>{};
  late WebSocket _control;
  WebSocket? _data;
  late String _connection;
  late NoiseTransport _noise;
  bool _closed = false;
  final _closedSignal = Completer<void>();
  Future<void> get closed => _closedSignal.future;
  int _sent = 0;
  int _received = -1;
  int _fragmentId = 1;
  final _fragments = _Fragments();
  Future<void> _outgoing = Future.value();
  static const _deadline = Duration(seconds: 25);

  Future<void> connect(SimplePublicKey hostKey) async {
    _control = await _socket(
      _endpoint(_account.server, '/ws/v1/connect').replace(scheme: 'wss'),
    );
    _send(_control, 'hello', {
      'role': 'client',
      'deviceId': _account._device,
      'accessToken': _account._access,
      'protocols': [1],
      'capabilities': ['transport.relay', 'transport.relay.attach'],
      'clientVersion': '0.2.0',
    });
    final hello = await _until('hello.ack');
    if (hello['protocol'] != 1 ||
        !(hello['capabilities'] is List &&
            (hello['capabilities'] as List).contains('transport.relay'))) {
      throw const DshException('Remote 服务未启用兼容的中继协议。');
    }
    _send(_control, 'connect.request', {
      'hostDeviceId': _host.id,
      'preferredTransports': ['relay'],
    });
    final accepted = await _until('connect.accepted');
    _connection = accepted['connectionId'] as String;
    if (accepted case {
      'relayEndpoint': final String endpoint,
      'relayTicket': final String ticket,
    }) {
      final uri = Uri.tryParse(endpoint);
      if (uri == null ||
          uri.scheme != 'wss' ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          uri.hasFragment) {
        throw const DshException('中继节点地址无效。');
      }
      final data = await _socket(uri);
      _data = data;
      _send(data, 'relay.attach', {
        'connectionId': _connection,
        'deviceId': _account._device,
        'peerDeviceId': _host.id,
        'ticket': ticket,
      });
      final ready = await _until('relay.ready');
      if (ready['connectionId'] != _connection ||
          (accepted['relayEpoch'] != null &&
              ready['epoch'] != accepted['relayEpoch'])) {
        throw const DshException('中继确认了不同的连接。');
      }
    }
    _send(_control, 'transport.selected', {
      'connectionId': _connection,
      'targetDeviceId': _host.id,
      'transport': 'relay',
    });
    final prologue = utf8.encode(
      'DSH-REMOTE\x00v=1\x00connection=$_connection\x00host=${_host.id}\x00client=${_account._device}',
    );
    final noise = NoiseIkInitiator(_account._identity, hostKey, prologue);
    final start = await noise.start();
    _send(_control, 'secure.handshake', {
      'connectionId': _connection,
      'targetDeviceId': _host.id,
      'step': 1,
      'data': dshBase64(start),
    });
    final response = await _until('secure.handshake');
    if (response['connectionId'] != _connection ||
        response['targetDeviceId'] != _account._device ||
        response['step'] != 2) {
      throw const DshException('中继握手信息与当前设备不匹配。');
    }
    _noise = await noise.finish(dshUnbase64(response['data'] as String));
    unawaited(_consume());
  }

  Future<WebSocket> _socket(Uri address) async {
    final socket = await WebSocket.connect(address.toString())
        .timeout(_deadline);
    socket.pingInterval = const Duration(seconds: 25);
    _sockets.add(socket);
    _subscriptions.add(
      socket.listen(
        (data) {
          if (!_closed) _incoming.add((socket, data));
        },
        onDone: () {
          if (!_closed) {
            _incoming.addError(const DshException('DSH Remote 中继已断开。'));
          }
        },
        onError: (Object error) {
          if (!_closed) _incoming.addError(error);
        },
      ),
    );
    return socket;
  }

  Future<Map> _until(String type) async {
    final deadline = DateTime.now().add(_deadline);
    while (true) {
      final remaining = deadline.difference(DateTime.now());
      if (remaining.isNegative) throw TimeoutException('DSH Remote handshake');
      if (!await _reader.moveNext().timeout(remaining)) {
        throw const DshException('中继在握手期间关闭。');
      }
      final (socket, raw) = _reader.current;
      final frame = _readFrame(raw);
      final payload = frame['payload'] as Map;
      if (frame['type'] == type) return payload;
      _controlEvent(socket, frame['type'], payload);
    }
  }

  Map _readFrame(Object? value, {int maximum = 1024 * 1024}) {
    if (value is! String || value.length > maximum) {
      throw const DshException('中继帧大小或格式无效。');
    }
    final frame = jsonDecode(value);
    if (frame is! Map || frame['v'] != 1 || frame['payload'] is! Map) {
      throw const DshException('中继帧版本或载荷无效。');
    }
    return frame;
  }

  void _controlEvent(WebSocket socket, Object? type, Map payload) {
    if (type == 'ping') {
      _send(socket, 'pong', Map<String, Object?>.from(payload));
    }
    if (const [
      'error',
      'connect.rejected',
      'relay.detach',
      'connect.closed',
    ].contains(type)) {
      throw DshException(payload['message'] as String? ?? '中继拒绝或关闭了连接。');
    }
  }

  Map<String, Object?> _frame(
    String type,
    Map<String, Object?> payload, [
    String? id,
  ]) => {
    'v': 1,
    'type': type,
    'id': id ?? dshRequestId(),
    'timestamp': DateTime.now().millisecondsSinceEpoch,
    'payload': payload,
  };

  void _send(WebSocket socket, String type, Map<String, Object?> payload) =>
      socket.add(jsonEncode(_frame(type, payload)));

  Future<void> _consume() async {
    try {
      while (await _reader.moveNext()) {
        final (socket, raw) = _reader.current;
        final frame = _readFrame(raw);
        final payload = frame['payload'] as Map;
        if (frame['type'] != 'relay') {
          _controlEvent(socket, frame['type'], payload);
          continue;
        }
        final counter = payload['counter'];
        if (payload['connectionId'] != _connection ||
            payload['targetDeviceId'] != _account._device ||
            counter is! int ||
            counter <= _received) {
          throw const DshException('中继帧的连接或序号无效。');
        }
        _received = counter;
        final decrypted = await _noise.decrypt(
          dshUnbase64(payload['ciphertext'] as String),
        );
        final message = _fragments.receive(decrypted);
        if (message != null) {
          _dispatch(
            _readFrame(utf8.decode(message), maximum: _Fragments.maximum),
          );
        }
      }
    } catch (_) {
      // End pending RPCs and streams on the same path as an explicit disconnect.
    } finally {
      await close();
    }
  }

  void _dispatch(Map frame) {
    final payload = frame['payload'] as Map;
    switch (frame['type']) {
      case 'rpc.response':
        _pending.remove(payload['requestId'])?.complete(payload['result']);
      case 'rpc.error':
        _pending
            .remove(payload['requestId'])
            ?.completeError(
              DshException(payload['message'] as String? ?? '主机请求失败。'),
            );
      case 'event':
        final data = payload['data'];
        if (data is! Map) return;
        final id = data['streamId'];
        if (payload['event'] == 'harness.remote.frame' &&
            data.containsKey('value')) {
          _streams[id]?.add(data['value']);
        }
        if (payload['event'] == 'harness.remote.stream.closed') {
          final stream = _streams.remove(id);
          if (data['reason'] == 'failed') {
            stream?.addError(const DshException('远程数据流已关闭。'));
          }
          unawaited(stream?.close());
        }
      case 'ping':
        unawaited(
          _enqueue(_frame('pong', Map<String, Object?>.from(payload)))
              .catchError((Object _) {}),
        );
    }
  }

  Future<void> _enqueue(Map<String, Object?> message) {
    final pending = _outgoing.then((_) async {
      if (_closed) throw const DshException('中继已断开。');
      final encoded = Uint8List.fromList(utf8.encode(jsonEncode(message)));
      for (final segment in _Fragments.encode(encoded, _fragmentId++)) {
        if (_sent >= 0x7fffffff) throw const DshException('中继需要重新连接以更新密钥。');
        final ciphertext = await _noise.encrypt(segment);
        _send(_data ?? _control, 'relay', {
          'connectionId': _connection,
          'targetDeviceId': _host.id,
          'counter': _sent++,
          'ciphertext': dshBase64(ciphertext),
        });
      }
    });
    _outgoing = pending.catchError((Object _) {});
    return pending;
  }

  Future<Object?> rpc(String method, Map<String, Object?> params) async {
    final id = dshRequestId();
    final result = Completer<Object?>();
    _pending[id] = result;
    unawaited(
      _enqueue(_frame('rpc.request', {'method': method, 'params': params}, id))
          .catchError((Object error) {
            _pending.remove(id)?.completeError(error);
          }),
    );
    try {
      return await result.future.timeout(_deadline);
    } finally {
      _pending.remove(id);
    }
  }

  Stream<Object?> watch(String endpoint, Map<String, Object?> args) async* {
    final id = dshRequestId();
    final events = StreamController<Object?>();
    _streams[id] = events;
    try {
      await rpc('harness.remote.stream.open', {
        'streamId': id,
        'endpoint': endpoint,
        'payload': {'args': args},
      });
      yield* events.stream;
    } finally {
      _streams.remove(id);
      unawaited(events.close());
      if (!_closed) {
        unawaited(
          rpc('harness.remote.stream.close', {
            'streamId': id,
          }).then<void>((_) {}, onError: (Object _) {}),
        );
      }
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _closedSignal.complete();
    for (final item in _pending.values) {
      item.completeError(const DshException('DSH Remote 连接已关闭。'));
    }
    _pending.clear();
    for (final stream in _streams.values) {
      unawaited(stream.close());
    }
    _streams.clear();
    await _reader.cancel();
    await Future.wait(
      _subscriptions.map((subscription) => subscription.cancel()),
    );
    await Future.wait(_sockets.map((socket) => socket.close()));
    unawaited(_incoming.close());
  }
}

class _Fragments {
  static const chunk = 48 * 1024;
  static const maximum = 4 * 1024 * 1024;
  static const magic = [68, 83, 72, 70, 1];
  final _bytes = BytesBuilder(copy: false);
  int _id = 0;
  int _part = 0;
  int _size = 0;

  static Iterable<Uint8List> encode(Uint8List bytes, int id) sync* {
    if (bytes.length > maximum) throw const DshException('中继消息超过大小上限。');
    if (bytes.length <= chunk) {
      yield bytes;
      return;
    }
    final count = (bytes.length / chunk).ceil();
    for (var index = 0; index < count; index++) {
      final data = bytes.sublist(
        index * chunk,
        min((index + 1) * chunk, bytes.length),
      );
      final packet = Uint8List(17 + data.length)
        ..setAll(0, magic)
        ..setAll(17, data);
      ByteData.sublistView(packet)
        ..setUint32(5, id)
        ..setUint16(9, index)
        ..setUint16(11, count)
        ..setUint32(13, bytes.length);
      yield packet;
    }
  }

  Uint8List? receive(Uint8List bytes) {
    if (bytes.length < 5 ||
        bytes[0] != 68 ||
        bytes[1] != 83 ||
        bytes[2] != 72 ||
        bytes[3] != 70) {
      if (_part != 0) throw const DshException('中继分片中断。');
      return bytes;
    }
    if (bytes.length < 17 || bytes[4] != 1) {
      throw const DshException('中继分片头无效。');
    }
    final header = ByteData.sublistView(bytes);
    final id = header.getUint32(5),
        index = header.getUint16(9),
        count = header.getUint16(11),
        size = header.getUint32(13);
    if (id == 0 ||
        size <= chunk ||
        size > maximum ||
        count != (size / chunk).ceil() ||
        index >= count ||
        bytes.length != 17 + min(chunk, size - index * chunk)) {
      throw const DshException('中继分片数据无效。');
    }
    if (_part == 0) {
      _id = id;
      _size = size;
    }
    if (_id != id || _size != size || index != _part) {
      throw const DshException('中继分片顺序有误。');
    }
    _bytes.add(bytes.sublist(17));
    _part++;
    if (_part != count) return null;
    _part = 0;
    return _bytes.takeBytes();
  }
}
