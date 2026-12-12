import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/accounts/accounts_screen.dart';
import '../features/auth/onboarding_screens.dart';
import '../features/auth/session_provider.dart';
import '../features/budgets/budgets_screen.dart';
import '../features/categories/categories_screen.dart';
import '../features/home/home_screen.dart';
import '../features/home/trends_screen.dart';
import '../features/members/members_screen.dart';
import '../features/more/more_screen.dart';
import '../features/recurring/rules_screen.dart';
import '../features/transactions/transactions_screen.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(sessionProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    initialLocation: '/home',
    refreshListenable: refresh,
    redirect: (context, state) {
      final session = ref.read(sessionProvider);
      final loc = state.matchedLocation;
      if (session.isLoading && !session.hasValue) {
        return loc == '/splash' ? null : '/splash';
      }
      final isMember = session.value != null;
      final onboarding = loc == '/splash' || loc.startsWith('/welcome');
      if (!isMember) return loc.startsWith('/welcome') ? null : '/welcome';
      if (onboarding) return '/home';
      return null;
    },
    routes: _routes,
  );
});

final _routes = <RouteBase>[
  GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
  GoRoute(
    path: '/welcome',
    builder: (_, _) => const WelcomeScreen(),
    routes: [
      GoRoute(path: 'join', builder: (_, _) => const JoinScreen()),
      GoRoute(path: 'relink', builder: (_, _) => const RelinkScreen()),
      GoRoute(path: 'create', builder: (_, _) => const CreateVaultScreen()),
    ],
  ),
  StatefulShellRoute.indexedStack(
    builder: (context, state, shell) => _Shell(shell: shell),
    branches: [
      StatefulShellBranch(
        routes: [
          GoRoute(
            path: '/home',
            builder: (_, _) => const HomeScreen(),
            routes: [
              GoRoute(path: 'trends', builder: (_, _) => const TrendsScreen()),
            ],
          ),
        ],
      ),
      StatefulShellBranch(
        routes: [
          GoRoute(
            path: '/transactions',
            builder: (_, _) => const TransactionsScreen(),
          ),
        ],
      ),
      StatefulShellBranch(
        routes: [
          GoRoute(path: '/budgets', builder: (_, _) => const BudgetsScreen()),
        ],
      ),
      StatefulShellBranch(
        routes: [
          GoRoute(
            path: '/more',
            builder: (_, _) => const MoreScreen(),
            routes: [
              GoRoute(
                path: 'accounts',
                builder: (_, _) => const AccountsScreen(),
              ),
              GoRoute(
                path: 'categories',
                builder: (_, _) => const CategoriesScreen(),
              ),
              GoRoute(
                path: 'recurring',
                builder: (_, _) => const RulesScreen(),
              ),
              GoRoute(
                path: 'members',
                builder: (_, _) => const MembersScreen(),
              ),
            ],
          ),
        ],
      ),
    ],
  ),
];

class _Shell extends StatelessWidget {
  const _Shell({required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        onDestinationSelected: (i) =>
            shell.goBranch(i, initialLocation: i == shell.currentIndex),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Transactions',
          ),
          NavigationDestination(
            icon: Icon(Icons.pie_chart_outline),
            selectedIcon: Icon(Icons.pie_chart),
            label: 'Budgets',
          ),
          NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
        ],
      ),
    );
  }
}
