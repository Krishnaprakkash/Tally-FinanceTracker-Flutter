import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/vault_time.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../../data/providers.dart';
import 'filter_bar.dart';
import 'transaction_draft.dart';
import 'transaction_filter.dart';
import 'transaction_form.dart';
import 'txn_tile.dart';

class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key});

  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsState();
}

class _TransactionsState extends ConsumerState<TransactionsScreen> {
  TxnFilter _filter = const TxnFilter();

  void _edit([Txn? txn]) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => TransactionFormScreen(transaction: txn),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final transactions = ref.watch(transactionsProvider);
    final categoryList = [
      ...ref.watch(categoriesProvider).value ?? const <Category>[],
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final categories = {for (final c in categoryList) c.id: c};
    final accounts = {
      for (final b
          in ref.watch(accountBalancesProvider).value ??
              const <AccountBalance>[])
        b.account.id: b.account,
    };
    final members = [
      ...(ref.watch(memberNamesProvider).value ?? const <String, Member>{})
          .values,
    ]..sort((a, b) => a.displayName.compareTo(b.displayName));
    final today = vaultToday(
      ref.watch(vaultTimezoneProvider).value ?? defaultVaultTimezone,
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Transactions')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _edit,
        icon: const Icon(Icons.add),
        label: const Text('Transaction'),
      ),
      body: transactions.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Could not read transactions: $e')),
        data: (all) {
          if (all.isEmpty) {
            return const Center(
              child: Text(
                'No transactions yet.\nTap + Transaction to add one.',
                textAlign: TextAlign.center,
              ),
            );
          }
          final shown = _filter.apply(all, {
            for (final a in accounts.values) a.id: a.ownerMemberId,
          });
          // Newest first already, so a day's rows are next to each other.
          final rows = <Object>[];
          String? day;
          for (final t in shown) {
            if (t.occurredOn != day) rows.add(day = t.occurredOn);
            rows.add(t);
          }
          // Months that have something, plus the current one.
          final months = {
            today.toString().substring(0, 7),
            for (final t in all) t.occurredOn.substring(0, 7),
          }.toList()..sort((a, b) => b.compareTo(a));

          return Column(
            children: [
              FilterBar(
                filter: _filter,
                onChanged: (f) => setState(() => _filter = f),
                months: {
                  for (final m in months)
                    m: DateFormat('MMMM yyyy').format(DateTime.parse('$m-01')),
                },
                members: {for (final m in members) m.id: m.displayName},
                accounts: {for (final a in accounts.values) a.id: a.name},
                categories: {for (final c in categoryList) c.id: c.name},
                types: {for (final t in TransactionType.values) t: t.label},
              ),
              Expanded(
                child: rows.isEmpty
                    ? const Center(
                        child: Text('No transactions match these filters.'),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 88),
                        itemCount: rows.length,
                        itemBuilder: (_, i) => switch (rows[i]) {
                          final Txn t => TxnTile(
                            txn: t,
                            category: categories[t.categoryId],
                            account: accounts[t.accountId]?.name ?? '',
                            toAccount: accounts[t.toAccountId]?.name ?? '',
                            onTap: () => _edit(t),
                          ),
                          final date => _DayHeader(
                            date: date as String,
                            today: today,
                          ),
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.date, required this.today});
  final String date;
  final CalendarDate today;

  @override
  Widget build(BuildContext context) {
    final yesterday = DateTime.utc(today.year, today.month, today.day - 1);
    final label = date == today.toString()
        ? 'Today'
        : date ==
              CalendarDate(
                yesterday.year,
                yesterday.month,
                yesterday.day,
              ).toString()
        ? 'Yesterday'
        : DateFormat('EEE, d MMM yyyy').format(DateTime.parse(date));
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        label,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }
}
