import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/budgets.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../../data/providers.dart';
import '../auth/session_provider.dart';
import '../transactions/template_fields.dart';
import 'budget_notifications.dart';

final _budgetsProvider = StreamProvider.autoDispose<List<Budget>>(
  (ref) => ref.watch(databaseProvider).watchBudgets(),
);

/// Add a budget, or edit [budget]'s limit.
class BudgetFormScreen extends ConsumerStatefulWidget {
  const BudgetFormScreen({super.key, this.budget});
  final Budget? budget;

  @override
  ConsumerState<BudgetFormScreen> createState() => _BudgetFormState();
}

class _BudgetFormState extends ConsumerState<BudgetFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(
    text: switch (widget.budget) {
      final b? => formatPaise(b.monthlyLimitMinor, symbol: false),
      null => '',
    },
  );
  late String? _categoryId = widget.budget?.categoryId;
  bool _missingCategory = false;
  bool _saving = false;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final valid = _form.currentState!.validate();
    final categoryId = _categoryId;
    setState(() => _missingCategory = categoryId == null);
    final me = ref.read(sessionProvider).value;
    if (!valid || categoryId == null || me == null) return;
    setState(() => _saving = true);
    final limit = parseAmountToPaise(_amount.text)!;
    final now = DateTime.now().toUtc();
    final base =
        widget.budget ??
        Budget(
          id: budgetId(me.vaultId, categoryId),
          vaultId: me.vaultId,
          categoryId: categoryId,
          monthlyLimitMinor: limit,
          clientModifiedAt: now,
          updatedAt: now,
        );
    // Ask now, while it is obvious what the permission is for.
    final notifications = ref.read(budgetNotificationsProvider);
    await ref
        .read(localWriterProvider)
        .saveBudget(base.copyWith(monthlyLimitMinor: limit));
    unawaited(notifications.allowed().catchError((Object _) => false));
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete(Budget budget) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete this budget?'),
        content: const Text('The category and its transactions are kept.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ref.read(localWriterProvider).deleteBudget(budget.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.budget;
    final categories =
        ref.watch(categoriesProvider).value ?? const <Category>[];
    final budgeted = {
      for (final b in ref.watch(_budgetsProvider).value ?? const <Budget>[])
        b.categoryId,
    };
    final choices = [
      for (final c in categories)
        if (c.kind == CategoryKind.expense &&
            !c.closed &&
            !budgeted.contains(c.id))
          c,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final name = categories.where((c) => c.id == _categoryId).firstOrNull?.name;

    return Scaffold(
      appBar: AppBar(
        title: Text(existing == null ? 'New budget' : '${name ?? ''} budget'),
        actions: [
          if (existing != null)
            IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _delete(existing),
            ),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Monthly limit',
                prefixText: '₹ ',
              ),
              validator: (v) => parseAmountToPaise(v ?? '') == null
                  ? 'Enter an amount'
                  : null,
            ),
            if (existing == null) ...[
              const SizedBox(height: 16),
              const Text('Category'),
              const SizedBox(height: 8),
              if (choices.isEmpty)
                const Text('Every expense category already has a budget.')
              else
                CategoryChips(
                  choices: choices,
                  selectedId: _categoryId,
                  showError: _missingCategory,
                  onSelected: (id) => setState(() {
                    _categoryId = id;
                    _missingCategory = false;
                  }),
                ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
