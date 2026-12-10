import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../../data/providers.dart';
import 'account_form.dart';
import 'account_type_ui.dart';

class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balances = ref.watch(accountBalancesProvider);
    final members =
        ref.watch(memberNamesProvider).value ?? const <String, Member>{};
    final text = Theme.of(context).textTheme;

    String owner(Account a) {
      final m = members[a.ownerMemberId];
      if (m == null) return '';
      return m.active ? m.displayName : '${m.displayName} (inactive)';
    }

    void edit([Account? account]) =>
        Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => AccountFormScreen(account: account)));

    Widget tile(AccountBalance b) {
      final a = b.account;
      final limit = a.creditLimitMinor;
      return ListTile(
        leading: Icon(a.type.icon),
        title: Text(a.name),
        subtitle: Text([
          owner(a),
          if (limit != null) 'limit ${formatPaise(limit, showFraction: false)}',
        ].where((s) => s.isNotEmpty).join(' · ')),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(formatPaise(b.balanceMinor), style: text.titleMedium),
            if (a.type.isLiability) Text('outstanding', style: text.bodySmall),
          ],
        ),
        onTap: () => edit(a),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Accounts')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: edit,
        icon: const Icon(Icons.add),
        label: const Text('Account'),
      ),
      body: balances.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Could not read accounts: $e')),
        data: (all) {
          if (all.isEmpty) return const Center(child: Text('No accounts yet.'));
          final open = all.where((b) => !b.account.closed).toList();
          final closed = all.where((b) => b.account.closed).toList();
          return ListView(
            padding: const EdgeInsets.only(bottom: 88),
            children: [
              for (final type in AccountType.values)
                if (open.any((b) => b.account.type == type)) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(type.label, style: text.titleSmall),
                  ),
                  for (final b in open.where((b) => b.account.type == type))
                    tile(b),
                ],
              if (closed.isNotEmpty)
                ExpansionTile(
                  title: Text('Closed (${closed.length})'),
                  children: [
                    for (final b in closed)
                      ListTile(
                        leading: Icon(b.account.type.icon),
                        title: Text(b.account.name),
                        subtitle: Text([
                          owner(b.account),
                          formatPaise(b.balanceMinor),
                        ].where((s) => s.isNotEmpty).join(' · ')),
                        trailing: TextButton(
                          onPressed: () => ref
                              .read(localWriterProvider)
                              .saveAccount(b.account.copyWith(closed: false)),
                          child: const Text('Reopen'),
                        ),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}
