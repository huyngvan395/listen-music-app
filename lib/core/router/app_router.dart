import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/home/presentation/home_screen.dart';
import '../../features/library/presentation/library_screen.dart';
import '../../features/lofi_studio/presentation/lofi_studio_screen.dart';
import '../../features/player/presentation/full_player_screen.dart';
import '../../features/player/presentation/mini_player_widget.dart';
import '../../features/player/presentation/player_lyrics_sheet.dart';
import '../../features/search/presentation/search_screen.dart';
import '../audio/player_providers.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: const Text('404')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Không tìm thấy trang này'),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => context.go('/'),
              child: const Text('Về trang chủ'),
            ),
          ],
        ),
      ),
    ),
    routes: [
      GoRoute(path: '/home', redirect: (_, _) => '/'),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) {
          return _AppShellScaffold(navigationShell: navigationShell);
        },
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (context, state) => const HomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/search',
                builder: (context, state) => SearchScreen(
                  initialQuery: state.uri.queryParameters['q'] ?? '',
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/lofi',
                builder: (context, state) => const LofiStudioScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/library',
                builder: (context, state) => const LibraryScreen(),
              ),
              GoRoute(
                path: '/playlist/:id',
                builder: (context, state) =>
                    PlaylistScreen(id: state.pathParameters['id']!),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/player',
        pageBuilder: (context, state) => CustomTransitionPage<void>(
          key: state.pageKey,
          child: const FullPlayerScreen(),
          transitionsBuilder: (_, animation, _, child) => SlideTransition(
            position: Tween(
              begin: const Offset(0, 1),
              end: Offset.zero,
            ).animate(animation.drive(CurveTween(curve: Curves.easeOutCubic))),
            child: child,
          ),
        ),
      ),
      GoRoute(
        path: '/lyrics',
        builder: (context, state) => _LyricsPage(
          startWithTracklist: state.uri.queryParameters['tab'] == 'tracklist',
        ),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

class _AppShellScaffold extends StatelessWidget {
  final StatefulNavigationShell navigationShell;

  const _AppShellScaffold({required this.navigationShell});

  static const _destinations = [
    NavigationDestination(
      icon: Icon(Icons.home_outlined),
      selectedIcon: Icon(Icons.home_rounded),
      label: 'Khám phá',
    ),
    NavigationDestination(
      icon: Icon(Icons.search_outlined),
      selectedIcon: Icon(Icons.search_rounded),
      label: 'Tìm kiếm',
    ),
    NavigationDestination(
      icon: Icon(Icons.headphones_outlined),
      selectedIcon: Icon(Icons.headphones_rounded),
      label: 'Lo-fi',
    ),
    NavigationDestination(
      icon: Icon(Icons.library_music_outlined),
      selectedIcon: Icon(Icons.library_music_rounded),
      label: 'Thư viện',
    ),
  ];

  void _openBranch(int index) => navigationShell.goBranch(
    index,
    initialLocation: index == navigationShell.currentIndex,
  );

  @override
  Widget build(BuildContext context) {
    final desktop =
        kIsWeb ||
        const {
          TargetPlatform.windows,
          TargetPlatform.macOS,
          TargetPlatform.linux,
        }.contains(defaultTargetPlatform);
    final wide = desktop && MediaQuery.sizeOf(context).width >= 840;
    return Scaffold(
      body: Row(
        children: [
          if (wide)
            NavigationRail(
              extended: true,
              leading: Padding(
                padding: const EdgeInsets.fromLTRB(12, 20, 12, 18),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.asset(
                        'assets/logo/music-app-logo.png',
                        width: 32,
                        height: 32,
                        cacheWidth: 80,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'SoundWave',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
              selectedIndex: navigationShell.currentIndex,
              onDestinationSelected: _openBranch,
              destinations: [
                for (final item in _destinations)
                  NavigationRailDestination(
                    icon: item.icon,
                    selectedIcon: item.selectedIcon,
                    label: Text(item.label),
                  ),
              ],
            ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1200),
                child: navigationShell,
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const MiniPlayerWidget(),
          if (!wide)
            NavigationBar(
              selectedIndex: navigationShell.currentIndex,
              onDestinationSelected: _openBranch,
              destinations: _destinations,
            ),
        ],
      ),
    );
  }
}

class _LyricsPage extends ConsumerWidget {
  final bool startWithTracklist;

  const _LyricsPage({required this.startWithTracklist});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasTrack = ref.watch(currentTrackProvider).valueOrNull != null;
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(
          onPressed: () =>
              context.canPop() ? context.pop() : context.go('/player'),
        ),
        title: const Text('Lời bài hát'),
      ),
      body: hasTrack
          ? Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 800),
                child: PlayerLyricsSheet(
                  startWithTracklist: startWithTracklist,
                ),
              ),
            )
          : const Center(child: Text('Chưa có bài hát nào đang phát')),
    );
  }
}
