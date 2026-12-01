// 消息正文（flutter_markdown_plus）还在用 SDK 里那份 Material，选择条要的
// 主题与本地化得从根上给：见 app_localizations.dart 里的说明。
// ignore: deprecated_member_use
import 'package:flutter/material.dart' as sdk_ui;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'app_localizations.dart';
import 'data/ui_settings.dart';
import 'features/chat/chat_page.dart';
import 'features/hosts/host_page.dart';
import 'features/hosts/host_controller.dart';
import 'features/models/model_picker_page.dart';
import 'features/settings/settings_page.dart';
import 'data/update_settings.dart';
import 'features/update/update_ui.dart';
import 'platform/app_foreground.dart';

import 'dart:async';

import 'ui/deeplink_ui.dart';

void main() {
  // 必须在任何 WidgetsBinding.instance 之前调用：否则 release 包里直接黑屏。
  WidgetsFlutterBinding.ensureInitialized();
  AppForegroundWatcher.install();
  runApp(const ProviderScope(child: DeeplinkApp()));
}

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

class DeeplinkApp extends ConsumerWidget {
  const DeeplinkApp({super.key});

  static const _seed = Color(0xFF5459A4);

  ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: brightness,
    );
    return ThemeData(
      colorScheme: scheme,
      textTheme: DlType.textTheme.apply(
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      ),
      expansionTileTheme: const ExpansionTileThemeData(
        shape: Border(),
        collapsedShape: Border(),
      ),
      tabBarTheme: const TabBarThemeData(dividerColor: Colors.transparent),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 54,
        centerTitle: false,
        titleTextStyle: DlType.textTheme.titleMedium?.copyWith(
          color: scheme.onSurface,
        ),
      ),
      listTileTheme: const ListTileThemeData(
        dense: true,
        visualDensity: VisualDensity.compact,
        minVerticalPadding: 6,
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scale = ref.watch(chatTextScaleProvider).value ?? 1.0;
    return MaterialApp.router(
      title: 'Deeplink',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      locale: const Locale('zh'),
      supportedLocales: const [Locale('zh')],
      localizationsDelegates: deeplinkLocalizationsDelegates,
      routerConfig: _router,
      // 再包一层 SDK 的 Theme：文字选择条是 SDK 的 Material 画的、又挂在根 Overlay 上，
      // 只认 `package:flutter/material.dart` 那份 Theme，不包的话暗色下会是白卡片。
      builder: (context, child) => sdk_ui.Theme(
        data: sdk_ui.ThemeData(
          colorScheme: sdk_ui.ColorScheme.fromSeed(
            seedColor: _seed,
            brightness: Theme.of(context).brightness,
          ),
        ),
        child: DlTypeScale(
          chatScale: scale,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }
}

class _AppShell extends ConsumerStatefulWidget {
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
  ConsumerState<_AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<_AppShell> {
  static bool _updateChecked = false;

  @override
  void initState() {
    super.initState();
    // 启动后检查一次更新；失败与「已是最新」都不打扰，只有新版本才弹窗。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_updateChecked || !mounted) return;
      _updateChecked = true;
      final settings =
          ref.read(updateSettingsProvider).value ?? const UpdateSettings();
      if (!settings.autoCheck) return;
      unawaited(checkForUpdates(context, quiet: true));
    });
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.path;
    final child = widget.child;
    final index = _AppShell._routes.indexOf(path);

    final remoteOpen =
        path == '/hosts' &&
        ref.watch(hostProvider.select((host) => host.connection != null));
    void navigate(int target) => context.go(_AppShell._routes[target]);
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
                            for (var i = 0; i < _AppShell._routes.length; i++)
                              NavigationRailDestination(
                                icon: Icon(_AppShell._icons[i]),
                                selectedIcon: Icon(_AppShell._selectedIcons[i]),
                                label: Text(_AppShell._labels[i]),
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
                    for (var i = 0; i < _AppShell._routes.length; i++)
                      NavigationDestination(
                        icon: Icon(_AppShell._icons[i]),
                        selectedIcon: Icon(_AppShell._selectedIcons[i]),
                        label: _AppShell._labels[i],
                      ),
                  ],
                )
              : null,
        );
      },
    );
  }
}
