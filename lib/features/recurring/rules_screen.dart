import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../../data/providers.dart';
import '../categories/category_style.dart';
import '../common/tap_card.dart';
import 'rule_form.dart';
import 'schedule.dart';

class RulesScreen extends ConsumerWidget {
  const RulesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rules = ref.watch(recurringRulesProvider);
    final categories = {
      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[])
        c.id: c,
    };
    final accounts = {
      for (final b
          in ref.watch(accountBalancesProvider).value ??
              const <AccountBalance>[])
        b.account.id: b.account.name,
    };
    final theme = Theme.of(context);

    void edit([RecurringRule? rule]) => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => RuleFormScreen(rule: rule)));

    Widget tile(RecurringRule r) {
      final isTransfer = r.type == TransactionType.transfer;
      final category = categories[r.categoryId];
      final note = r.note ?? '';
      final end = r.endOn;
      final status = r.active
          ? 'Next ${formatRuleDate(r.nextRunOn)}'
          : end != null && r.nextRunOn.compareTo(end) > 0
          ? 'Ended'
          : 'Paused';
      return TapCard(
        child: ListTile(
          leading: isTransfer
              ? const CircleAvatar(child: Icon(Icons.swap_horiz))
              : CategoryAvatar(
                  icon: category?.icon ?? 'category',
                  color: category?.color ?? '#757575',
                ),
          title: Text(
            note.isNotEmpty
                ? note
                : isTransfer
                ? 'Transfer'
                : category?.name ?? '',
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${describeSchedule(r.freq, r.intervalN, r.dayOfMonth, r.startOn)}\n'
            '$status · ${accounts[r.accountId] ?? ''}'
            '${isTransfer ? ' → ${accounts[r.toAccountId] ?? ''}' : ''}',
          ),
          isThreeLine: true,
          trailing: Text(
            formatPaise(r.amountMinor),
            style: theme.textTheme.titleMedium,
          ),
          onTap: () => edit(r),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Recurring')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: edit,
        icon: const Icon(Icons.add),
        label: const Text('Recurring'),
      ),
      body: rules.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) =>
            Center(child: Text('Could not read recurring transactions: $e')),
        data: (all) {
          if (all.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Nothing repeats yet. Add rent, salary, a SIP or a '
                  'subscription and it is entered for you.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          final sorted = [...all]
            ..sort((a, b) => a.nextRunOn.compareTo(b.nextRunOn));
          final inactive = sorted.where((r) => !r.active).toList();
          return ListView(
            padding: const EdgeInsets.only(bottom: 88),
            children: [
              for (final r in sorted.where((r) => r.active)) tile(r),
              if (inactive.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    'Paused or ended',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                for (final r in inactive) tile(r),
              ],
            ],
          );
        },
      ),
    );
  }
}
