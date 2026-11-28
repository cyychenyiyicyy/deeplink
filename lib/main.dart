import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'features/chat/chat_page.dart';
import 'features/hosts/host_page.dart';
import 'features/hosts/host_controller.dart';
import 'features/models/model_picker_page.dart';
import 'features/settings/settings_page.dart';

void main() => runApp(const ProviderScope(child: DeeplinkApp()));

final _router = GoRouter(
  routes: [
    GoRoute(
      path: '/models',
      builder: (context, state) => const ModelPickerPage(),
    ),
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
      expansionTileTheme: const ExpansionTileThemeData(
        shape: Border(),
        collapsedShape: Border(),
      ),
      tabBarTheme: const TabBarThemeData(dividerColor: Colors.transparent),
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

class _AppShell extends ConsumerWidget {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final index = _routes.indexOf(path);
    final remoteOpen =
        path == '/hosts' &&
        ref.watch(hostProvider.select((host) => host.connection != null));
    void navigate(int target) => context.go(_routes[target]);
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 600;
        return Scaffold(
          body: SafeArea(
            bottom: false,
            child: wide && !remoteOpen
                ? Row(
                    children: [
                      SafeArea(
                        child: NavigationRail(
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .surfaceContainerLow,
                          leading: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Tooltip(
                              message: 'Deeplink',
                              child: Icon(
                                Icons.link_rounded,
                                size: 22,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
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
                      const SizedBox(width: 8),
                      Expanded(child: child),
                    ],
                  )
                : child,
          ),
          bottomNavigationBar:
              !wide &&
                  !remoteOpen &&
                  MediaQuery.viewInsetsOf(context).bottom == 0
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
