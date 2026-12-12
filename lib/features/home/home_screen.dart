import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../core/vault_time.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../../data/providers.dart';
import '../../data/stats.dart';
import '../accounts/account_form.dart';
import '../accounts/account_tile.dart';
import '../auth/session_provider.dart';
import '../transactions/transaction_draft.dart';
import '../transactions/transaction_filter.dart';
import '../transactions/transaction_form.dart';
import '../transactions/txn_tile.dart';
import 'balance_summary.dart';
import 'month_widgets.dart';

typedef _Member = ({CalendarDate today, String memberId});

final _monthTotalsProvider = StreamProvider.autoDispose
    .family<List<MonthTotals>, _Member>(
      (ref, q) => ref
          .watch(databaseProvider)
          .watchMonthTotals(monthsEnding(q.today, 1), memberId: q.memberId),
    );

final _categorySpendingProvider = StreamProvider.autoDispose
    .family<List<CategorySpending>, _Member>(
      (ref, q) => ref
          .watch(databaseProvider)
          .watchCategorySpending(
            monthsEnding(q.today, 1),
            memberId: q.memberId,
          ),
    );

/// Balances first, then how this month is going.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balances = ref.watch(accountBalancesProvider);
    final me = ref.watch(sessionProvider).value?.memberId ?? '';
    final members =
        ref.watch(memberNamesProvider).value ?? const <String, Member>{};
    final categories = {
      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[])
        c.id: c,
    };
    final today = vaultToday(
      ref.watch(vaultTimezoneProvider).value ?? defaultVaultTimezone,
    );

    String nameOf(String id) {
      if (id == me) return 'Me';
      final m = members[id];
      if (m == null) return 'Unknown member';
      return m.active ? m.displayName : '${m.displayName} (inactive)';
    }

    Widget body(List<AccountBalance> all) {
      final summary = summarize(all);
      // Me first, then every active member and anyone else who owns something.
      final others =
          {
              for (final m in members.values)
                if (m.active) m.id,
              ...summary.byOwner.keys,
            }.where((id) => id != me).toList()
            ..sort((a, b) => nameOf(a).compareTo(nameOf(b)));

      return ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 88),
        children: [
          _BalanceCard(
            label: 'Joint balance',
            caption: "Everyone's accounts, investments included, less card dues",
            valueMinor: summary.jointMinor,
          ),
          const SizedBox(height: 8),
          _MemberTabs(
            ids: [me, ...others],
            nameOf: nameOf,
            builder: (id) {
              final accounts = summary.accountsOf(id);
              final title = id == me ? 'My balance' : "${nameOf(id)}'s balance";
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _BalanceCard(
                    label: title,
                    caption: 'Bank and cash, less card dues',
                    valueMinor: summary.balanceOf(id),
                  ),
                  if (accounts.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Text(
                        id == me
                            ? 'No accounts yet. Tap + Add to create one.'
                            : 'No accounts yet.',
                      ),
                    ),
                  for (final b in accounts)
                    AccountTile(
                      balance: b,
                      onTap: () =>
                          _push(context, AccountFormScreen(account: b.account)),
                    ),
                  _MonthSection(
                    today: today,
                    memberId: id,
                    categories: categories,
                  ),
                ],
              );
            },
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Home')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _add(context),
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      body: balances.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Could not read your data: $e')),
        data: body,
      ),
    );
  }
}

void _push(BuildContext context, Widget screen) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));

/// The + menu.
Future<void> _add(BuildContext context) async {
  final screen = await showModalBottomSheet<Widget>(
    context: context,
    useRootNavigator: true,
    showDragHandle: true,
    builder: (ctx) {
      Widget option(IconData icon, String label, Widget screen) => ListTile(
        leading: Icon(icon),
        title: Text(label),
        onTap: () => Navigator.pop(ctx, screen),
      );
      Widget transaction(IconData icon, TransactionType type) =>
          option(icon, type.label, TransactionFormScreen(initialType: type));
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            transaction(Icons.remove_circle_outline, TransactionType.expense),
            transaction(Icons.add_circle_outline, TransactionType.income),
            transaction(Icons.swap_horiz, TransactionType.transfer),
            option(
              Icons.account_balance_wallet_outlined,
              'Account',
              const AccountFormScreen(),
            ),
          ],
        ),
      );
    },
  );
  if (screen != null && context.mounted) _push(context, screen);
}

/// How the month is going for one member: what was spent, where it went, the
/// latest transactions and a way to the trends.
class _MonthSection extends ConsumerWidget {
  const _MonthSection({
    required this.today,
    required this.memberId,
    required this.categories,
  });

  final CalendarDate today;
  final String memberId;
  final Map<String, Category> categories;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = (today: today, memberId: memberId);
    final totals = ref.watch(_monthTotalsProvider(q)).value;
    final spentOn = ref.watch(_categorySpendingProvider(q)).value;
    final all = ref.watch(transactionsProvider).value ?? const <Txn>[];
    final accounts = {
      for (final b
          in ref.watch(accountBalancesProvider).value ??
              const <AccountBalance>[])
        b.account.id: b.account,
    };
    // Newest first already.
    final recent = TxnFilter(
      memberId: memberId,
    ).apply(all, {for (final a in accounts.values) a.id: a.ownerMemberId});
    const inset = EdgeInsets.symmetric(horizontal: 16);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(padding: inset, child: Heading('This month')),
        if (totals != null && spentOn != null)
          Padding(
            padding: inset,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SpentCard(
                  spending: totals.fold(0, (sum, m) => sum + m.spendingMinor),
                ),
                const SizedBox(height: 16),
                if (spentOn.isEmpty)
                  const Text('No spending yet this month.')
                else
                  CategoryBreakdown(spending: spentOn, categories: categories),
              ],
            ),
          ),
        const Padding(padding: inset, child: Heading('Recent')),
        if (recent.isEmpty)
          const Padding(
            padding: inset,
            child: Text('No transactions yet.'),
          ),
        for (final t in recent.take(10))
          TxnTile(
            txn: t,
            category: categories[t.categoryId],
            account: accounts[t.accountId]?.name ?? '',
            toAccount: accounts[t.toAccountId]?.name ?? '',
            onTap: () => _push(context, TransactionFormScreen(transaction: t)),
          ),
        Padding(
          padding: inset,
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => context.go('/transactions'),
                  child: const Text('See all'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => context.go('/home/trends'),
                  icon: const Icon(Icons.bar_chart),
                  label: const Text('See trends'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// What was spent this month: expenses less refunds, never transfers.
class _SpentCard extends StatelessWidget {
  const _SpentCard({required this.spending});
  final int spending;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card.filled(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Spent', style: theme.textTheme.labelMedium),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                formatPaise(spending, showFraction: false),
                style: theme.textTheme.titleLarge,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A tab per member, and below it whatever [builder] makes for the chosen one.
class _MemberTabs extends StatelessWidget {
  const _MemberTabs({
    required this.ids,
    required this.nameOf,
    required this.builder,
  });

  final List<String> ids;
  final String Function(String id) nameOf;
  final Widget Function(String id) builder;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: ids.length,
    child: Builder(
      builder: (context) {
        final tabs = DefaultTabController.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [for (final id in ids) Tab(text: nameOf(id))],
            ),
            const SizedBox(height: 8),
            ListenableBuilder(
              listenable: tabs,
              // The list can shrink a frame before the controller catches up.
              builder: (_, _) =>
                  builder(ids[tabs.index.clamp(0, ids.length - 1)]),
            ),
          ],
        );
      },
    ),
  );
}

/// A total. Not tappable, so it is a plain card.
class _BalanceCard extends StatelessWidget {
  const _BalanceCard({
    required this.label,
    required this.caption,
    required this.valueMinor,
  });

  final String label;
  final String caption;
  final int valueMinor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card.filled(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      color: theme.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                formatPaise(valueMinor),
                style: theme.textTheme.headlineMedium,
              ),
            ),
            const SizedBox(height: 4),
            Text(caption, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
