import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:dartssh2/dartssh2.dart';

import 'dsh_client.dart';

class SshHostConfig {
  const SshHostConfig({
    required this.host,
    required this.port,
    required this.user,
    required this.password,
    required this.privateKey,
    required this.keyPassphrase,
    required this.launch,
    required this.webPort,
    required this.launchToken,
  });

  final String host;
  final int port;
  final String user;
  final String password;
  final String privateKey;
  final String keyPassphrase;
  final bool launch;
  final int webPort;
  final String launchToken;
}

class SshDshClient {
  SshDshClient(this._gateway);
  final DshClient _gateway;
  static const _timeout = Duration(seconds: 20);

  Future<DshHostConnection> connect(
    SshHostConfig config,
    Future<bool> Function(String type, String fingerprint) verifyHost,
  ) async {
    if (config.host.isEmpty ||
        config.user.isEmpty ||
        config.port < 1 ||
        config.port > 65535 ||
        (config.privateKey.isEmpty && config.password.isEmpty)) {
      throw const DshException('请填写 SSH 地址、端口、用户名和认证信息。');
    }
    if (!config.launch &&
        (config.webPort < 1 ||
            config.webPort > 65535 ||
            config.launchToken.trim().isEmpty)) {
      throw const DshException('接入已有实例需要 DSH Web 的端口和启动令牌。');
    }
    final identities = config.privateKey.isEmpty
        ? null
        : await _decodeSshKey(config.privateKey, config.keyPassphrase);
    final socket = await SSHSocket.connect(
      config.host,
      config.port,
      timeout: _timeout,
    );
    (String, String)? trustedKey;
    final client = SSHClient(
      socket,
      username: config.user,
      identities: identities,
      onPasswordRequest: config.password.isEmpty ? null : () => config.password,
      onVerifyHostKey: (type, fingerprint) async {
        final value = utf8.decode(fingerprint);
        final trusted = await verifyHost(type, value);
        if (trusted) trustedKey = (type, value);
        return trusted;
      },
      handshakeTimeout: const Duration(seconds: 90),
      authTimeout: _timeout,
    );
    ServerSocket? proxy;
    SSHSession? process;
    final forwards = <Socket>{};
    Future<void> close() async {
      for (final socket in forwards.toList()) {
        socket.destroy();
      }
      await proxy?.close();
      process?.close();
      client.close();
    }

    try {
      await client.authenticated;
      final Uri remote;
      final String token;
      if (config.launch) {
        process = await client
            .execute('dsh web --host 127.0.0.1 --port 0 --no-open')
            .timeout(_timeout);
        final launch = await _findLaunch(process);
        remote = Uri.parse(launch.origin);
        token = launch.queryParameters['token']!;
      } else {
        remote = Uri(scheme: 'http', host: '127.0.0.1', port: config.webPort);
        token = config.launchToken.trim();
      }
      final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      proxy = listener;
      listener.listen((local) async {
        forwards.add(local);
        try {
          final channel = await client.forwardLocal('127.0.0.1', remote.port);
          await Future.wait([
            channel.stream.cast<List<int>>().pipe(local),
            local.cast<List<int>>().pipe(channel.sink),
          ]);
        } catch (_) {
          // Closing this socket lets the caller report the failing request.
        } finally {
          forwards.remove(local);
          local.destroy();
        }
      });
      return await _gateway.connectGateway(
        gateway: Uri(scheme: 'http', host: '127.0.0.1', port: listener.port),
        display: Uri(scheme: 'ssh', host: config.host, port: config.port),
        upstream: remote,
        launchToken: token,
        onClose: close,
        closeSignal: client.done,
        cacheIdentity:
            'ssh:${config.user}:${config.launch ? 'launch' : config.webPort}',
        reconnect: () => connect(
          config,
          (type, fingerprint) async => (type, fingerprint) == trustedKey,
        ),
      );
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<Uri> _findLaunch(SSHSession session) async {
    final result = Completer<Uri>();
    final pattern = RegExp(
      r'http://127\.0\.0\.1:[1-9][0-9]{0,4}/\?token=[^\s&#]+',
    );
    void inspect(String line) {
      if (result.isCompleted) return;
      final match = pattern.firstMatch(line)?.group(0);
      if (match == null) return;
      final uri = Uri.tryParse(match);
      if (uri != null &&
          uri.port <= 65535 &&
          (uri.queryParameters['token']?.isNotEmpty ?? false)) {
        result.complete(uri);
      }
    }

    final stdout = session.stdout
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    final stderr = session.stderr
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    stdout.listen(inspect, onError: (_) {});
    stderr.listen(inspect, onError: (_) {});
    unawaited(
      session.done.then<void>(
        (_) {
          if (!result.isCompleted) {
            result.completeError(const DshException('SSH 主机未返回 DSH Web 启动地址。'));
          }
        },
        onError: (Object _) {
          if (!result.isCompleted) {
            result.completeError(const DshException('SSH 主机上的 DSH Web 进程已断开。'));
          }
        },
      ),
    );
    return result.future.timeout(const Duration(seconds: 60));
  }
}

Future<List<SSHKeyPair>> _decodeSshKey(String pem, String password) async {
  try {
    return await Isolate.run(
      () => SSHKeyPair.fromPem(pem, password.isEmpty ? null : password),
    );
  } catch (_) {
    throw const DshException('无法读取 SSH 私钥，请核对 PEM 格式和口令。');
  }
}
