import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'features/chat/chat_page.dart';
import 'features/hosts/host_page.dart';
import 'features/settings/settings_page.dart';

void main() => runApp(const ProviderScope(child: DeeplinkApp()));

final _router = GoRouter(
  routes: [
    ShellRoute(
      builder: (context, state, child) =>
          _AppShell(path: state.uri.path, child: child),
      routes: [
        GoRoute(path: '/', builder: (context, state) => const ChatPage()),
        GoRoute(path: '/hosts', builder: (context, state) => const HostPage()),
        GoRoute(
          path: '/settings',
          builder: (context, state) => const SettingsPage(),
        ),
      ],
    ),
  ],
);

class DeeplinkApp extends StatelessWidget {
  const DeeplinkApp({super.key});

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness brightness) => ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF5459A4),
        brightness: brightness,
      ),
    );
    return MaterialApp.router(
      title: 'Deeplink',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      locale: const Locale('zh'),
      supportedLocales: const [Locale('zh')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: _router,
    );
  }
}

class _AppShell extends StatelessWidget {
  const _AppShell({required this.path, required this.child});

  final String path;
  final Widget child;

  static const _routes = ['/', '/hosts', '/settings'];
  static const _labels = ['聊天', '主机', '设置'];
  static const _icons = [
    Icons.chat_bubble_outline,
    Icons.dns_outlined,
    Icons.settings_outlined,
  ];
  static const _selectedIcons = [Icons.chat_bubble, Icons.dns, Icons.settings];

  @override
  Widget build(BuildContext context) {
    final index = _routes.indexOf(path);
    void navigate(int target) => context.go(_routes[target]);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 600;
        return Scaffold(
          appBar: AppBar(
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.link_rounded,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 9),
                const Text('Deeplink'),
              ],
            ),
          ),
          body: wide
              ? Row(
                  children: [
                    SafeArea(
                      child: NavigationRail(
                        selectedIndex: index,
                        onDestinationSelected: navigate,
                        labelType: NavigationRailLabelType.all,
                        destinations: [
                          for (var i = 0; i < _routes.length; i++)
                            NavigationRailDestination(
                              icon: Icon(_icons[i]),
                              selectedIcon: Icon(_selectedIcons[i]),
                              label: Text(_labels[i]),
                            ),
                        ],
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: child),
                  ],
                )
              : child,
          bottomNavigationBar:
              !wide && MediaQuery.viewInsetsOf(context).bottom == 0
              ? NavigationBar(
                  selectedIndex: index,
                  onDestinationSelected: navigate,
                  destinations: [
                    for (var i = 0; i < _routes.length; i++)
                      NavigationDestination(
                        icon: Icon(_icons[i]),
                        selectedIcon: Icon(_selectedIcons[i]),
                        label: _labels[i],
                      ),
                  ],
                )
              : null,
        );
      },
    );
  }
}
