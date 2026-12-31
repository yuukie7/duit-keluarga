import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'pages/auth/login_page.dart';
import 'pages/chat/chat_page.dart';
import 'pages/dashboard/dashboard_page.dart';
import 'pages/planning/planning_page.dart';
import 'pages/settings/opening_balance_page.dart';
import 'pages/settings/family_page.dart';
import 'pages/transactions/history_page.dart';
import 'theme/app_theme.dart';
import 'widgets/quick_manual_input_sheet.dart';

class DuitKeluargaApp extends StatelessWidget {
  const DuitKeluargaApp({super.key});

  @override
  Widget build(BuildContext context) {
    final router = GoRouter(
      initialLocation: Supabase.instance.client.auth.currentSession == null
          ? '/login'
          : '/dashboard',
      routes: [
        GoRoute(path: '/login', builder: (_, _) => const LoginPage()),
        GoRoute(path: '/family', builder: (_, _) => const FamilyPage()),
        ShellRoute(
          builder: (context, state, child) =>
              MainShell(location: state.uri.path, child: child),
          routes: [
            GoRoute(
              path: '/dashboard',
              builder: (_, _) => const DashboardPage(),
            ),
            GoRoute(path: '/chat', builder: (_, _) => const ChatPage()),
            GoRoute(path: '/history', builder: (_, _) => const HistoryPage()),
            GoRoute(path: '/planning', builder: (_, _) => const PlanningPage()),
            GoRoute(
              path: '/settings',
              builder: (_, _) => const OpeningBalancePage(),
            ),
          ],
        ),
      ],
    );

    return MaterialApp.router(
      title: 'Duit Keluarga',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      routerConfig: router,
    );
  }
}

class MainShell extends StatelessWidget {
  final String location;
  final Widget child;

  const MainShell({super.key, required this.location, required this.child});

  int get _currentIndex {
    if (location.startsWith('/chat')) return 1;
    if (location.startsWith('/history')) return 2;
    if (location.startsWith('/planning')) return 3;
    if (location.startsWith('/settings')) return 4;
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: child,
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          QuickManualInputSheet.show(context);
        },
        backgroundColor: AppTheme.primary,
        foregroundColor: Colors.white,
        shape: const CircleBorder(),
        child: const Icon(Icons.add_rounded, size: 30),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (index) {
          switch (index) {
            case 0:
              context.go('/dashboard');
              break;
            case 1:
              context.go('/chat');
              break;
            case 2:
              context.go('/history');
              break;
            case 3:
              context.go('/planning');
              break;
            case 4:
              context.go('/settings');
              break;
          }
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.dashboard_outlined),
            selectedIcon: Icon(Icons.dashboard_rounded),
            label: 'Beranda',
          ),
          NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline_rounded),
            selectedIcon: Icon(Icons.chat_bubble_rounded),
            label: 'Chat AI',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long_rounded),
            label: 'Riwayat',
          ),
          NavigationDestination(
            icon: Icon(Icons.savings_outlined),
            selectedIcon: Icon(Icons.savings_rounded),
            label: 'Rencana',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded),
            label: 'Akun',
          ),
        ],
      ),
    );
  }
}
