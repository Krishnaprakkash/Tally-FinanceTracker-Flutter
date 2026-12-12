import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../core/vault_time.dart';
import '../../data/budgets.dart';
import '../../data/db/app_database.dart';
import '../../data/providers.dart';
import '../categories/category_style.dart';
import '../common/tap_card.dart';
import 'budget_form.dart';

final _progressProvider = StreamProvider.autoDispose
    .family<List<BudgetProgress>, String>(
      (ref, month) => ref.watch(databaseProvider).budgetProgress(month).watch(),
    );

/// This month's spending against each category's limit.
class BudgetsScreen extends ConsumerWidget {
  const BudgetsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = vaultToday(
      ref.watch(vaultTimezoneProvider).value ?? defaultVaultTimezone,
    );
    final month = today.toString().substring(0, 7);
    final categories = {
      for (final c in ref.watch(categoriesProvider).value ?? const <Category>[])
        c.id: c,
    };

    return Scaffold(
      appBar: AppBar(title: const Text('Budgets')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(context),
        icon: const Icon(Icons.add),
        label: const Text('Budget'),
      ),
      body: ref
          .watch(_progressProvider(month))
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Could not read budgets: $e')),
            data: (budgets) => budgets.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'No budgets yet.\nSet a monthly limit on a category to '
                        'be warned as you near it.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(0, 8, 0, 88),
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          DateFormat('MMMM yyyy')
                              .format(DateTime(today.year, today.month)),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final p in budgets)
                        _BudgetTile(
                          progress: p,
                          category: categories[p.budget.categoryId],
                          onTap: () => _edit(context, budget: p.budget),
                        ),
                    ],
                  ),
          ),
    );
  }
}

void _edit(BuildContext context, {Budget? budget}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => BudgetFormScreen(budget: budget)),
  );
}

class _BudgetTile extends StatelessWidget {
  const _BudgetTile({
    required this.progress,
    required this.category,
    required this.onTap,
  });

  final BudgetProgress progress;
  final Category? category;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spent = progress.spentMinor;
    final limit = progress.budget.monthlyLimitMinor;
    final reached = reachedThresholds(spent, limit).lastOrNull;
    final color = switch (reached) {
      100 => theme.colorScheme.error,
      80 =>
        theme.brightness == Brightness.dark
            ? Colors.amber.shade300
            : Colors.amber.shade800,
      _ => theme.colorScheme.primary,
    };
    final left = limit - spent;

    return TapCard(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              CategoryAvatar(
                icon: category?.icon ?? 'category',
                color: category?.color ?? '#757575',
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      progress.categoryName,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: (spent / limit).clamp(0.0, 1.0),
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(4),
                      color: color,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${formatPaise(spent)} of ${formatPaise(limit)}',
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      left > 0
                          ? '${formatPaise(left)} left'
                          : left == 0
                          ? 'Limit reached'
                          : 'Over by ${formatPaise(-left)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: reached == null ? null : color,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
