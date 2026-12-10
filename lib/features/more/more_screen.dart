import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:go_router/go_router.dart';

import '../auth/app_lock.dart';
import 'sync_tile.dart';

class MoreScreen extends ConsumerWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lock = ref.watch(appLockProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('More')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.account_balance_wallet_outlined),
            title: const Text('Accounts'),
            onTap: () => context.go('/more/accounts'),
          ),
          ListTile(
            leading: const Icon(Icons.category_outlined),
            title: const Text('Categories'),
            onTap: () => context.go('/more/categories'),
          ),
          ListTile(
            leading: const Icon(Icons.repeat),
            title: const Text('Recurring'),
            onTap: () => context.go('/more/recurring'),
          ),
          ListTile(
            leading: const Icon(Icons.group_outlined),
            title: const Text('Members'),
            onTap: () => context.go('/more/members'),
          ),
          const SyncTile(),
          SwitchListTile(
            secondary: const Icon(Icons.lock_outline),
            title: const Text('App lock'),
            subtitle: const Text('Fingerprint or phone PIN. This phone only.'),
            value: lock.enabled,
            onChanged: (v) =>
                ref.read(appLockProvider.notifier).setEnabled(v),
          ),
        ],
      ),
    );
  }
}
