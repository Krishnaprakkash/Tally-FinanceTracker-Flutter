import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../core/vault_time.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../../data/providers.dart';
import '../categories/category_style.dart';
import 'filter_bar.dart';
import 'transaction_draft.dart';
import 'transaction_filter.dart';
import 'transaction_form.dart';

class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key});

  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsState();
}

class _TransactionsState extends ConsumerState<TransactionsScreen> {
  TxnFilter _filter = const TxnFilter();

  void _edit([Txn? txn]) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => TransactionFormScreen(transaction: txn)));

  @override
  Widget build(BuildContext context) {
    final transactions = ref.watch(transactionsProvider);
    final categoryList = [
      ...ref.watch(categoriesProvider).value ?? const <Category>[]
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final categories = {for (final c in categoryList) c.id: c};
    final accounts = {
      for (final b in ref.watch(accountBalancesProvider).value ??
          const <AccountBalance>[])
        b.account.id: b.account,
    };
    final members = [
      ...(ref.watch(memberNamesProvider).value ?? const <String, Member>{})
          .values
    ]..sort((a, b) => a.displayName.compareTo(b.displayName));
    final today = vaultToday(
        ref.watch(vaultTimezoneProvider).value ?? defaultVaultTimezone);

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
            return const Center(child: Text('No transactions yet.'));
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
          }.toList()
            ..sort((a, b) => b.compareTo(a));

          return Column(
            children: [
              FilterBar(
                filter: _filter,
                onChanged: (f) => setState(() => _filter = f),
                months: {
                  for (final m in months)
                    m: DateFormat('MMMM yyyy')
                        .format(DateTime.parse('$m-01')),
                },
                members: {for (final m in members) m.id: m.displayName},
                accounts: {for (final a in accounts.values) a.id: a.name},
                categories: {for (final c in categoryList) c.id: c.name},
                types: {for (final t in TransactionType.values) t: t.label},
              ),
              Expanded(
                child: rows.isEmpty
                    ? const Center(
                        child: Text('No transactions match these filters.'))
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 88),
                        itemCount: rows.length,
                        itemBuilder: (_, i) => switch (rows[i]) {
                          final Txn t => _TxnTile(
                              txn: t,
                              category: categories[t.categoryId],
                              account: accounts[t.accountId]?.name ?? '',
                              toAccount: accounts[t.toAccountId]?.name ?? '',
                              onTap: () => _edit(t),
                            ),
                          final date => _DayHeader(
                              date: date as String, today: today),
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
                CalendarDate(yesterday.year, yesterday.month, yesterday.day)
                    .toString()
            ? 'Yesterday'
            : DateFormat('EEE, d MMM yyyy').format(DateTime.parse(date));
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(label,
          style: theme.textTheme.titleSmall
              ?.copyWith(color: theme.colorScheme.primary)),
    );
  }
}

/// A transfer is neither spending nor income, so it gets an outlined icon, no
/// sign and a muted amount.
class _TxnTile extends StatelessWidget {
  const _TxnTile({
    required this.txn,
    required this.category,
    required this.account,
    required this.toAccount,
    required this.onTap,
  });

  final Txn txn;
  final Category? category;
  final String account;
  final String toAccount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isTransfer = txn.type == TransactionType.transfer;
    final note = txn.note ?? '';
    final route = '$account → $toAccount';
    final category = this.category;

    final (sign, amountColor) = switch (txn.type) {
      TransactionType.expense => ('-', colors.onSurface),
      TransactionType.income || TransactionType.refund => ('+', colors.primary),
      TransactionType.transfer => ('', colors.onSurfaceVariant),
    };
    final title = note.isNotEmpty
        ? note
        : isTransfer
            ? 'Transfer'
            : category?.name ?? '';

    return ListTile(
      leading: isTransfer
          ? CircleAvatar(
              backgroundColor: Colors.transparent,
              foregroundColor: colors.onSurfaceVariant,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.outline),
                ),
                child: const SizedBox.expand(child: Icon(Icons.swap_horiz)),
              ),
            )
          : CategoryAvatar(
              icon: category?.icon ?? 'category',
              color: category?.color ?? '#757575',
            ),
      title: Row(
        children: [
          Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
          if (txn.recurringRuleId != null)
            const Padding(
              padding: EdgeInsets.only(left: 6),
              child: Icon(Icons.repeat, size: 16, semanticLabel: 'Recurring'),
            ),
        ],
      ),
      subtitle: Text([
        isTransfer ? route : account,
        if (txn.type == TransactionType.refund) 'refund',
      ].join(' · ')),
      trailing: Text('$sign${formatPaise(txn.amountMinor)}',
          style: theme.textTheme.titleMedium?.copyWith(color: amountColor)),
      onTap: onTap,
    );
  }
}
