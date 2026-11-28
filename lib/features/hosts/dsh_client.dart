import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class DshException implements Exception {
  const DshException(this.message);
  final String message;
}

class DshSession {
  const DshSession({
    required this.id,
    required this.title,
    this.workspace,
    this.running = false,
  });

  final String id;
  final String title;
  final String? workspace;
  final bool running;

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
      running: value['running'] == true,
    );
  }

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value : null;
}

class DshHostConnection {
  const DshHostConnection._(this.origin, this._cookie);

  final Uri origin;
  final String _cookie;
}

class DshClient {
  DshClient(this._http);

  final http.Client _http;

  // DSH 的启动令牌换取主机会话 Cookie，与旧版 SSH 隧道内的 HTTP 握手相同。
  Future<DshHostConnection> connect({
    required String address,
    required String launchToken,
  }) async {
    final uri = Uri.tryParse(address.trim());
    final token = launchToken.trim();
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw const DshException('请输入 DSH 主机的 HTTPS 根地址。');
    }
    if (token.isEmpty || token.length > 2048 || token.contains(RegExp(r'\s'))) {
      throw const DshException('请输入有效的 DSH 启动令牌。');
    }
    final origin = Uri.parse(uri.origin);
    final login = await _request(
      'GET',
      origin.replace(path: '/', queryParameters: {'token': token}),
    );
    final cookie = RegExp(
      r'(?:^|,\s*)(dsh-auth-[A-Za-z0-9_-]+=[A-Za-z0-9._~+/=\-]{1,8192})(?:;|,|$)',
    ).firstMatch(login.headers['set-cookie'] ?? '')?.group(1);
    if ((login.statusCode != 302 && login.statusCode != 303) ||
        cookie == null) {
      throw const DshException('主机未确认登录，请核对地址和启动令牌。');
    }
    return DshHostConnection._(origin, cookie);
  }

  Future<List<DshSession>> listSessions(DshHostConnection host) async {
    const method = 'session/list';
    final rpcId = 'deeplink-${DateTime.now().microsecondsSinceEpoch}';
    final response = await _request(
      'POST',
      host.origin.replace(path: '/api/$method'),
      headers: {
        'Cookie': host._cookie,
        'Origin': host.origin.origin,
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'type': 'client-request',
        'rpcId': rpcId,
        'method': method,
        'payload': {
          'args': {'_request': <String, Object?>{}},
        },
      }),
    );
    if (response.statusCode != 200) {
      throw DshException(switch (response.statusCode) {
        401 || 403 => '主机会话已失效，请重新连接。',
        _ => '无法读取主机会话（HTTP ${response.statusCode}）。',
      });
    }
    final frame = jsonDecode(utf8.decode(response.bodyBytes));
    if (frame is! Map ||
        frame['type'] != 'server-response' ||
        frame['rpcId'] != rpcId ||
        frame['result'] is! Map) {
      throw const DshException('主机返回了无效的会话响应。');
    }
    final result = frame['result'] as Map;
    if (result['ok'] != true) throw const DshException('主机拒绝读取会话列表。');
    final value = result['value'];
    final items = value is Map ? value['items'] : value;
    if (items is! List) throw const DshException('主机的会话列表格式不受支持。');
    return items.map(DshSession.parse).nonNulls.toList(growable: false);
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
