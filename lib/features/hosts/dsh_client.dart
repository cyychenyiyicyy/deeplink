import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

class DshException implements Exception {
  const DshException(this.message, {this.retryable = true, this.code});
  final String message;
  final bool retryable;
  final String? code;
}

String dshRequestId({bool device = false}) {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  if (device) {
    final millis = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < 6; i++) {
      bytes[i] = (millis >> ((5 - i) * 8)) & 255;
    }
  }
  bytes[6] = (bytes[6] & 15) | (device ? 112 : 64);
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes
      .map((value) => value.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

class DshSession {
  const DshSession({
    required this.id,
    required this.title,
    this.workspace,
    this.parent,
    this.cwd,
    this.running = false,
    this.updatedAt,
    this.blank = false,
  });

  final String id;
  final String title;
  final String? workspace;
  final String? parent;
  final String? cwd;
  final bool running;

  /// 主机 `session/list` 给出的最近活动时间；解析不出来时为 null（列表就不分时间段）。
  final DateTime? updatedAt;

  /// 主机还没给标题（`projections.blank`）。
  final bool blank;

  bool get isSubagent => parent != null;

  DshSession copyWith({bool? running, String? title}) => DshSession(
    id: id,
    title: title ?? this.title,
    workspace: workspace,
    parent: parent,
    cwd: cwd,
    running: running ?? this.running,
    updatedAt: updatedAt,
    blank: blank,
  );

  Map<String, Object?> toCache() => {
    'sessionId': id,
    'title': title,
    'workspaceId': workspace,
    'parentSessionId': parent,
    'cwd': cwd,
    'running': running,
    if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
    if (blank) 'blank': true,
  };

  Map<String, Object?> get address => parent == null
      ? {'kind': 'session', 'sessionId': id}
      : {
          'kind': 'subagent',
          'childSessionId': id,
          'parentSessionId': parent,
          'mode': 'unknown',
        };

  static DshSession? parse(Object? value) {
    if (value is! Map || value['sessionId'] is! String) return null;
    final id = value['sessionId'] as String;
    if (id.isEmpty) return null;
    final projections = value['projections'];
    final values = projections is Map ? projections['values'] : null;
    final title =
        _text(value['title']) ??
        (values is Map ? _text(values['title']) : null);
    final workspace =
        (values is Map ? _text(values['workspaceId']) : null) ??
        _text(value['workspaceId']);
    return DshSession(
      id: id,
      title: title ?? '未命名会话',
      workspace: workspace,
      parent: _text(value['parentSessionId']),
      cwd: (values is Map ? _text(values['cwd']) : null) ?? _text(value['cwd']),
      running: value['running'] == true,
      updatedAt: _time(
        value['updatedAt'] ??
            value['lastActivityAt'] ??
            (values is Map ? values['updatedAt'] : null),
      ),
      blank: (values is Map ? values['blank'] : value['blank']) == true,
    );
  }

  /// 主机把时间写成 ISO 字符串或毫秒/秒时间戳都可能，解析不了就当没有。
  static DateTime? _time(Object? value) {
    if (value is int) {
      return DateTime.fromMillisecondsSinceEpoch(
        value < 100000000000 ? value * 1000 : value,
      );
    }
    if (value is String) return DateTime.tryParse(value)?.toLocal();
    return null;
  }

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value : null;
}

class DshWorkspace {
  const DshWorkspace(this.id, this.name, this.path);
  final String id;
  final String name;
  final String path;

  static DshWorkspace? parse(Object? raw) {
    if (raw case {'workspaceId': final String id, 'path': final String path}) {
      final title = raw['title'];
      return DshWorkspace(
        id,
        title is String && title.isNotEmpty ? title : path,
        path,
      );
    }
    return null;
  }
}

class DshHostConnection {
  const DshHostConnection({
    required this.origin,
    required this.transport,
    required this.call,
    required this.watch,
    required this.close,
    this.cacheIdentity = '',
    this.reconnect,
    this.closed,
    this.cachedOnly = false,
  });

  final Uri origin;
  final String transport;
  final Future<Object?> Function(String endpoint, Map<String, Object?> args)
  call;
  final Stream<Object?> Function(String endpoint, Map<String, Object?> args)
  watch;
  final Future<void> Function() close;
  final String cacheIdentity;
  final Future<DshHostConnection> Function()? reconnect;
  final Future<void>? closed;
  final bool cachedOnly;

  String get cacheScope => '${origin.toString()}|$cacheIdentity';

  Future<List<DshWorkspace>> workspaces() async {
    final frame = await watch(
      'workspace/follow',
      {},
    ).timeout(const Duration(seconds: 20)).first;
    if (frame case {'type': 'baseline', 'value': {'items': final List items}}) {
      return items.map(DshWorkspace.parse).nonNulls.toList(growable: false);
    }
    throw const DshException('主机返回的工作区列表格式有误。');
  }

  Stream<Object?> follow(DshSession session) => watch('session/follow', {
    'request': {
      'address': session.address,
      'maxMessages': 60,
      'assistantStream': true,
    },
  });

  /// 建一个新会话。工作区优先，其次工作目录，都没有就用主机的默认目录。
  Future<DshSession> createSession({
    String? cwd,
    String? workspaceId,
    String? agentPreset,
  }) async {
    final result = await call('session/create', {
      'request': {
        if (workspaceId != null && workspaceId.isNotEmpty)
          'workspaceId': workspaceId,
        if (cwd != null && cwd.isNotEmpty) 'cwd': cwd,
        if (agentPreset != null && agentPreset.isNotEmpty)
          'agentPreset': agentPreset,
      },
    });
    if (result case {'sessionId': final String id} when id.isNotEmpty) {
      return DshSession(
        id: id,
        title: '新会话',
        cwd: cwd,
        workspace: workspaceId,
        updatedAt: DateTime.now(),
        blank: true,
      );
    }
    throw const DshException('主机没有返回新会话 ID。');
  }

  Future<void> prompt(
    DshSession session,
    String text, {
    String? requestId,
    String mode = 'queue',
    List<Map<String, Object?>> blocks = const [],
  }) async {
    await call('session/prompt', {
      'request': {
        'requestId': requestId ?? dshRequestId(),
        'sessionId': session.id,
        'mode': mode,
        'content': [
          if (text.isNotEmpty) {'type': 'text', 'text': text},
          ...blocks,
        ],
      },
    });
  }

  /// 把文件传进会话，换一个 receipt 用于 prompt 的 file 块。
  /// 主机不支持时会抛 [DshException]（由调用方提示）。
  Future<String> uploadFile(
    DshSession session, {
    required List<int> bytes,
    required String name,
  }) async {
    final value = await call('fileUploads/upload', {
      'agentId': session.id,
      'request': {'data': base64Encode(bytes), 'name': name},
    });
    if (value case {'receiptId': final String id} when id.isNotEmpty) return id;
    throw const DshException('主机没有返回上传回执。');
  }

  /// session/projections：不激活会话的只读快照，值里含 title / subagentCatalog 等。
  Future<Map?> projectionsOf(DshSession session) async {
    final value = await call('session/projections', {
      'request': {'sessionId': session.id},
    });
    if (value is! Map) return null;
    final values = value['values'];
    return values is Map ? values : null;
  }

  Future<void> stop(DshSession session) async {
    await call('session/cancel', {
      'request': {'sessionId': session.id},
    });
  }

  Future<void> rename(DshSession session, String title) async {
    await call('session/rename', {
      'request': {'sessionId': session.id, 'title': title},
    });
  }

  Future<void> fork(DshSession session) async {
    await call('session/fork', {
      'request': {'sessionId': session.id},
    });
  }
}

class DshClient {
  DshClient(this._http);

  final http.Client _http;

  Future<DshHostConnection> connect({
    required String address,
    required String launchToken,
  }) async {
    final uri = Uri.tryParse(address.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw const DshException('请输入 DSH 主机的 HTTPS 根地址。');
    }
    final origin = Uri.parse(uri.origin);
    return connectGateway(
      gateway: origin,
      display: origin,
      launchToken: launchToken,
      reconnect: () => connect(address: address, launchToken: launchToken),
    );
  }

  Future<DshHostConnection> connectGateway({
    required Uri gateway,
    required Uri display,
    required String launchToken,
    Uri? upstream,
    Future<void> Function()? onClose,
    String cacheIdentity = '',
    Future<DshHostConnection> Function()? reconnect,
    Future<void>? closeSignal,
  }) async {
    final token = launchToken.trim();
    if (token.isEmpty || token.length > 2048 || token.contains(RegExp(r'\s'))) {
      throw const DshException('请输入有效的 DSH 启动令牌。');
    }
    final headers = {
      'Origin': (upstream ?? gateway).origin,
      if (upstream != null) 'Host': upstream.authority,
    };
    final login = await _request(
      'GET',
      gateway.replace(path: '/', queryParameters: {'token': token}),
      headers: headers,
    );
    final cookie = RegExp(
      r'(?:^|,\s*)(dsh-auth-[A-Za-z0-9_-]+=[A-Za-z0-9._~+/=\-]{1,8192})(?:;|,|$)',
    ).firstMatch(login.headers['set-cookie'] ?? '')?.group(1);
    if ((login.statusCode != 302 && login.statusCode != 303) ||
        cookie == null) {
      throw const DshException('主机未确认登录，请核对地址和启动令牌。');
    }
    headers['Cookie'] = cookie;
    final streams = <WebSocket>{};
    var closed = false;
    return DshHostConnection(
      origin: display,
      transport: upstream == null ? 'HTTPS 网关' : 'SSH 主机',
      cacheIdentity: cacheIdentity,
      reconnect: reconnect,
      closed: closeSignal,
      call: (method, args) {
        if (closed) throw const DshException('主机连接已断开。');
        return _call(gateway, headers, method, args);
      },
      watch: (method, args) async* {
        if (closed) throw const DshException('主机连接已断开。');
        final url = gateway.replace(
          scheme: gateway.scheme == 'https' ? 'wss' : 'ws',
          path: '/api/remote.mux',
        );
        final socket = await WebSocket.connect(
          url.toString(),
          headers: headers,
        ).timeout(const Duration(seconds: 20));
        socket.pingInterval = const Duration(seconds: 25);
        final id = dshRequestId();
        try {
          if (closed) return;
          streams.add(socket);
          socket.add(
            jsonEncode({
              'type': 'open',
              'streamId': id,
              'endpoint': method,
              'payload': {'args': args},
            }),
          );
          await for (final raw in socket) {
            if (raw is! String || raw.length > 16 * 1024 * 1024) {
              throw const DshException('主机流返回了无效数据。');
            }
            final frame = jsonDecode(raw);
            if (frame is! Map || frame['streamId'] != id) continue;
            if (frame['type'] == 'end') return;
            if (frame['type'] == 'error') throw const DshException('主机关闭了数据流。');
            if (frame['type'] == 'item') yield frame['value'];
          }
        } finally {
          streams.remove(socket);
          await socket.close();
        }
      },
      close: () async {
        closed = true;
        final active = streams.toList();
        streams.clear();
        await Future.wait(active.map((socket) => socket.close()));
        await onClose?.call();
      },
    );
  }

  Future<List<DshSession>> listSessions(DshHostConnection host) async {
    final value = await host.call('session/list', {
      '_request': <String, Object?>{},
    });
    final items = value is Map ? value['items'] : value;
    if (items is! List) throw const DshException('主机的会话列表格式不受支持。');
    return items.map(DshSession.parse).nonNulls.toList(growable: false);
  }

  Future<Object?> _call(
    Uri gateway,
    Map<String, String> headers,
    String method,
    Map<String, Object?> args,
  ) async {
    final rpcId = dshRequestId();
    final response = await _request(
      'POST',
      gateway.replace(path: '/api/$method'),
      headers: {...headers, 'Content-Type': 'application/json'},
      body: jsonEncode({
        'type': 'client-request',
        'rpcId': rpcId,
        'method': method,
        'payload': {'args': args},
      }),
    );
    if (response.statusCode != 200) {
      throw DshException(switch (response.statusCode) {
        401 || 403 => '主机会话已失效，请重新连接。',
        _ => '主机请求失败（HTTP ${response.statusCode}）。',
      });
    }
    final frame = jsonDecode(utf8.decode(response.bodyBytes));
    if (frame is! Map ||
        frame['type'] != 'server-response' ||
        frame['rpcId'] != rpcId ||
        frame['result'] is! Map) {
      throw const DshException('主机返回了无效的响应。');
    }
    return unwrapDshResult(frame['result']);
  }

  Future<http.Response> _request(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    String? body,
  }) async {
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      method,
      uri,
      abortTrigger: abort.future,
    )..followRedirects = false;
    if (headers != null) request.headers.addAll(headers);
    if (body != null) request.body = body;
    try {
      return await _http
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 20));
    } finally {
      abort.complete();
    }
  }
}

Object? unwrapDshResult(Object? result) {
  if (result case {'ok': true, 'value': final Object? value}) return value;
  if (result case {'ok': true}) return null;
  if (result case {'ok': false, 'error': final Map error}) {
    final message = error['message'];
    // 主机把「为什么」放在 code / reason / data.reason 里都见过，都收着：
    // 调用方要靠它分辨「模型不吃图片」这类可以退一步的情况。
    final code = _errorReason(error);
    throw DshException(
      message is String && message.isNotEmpty ? message : '主机拒绝了请求。',
      code: code,
    );
  }
  throw const DshException('主机拒绝了请求或返回格式不受支持。');
}

String? _errorReason(Map error) {
  for (final candidate in [
    error['code'],
    error['reason'],
    if (error['data'] case final Map data) data['reason'],
    if (error['details'] case final Map details) details['reason'],
  ]) {
    if (candidate is String && candidate.isNotEmpty) return candidate;
  }
  return null;
}
