import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/db/app_database.dart';
import '../../data/stats.dart';
import '../categories/category_style.dart';
import 'charts.dart';

// Pieces shared by the Home and Trends screens.

class Heading extends StatelessWidget {
  const Heading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 12),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

class Totals extends StatelessWidget {
  const Totals({super.key, required this.income, required this.spending});
  final int income, spending;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget tile(String label, int value) => Expanded(
      child: Card.filled(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.labelMedium),
              const SizedBox(height: 4),
              // A fixed height, so a long amount that shrinks to fit
              // doesn't make its card shorter than the others.
              SizedBox(
                height: 28,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    formatPaise(value, showFraction: false),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Row(
      children: [
        tile('Income', income),
        tile('Spent', spending),
        tile('Net savings', income - spending),
      ],
    );
  }
}

/// A donut of the biggest categories, then every category ranked.
class CategoryBreakdown extends StatelessWidget {
  const CategoryBreakdown({
    super.key,
    required this.spending,
    required this.categories,
  });

  /// Biggest first.
  final List<CategorySpending> spending;
  final Map<String, Category> categories;

  /// Past this many, the rest share one grey slice.
  static const _maxSlices = 6;

  @override
  Widget build(BuildContext context) {
    // A category with more refunded than spent has no slice to draw.
    final positive = [
      for (final s in spending)
        if (s.spendingMinor > 0) s,
    ];
    final whole = positive.fold(0, (sum, s) => sum + s.spendingMinor);
    final total = spending.fold(0, (sum, s) => sum + s.spendingMinor);
    final shown = positive.length > _maxSlices + 1
        ? _maxSlices
        : positive.length;
    final rest = positive
        .skip(shown)
        .fold(0, (sum, s) => sum + s.spendingMinor);

    return Column(
      children: [
        if (positive.isNotEmpty)
          Donut(
            totalMinor: total,
            slices: [
              for (final s in positive.take(shown))
                (
                  valueMinor: s.spendingMinor,
                  color: categoryColor(
                    categories[s.categoryId]?.color ?? '#757575',
                  ),
                ),
              if (rest > 0)
                (
                  valueMinor: rest,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
            ],
          ),
        const SizedBox(height: 8),
        for (final s in spending)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CategoryAvatar(
              icon: categories[s.categoryId]?.icon ?? 'category',
              color: categories[s.categoryId]?.color ?? '#757575',
            ),
            title: Text(categories[s.categoryId]?.name ?? 'Unknown category'),
            subtitle: Text(switch (s.spendingMinor) {
              > 0 => _percent(s.spendingMinor, whole),
              0 => 'Fully refunded',
              _ => 'More refunded than spent',
            }),
            trailing: Text(
              formatPaise(s.spendingMinor),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
      ],
    );
  }
}

/// [part] of [whole] as a rounded percentage.
String _percent(int part, int whole) {
  final percent = (part * 100 + whole ~/ 2) ~/ whole;
  return percent == 0 ? '<1%' : '$percent%';
}
