import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'host_cache.dart';

class HostCachePage extends ConsumerStatefulWidget {
  const HostCachePage({super.key});

  @override
  ConsumerState<HostCachePage> createState() => _HostCachePageState();
}

class _HostCachePageState extends ConsumerState<HostCachePage> {
  late Future<(bool, int)> _info = _read();
  bool _working = false;

  Future<(bool, int)> _read() async {
    final cache = ref.read(hostCacheProvider);
    return (await cache.enabled, await cache.store.remoteCacheCount());
  }

  Future<void> _change(Future<void> Function(HostCache cache) action) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await action(ref.read(hostCacheProvider));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法更新本地缓存')));
      }
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _info = _read();
        });
      }
    }
  }

  Future<void> _clear() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('清除远程会话缓存？'),
        content: const Text('会话历史可在连接主机后重新加载。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      await _change((cache) => cache.store.clearRemoteCache());
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('远程会话缓存')),
    body: FutureBuilder<(bool, int)>(
      future: _info,
      builder: (context, snapshot) {
        if (snapshot.data case (final enabled, final count)) {
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              SwitchListTile(
                value: enabled,
                title: const Text('在设备上缓存会话'),
                subtitle: const Text('先显示已缓存的会话列表和消息，随后与主机同步'),
                onChanged: _working
                    ? null
                    : (value) => _change((cache) => cache.setEnabled(value)),
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('清除远程缓存'),
                subtitle: Text('已保存 $count 项'),
                onTap: _working || count == 0 ? null : _clear,
              ),
            ],
          );
        }
        return Center(
          child: snapshot.hasError
              ? TextButton(
                  onPressed: () => setState(() => _info = _read()),
                  child: const Text('无法读取，重试'),
                )
              : const CircularProgressIndicator(),
        );
      },
    ),
  );
}
