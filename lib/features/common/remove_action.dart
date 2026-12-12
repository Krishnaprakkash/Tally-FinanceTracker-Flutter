import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../../data/providers.dart';
import '../../data/removal.dart';

/// Confirms, removes (delete or close) and says which happened, or names the
/// recurring rules in the way. Returns true if the row was removed.
Future<bool> confirmAndRemove(
  BuildContext context,
  WidgetRef ref, {
  required String name,
  required Future<Removal> Function() remove,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Remove $name?'),
      content: const Text(
        'If it has no transactions it is deleted. Otherwise it is closed: '
        'hidden from lists, history kept, and you can reopen it.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Remove'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;

  final messenger = ScaffoldMessenger.of(context);
  try {
    final result = await remove();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result == Removal.deleted ? '$name deleted' : '$name closed',
        ),
      ),
    );
    return true;
  } on UsedByRules catch (e) {
    if (!context.mounted) return false;
    final categories = ref.read(categoriesProvider).value ?? const <Category>[];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text("Can't remove $name"),
        content: Text(
          [
            'These recurring transactions use it. Stop them first.',
            '',
            for (final r in e.rules) '• ${describeRule(r, categories)}',
          ].join('\n'),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return false;
  }
}

/// Rules have no name, so: note (or category, or "Transfer"), amount, frequency.
String describeRule(RecurringRule rule, List<Category> categories) {
  final note = rule.note?.trim() ?? '';
  final label = note.isNotEmpty
      ? note
      : categories.where((c) => c.id == rule.categoryId).firstOrNull?.name ??
            'Transfer';
  final unit = switch (rule.freq) {
    RecurringFreq.daily => 'days',
    RecurringFreq.weekly => 'weeks',
    RecurringFreq.monthly => 'months',
    RecurringFreq.yearly => 'years',
  };
  final every = rule.intervalN == 1
      ? rule.freq.wire
      : 'every ${rule.intervalN} $unit';
  return '$label, ${formatPaise(rule.amountMinor)} $every';
}
