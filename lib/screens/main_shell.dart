import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../lumen/aura_palette.dart';
import '../lumen/lumen_backdrop.dart';
import '../lumen/lumen_settings.dart';
import '../widgets/global_mini_player.dart';

class MainShell extends ConsumerWidget {
  const MainShell({super.key, required this.child});
  final Widget child;

  int _indexFromRoute(String location) {
    if (location.startsWith('/downloads')) return 1;
    if (location.startsWith('/profile')) return 2;
    return 0;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(lumenEnabledProvider)) {
      // Lumen: one global dock (LumenRoot) replaces both the tab bar and
      // the mini player, above every route, so it never moves in
      // transitions.
      return LumenBackdrop(
        accent: ref.watch(currentAccentProvider),
        child: Scaffold(backgroundColor: Colors.transparent, body: child),
      );
    }
    final location = GoRouterState.of(context).uri.path;
    final index = _indexFromRoute(location);
    return Scaffold(
      body: Stack(
        children: [
          child,
          const Align(
            alignment: Alignment.bottomCenter,
            child: GlobalMiniPlayer(),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.library_books_outlined),
            selectedIcon: Icon(Icons.library_books),
            label: 'Library',
          ),
          NavigationDestination(
            icon: Icon(Icons.download_outlined),
            selectedIcon: Icon(Icons.download),
            label: 'Downloads',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Profile',
          ),
        ],
        onDestinationSelected: (i) {
          switch (i) {
            case 0:
              context.go('/novels');
              break;
            case 1:
              context.go('/downloads');
              break;
            case 2:
              context.go('/profile');
              break;
          }
        },
      ),
    );
  }
}
