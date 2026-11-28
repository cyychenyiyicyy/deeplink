import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_services.dart';
import 'dsh_client.dart';
import 'relay_dsh.dart';
import 'relay_login_dialog.dart';
import 'ssh_dsh.dart';

enum HostConnectionKind {
  relay('DSH Remote', '登录中继服务后选择自己的主机', Icons.cloud_outlined),
  ssh('SSH 主机', '启动 DSH Web 或连接已有实例', Icons.terminal_outlined),
  gateway('HTTPS 网关', '用已有地址和启动令牌直接连接', Icons.link_outlined);

  const HostConnectionKind(this.label, this.subtitle, this.icon);
  final String label;
  final String subtitle;
  final IconData icon;
}

class HostConnectionPage extends ConsumerStatefulWidget {
  const HostConnectionPage({super.key, required this.kind});
  final HostConnectionKind kind;

  @override
  ConsumerState<HostConnectionPage> createState() => _HostConnectionPageState();
}

class _HostConnectionPageState extends ConsumerState<HostConnectionPage> {
  late final _address = TextEditingController(
    text: widget.kind == HostConnectionKind.relay ? defaultRelayServer : '',
  );
  final _port = TextEditingController(text: '22');
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _pem = TextEditingController();
  final _passphrase = TextEditingController();
  final _webPort = TextEditingController();
  final _token = TextEditingController();
  RelayAccount? _account;
  List<RelayLoginProvider> _providers = [];
  Timer? _providerDebounce;
  bool _loadingProviders = false;
  bool _providerError = false;
  bool _busy = false;
  bool _launch = true;
  bool _privateKey = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.kind == HostConnectionKind.relay) {
      unawaited(_restoreLogin());
    }
  }

  Future<void> _restoreLogin() async {
    setState(() => _busy = true);
    try {
      final relay = ref.read(relayDshProvider);
      final saved = await relay.recentServer();
      if (!mounted) return;
      if (saved != null) _address.text = saved;
      final server = _address.text;
      final account = await relay.restore(server);
      if (mounted && _address.text == server && account != null) {
        setState(() => _account = account);
      }
    } catch (error) {
      _setError(error);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_account == null) unawaited(_loadProviders());
      }
    }
  }

  Future<void> _logout() async {
    final account = _account;
    if (account == null) return;
    setState(() => _busy = true);
    try {
      await ref.read(relayDshProvider).logout(account.server.toString());
      if (mounted) {
        setState(() {
          _account = null;
          _error = null;
        });
        unawaited(_loadProviders());
      }
    } catch (error) {
      _setError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _providerDebounce?.cancel();
    for (final field in [
      _address,
      _port,
      _user,
      _password,
      _pem,
      _passphrase,
      _webPort,
      _token,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _loadProviders() async {
    final server = _address.text.trim();
    setState(() {
      _providers = [];
      _loadingProviders = true;
      _providerError = false;
    });
    try {
      final providers = await ref.read(relayDshProvider).loginProviders(server);
      if (mounted && _address.text.trim() == server) {
        setState(() => _providers = providers);
      }
    } catch (_) {
      if (mounted && _address.text.trim() == server) {
        setState(() => _providerError = true);
      }
    } finally {
      if (mounted && _address.text.trim() == server) {
        setState(() => _loadingProviders = false);
      }
    }
  }

  void _changeServer(String _) {
    _providerDebounce?.cancel();
    setState(() {
      _providers = [];
      _loadingProviders = true;
      _providerError = false;
    });
    _providerDebounce = Timer(const Duration(milliseconds: 500), () {
      unawaited(_loadProviders());
    });
  }

  Future<void> _authorize(
    RelayLoginProvider provider, {
    required bool qr,
  }) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final client = ref.read(relayDshProvider);
      final authorization = await client.beginAuthorization(
        _address.text,
        provider,
      );
      if (!mounted) return;
      final account = await showDialog<RelayAccount>(
        context: context,
        barrierDismissible: false,
        builder: (_) => RelayLoginDialog(
          client: client,
          authorization: authorization,
          providerName: provider.name,
          showQr: qr,
        ),
      );
      if (mounted && account != null) {
        setState(() {
          _account = account;
          _password.clear();
        });
      }
    } catch (error) {
      _setError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _trust(String fingerprint) async {
    if (!mounted) return false;
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('验证主机身份'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('先与主机端显示的公钥指纹核对，再确认连接。'),
                const SizedBox(height: 12),
                SelectableText(fingerprint),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('指纹相符'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<bool> _trustSsh(String type, String fingerprint) async {
    final secrets = ref.read(secretsProvider);
    final key =
        'dsh.ssh.fingerprint.${_address.text.trim().toLowerCase()}:${_port.text.trim()}';
    final known = await secrets.read(key: key);
    if (known != null) {
      if (known != '$type $fingerprint') {
        throw const DshException('SSH 主机指纹已变化，请核对主机身份。');
      }
      return true;
    }
    final allowed = await _trust('$type\n$fingerprint');
    if (allowed) await secrets.write(key: key, value: '$type $fingerprint');
    return allowed;
  }

  Future<void> _run({RelayDevice? relayHost}) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (widget.kind == HostConnectionKind.relay && relayHost == null) {
        final account = await ref
            .read(relayDshProvider)
            .login(_address.text, _user.text, _password.text);
        if (mounted) {
          setState(() {
            _account = account;
            _password.clear();
          });
        }
        return;
      }
      final connection = await switch (widget.kind) {
        HostConnectionKind.relay =>
          ref.read(relayDshProvider).connect(_account!, relayHost!, _trust),
        HostConnectionKind.gateway =>
          ref
              .read(dshClientProvider)
              .connect(address: _address.text, launchToken: _token.text),
        HostConnectionKind.ssh =>
          ref
              .read(sshDshClientProvider)
              .connect(
                SshHostConfig(
                  host: _address.text.trim(),
                  port: int.tryParse(_port.text.trim()) ?? 0,
                  user: _user.text.trim(),
                  password: _privateKey ? '' : _password.text,
                  privateKey: _privateKey ? _pem.text.trim() : '',
                  keyPassphrase: _passphrase.text,
                  launch: _launch,
                  webPort: int.tryParse(_webPort.text.trim()) ?? 0,
                  launchToken: _token.text,
                ),
                _trustSsh,
              ),
      };
      if (mounted) {
        if (relayHost != null) {
          try {
            await ref.read(relayDshProvider).rememberHost(_account!, relayHost);
          } catch (_) {
            // A storage failure should not discard the current connection.
          }
        }
        if (!mounted) {
          await connection.close();
          return;
        }
        Navigator.of(context).pop(connection);
      } else {
        await connection.close();
      }
    } catch (error) {
      _setError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setError(Object error) {
    if (mounted) {
      setState(
        () => _error = switch (error) {
          DshException() => error.message,
          TimeoutException() => '连接超时，请检查主机状态和网络。',
          _ => '连接失败，请核对地址、认证和主机状态。',
        },
      );
    }
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    bool secret = false,
    TextInputType? keyboard,
    int lines = 1,
    String? hint,
    ValueChanged<String>? onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: controller,
        enabled: !_busy,
        obscureText: secret,
        maxLines: lines,
        autocorrect: false,
        enableSuggestions: !secret,
        keyboardType: keyboard,
        onChanged: onChanged,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind;
    final scheme = Theme.of(context).colorScheme;
    final account = _account;
    return Scaffold(
      appBar: AppBar(title: Text(kind.label)),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
              children: [
                if (account != null) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('选择远程主机'),
                    subtitle: Text(account.server.host),
                  ),
                  if (account.devices.isEmpty)
                    const Text('该账号下还没有可选主机。先在电脑端的 DSH Remote 插件注册主机。'),
                  for (final device in account.devices)
                    ListTile(
                      leading: const Icon(Icons.computer_outlined),
                      title: Text(device.name),
                      subtitle: Text(device.platform),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: _busy ? null : () => _run(relayHost: device),
                    ),
                  TextButton(
                    onPressed: _busy ? null : _logout,
                    child: const Text('退出登录'),
                  ),
                ] else ...[
                  Text(kind.subtitle),
                  const SizedBox(height: 16),
                  _field(
                    switch (kind) {
                      HostConnectionKind.relay => 'DSH Remote 服务地址',
                      HostConnectionKind.ssh => 'SSH 主机地址',
                      HostConnectionKind.gateway => 'HTTPS 网关地址',
                    },
                    _address,
                    keyboard: TextInputType.url,
                    onChanged: kind == HostConnectionKind.relay
                        ? _changeServer
                        : null,
                    hint: kind == HostConnectionKind.ssh
                        ? '主机名或 IP'
                        : 'https://',
                  ),
                  if (kind == HostConnectionKind.gateway)
                    _field('DSH 启动令牌', _token, secret: true),
                  if (kind == HostConnectionKind.relay) ...[
                    _field('邮箱', _user, keyboard: TextInputType.emailAddress),
                    _field('密码', _password, secret: true),
                  ],
                  if (kind == HostConnectionKind.ssh) ...[
                    Row(
                      children: [
                        Expanded(flex: 2, child: _field('用户名', _user)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _field(
                            'SSH 端口',
                            _port,
                            keyboard: TextInputType.number,
                          ),
                        ),
                      ],
                    ),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('密码')),
                        ButtonSegment(value: true, label: Text('私钥')),
                      ],
                      selected: {_privateKey},
                      onSelectionChanged: _busy
                          ? null
                          : (values) =>
                                setState(() => _privateKey = values.first),
                    ),
                    const SizedBox(height: 12),
                    if (_privateKey) ...[
                      _field('PEM 私钥', _pem, lines: 4),
                      _field('私钥口令（可选）', _passphrase, secret: true),
                    ] else
                      _field('SSH 密码', _password, secret: true),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('启动 DSH Web'),
                      subtitle: const Text('关闭后接入已经运行的实例'),
                      value: _launch,
                      onChanged: _busy
                          ? null
                          : (value) => setState(() => _launch = value),
                    ),
                    if (!_launch) ...[
                      _field(
                        'DSH Web 端口',
                        _webPort,
                        keyboard: TextInputType.number,
                      ),
                      _field('DSH 启动令牌', _token, secret: true),
                    ],
                  ],
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _run,
                      icon: Icon(kind.icon),
                      label: Text(
                        kind == HostConnectionKind.relay ? '用邮箱登录' : '连接主机',
                      ),
                    ),
                  ),
                  if (kind == HostConnectionKind.relay) ...[
                    if (_loadingProviders)
                      const Padding(
                        padding: EdgeInsets.only(top: 16),
                        child: LinearProgressIndicator(),
                      ),
                    if (_providerError)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('暂时无法获取其他登录方式'),
                        trailing: TextButton(
                          onPressed: _busy ? null : _loadProviders,
                          child: const Text('重试'),
                        ),
                      ),
                    if (_providers.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      Text(
                        '第三方登录',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      for (final provider in _providers)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.open_in_browser),
                          title: Text('使用 ${provider.name} 登录'),
                          onTap: _busy
                              ? null
                              : () => _authorize(provider, qr: false),
                          trailing: IconButton(
                            tooltip: '${provider.name} 扫码授权',
                            onPressed: _busy
                                ? null
                                : () => _authorize(provider, qr: true),
                            icon: const Icon(Icons.qr_code),
                          ),
                        ),
                    ],
                  ],
                ],
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: LinearProgressIndicator(),
                  ),
                if (_error case final message?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(message, style: TextStyle(color: scheme.error)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
