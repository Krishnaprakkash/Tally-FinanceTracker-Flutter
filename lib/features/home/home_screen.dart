import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../core/vault_time.dart';
import '../../data/db/app_database.dart';
import '../../data/providers.dart';
import '../../data/stats.dart';
import '../categories/category_style.dart';
import '../common/picker_chip.dart';
import 'charts.dart';

enum _Period {
  thisMonth('This month', 1),
  sixMonths('Last 6 months', 6);

  const _Period(this.label, this.months);
  final String label;
  final int months;
}

typedef _Query = ({
  CalendarDate today,
  int count,
  String? memberId,
  String? accountId,
});

final _monthTotalsProvider =
    StreamProvider.autoDispose.family<List<MonthTotals>, _Query>((ref, q) => ref
        .watch(databaseProvider)
        .watchMonthTotals(monthsEnding(q.today, q.count),
            memberId: q.memberId, accountId: q.accountId));

final _categorySpendingProvider = StreamProvider.autoDispose
    .family<List<CategorySpending>, _Query>((ref, q) => ref
        .watch(databaseProvider)
        .watchCategorySpending(monthsEnding(q.today, q.count),
            memberId: q.memberId, accountId: q.accountId));

final _memberSpendingProvider = StreamProvider.autoDispose
    .family<List<MemberSpending>, _Query>((ref, q) => ref
        .watch(databaseProvider)
        .watchMemberSpending(monthsEnding(q.today, q.count),
            memberId: q.memberId, accountId: q.accountId));

/// The dashboard.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeState();
}

class _HomeState extends ConsumerState<HomeScreen> {
  _Period _period = _Period.thisMonth;
  String? _memberId;
  String? _accountId;

  @override
  Widget build(BuildContext context) {
    final members =
        ref.watch(memberNamesProvider).value ?? const <String, Member>{};
    final accounts = [
      for (final b in ref.watch(accountBalancesProvider).value ??
          const <AccountBalance>[])
        b.account,
    ];
    final categories = {
      for (final c
          in ref.watch(categoriesProvider).value ?? const <Category>[])
        c.id: c,
    };
    final query = (
      today: vaultToday(
          ref.watch(vaultTimezoneProvider).value ?? defaultVaultTimezone),
      count: _period.months,
      memberId: _memberId,
      accountId: _accountId,
    );
    final totals = ref.watch(_monthTotalsProvider(query));
    final byCategory = ref.watch(_categorySpendingProvider(query));
    final byMember = ref.watch(_memberSpendingProvider(query));
    final filtered = _memberId != null || _accountId != null;
    final error = totals.error ?? byCategory.error ?? byMember.error;

    Widget body() {
      if (error != null) {
        return Center(child: Text('Could not read your data: $error'));
      }
      final months = totals.value;
      final spentOn = byCategory.value;
      final spentBy = byMember.value;
      if (months == null || spentOn == null || spentBy == null) {
        return const Center(child: CircularProgressIndicator());
      }
      final income = months.fold(0, (sum, m) => sum + m.incomeMinor);
      final spending = months.fold(0, (sum, m) => sum + m.spendingMinor);
      final empty =
          months.every((m) => m.incomeMinor == 0 && m.spendingMinor == 0) &&
              spentOn.isEmpty;
      if (empty) {
        final when = _period == _Period.thisMonth
            ? 'this month'
            : 'in the last 6 months';
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              filtered
                  ? 'No income or spending $when matches these filters.'
                  : 'No income or spending $when.\n'
                      'Add one from the Transactions tab.',
              textAlign: TextAlign.center,
            ),
          ),
        );
      }

      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _Totals(income: income, spending: spending),
          if (_period == _Period.sixMonths) ...[
            const _Heading('Income vs spending'),
            const _Legend(),
            const SizedBox(height: 12),
            IncomeSpendingChart(months: months),
            const _Heading('Spending trend'),
            SpendingTrendChart(months: months),
            _MonthTable(months: months),
          ],
          const _Heading('Spending by category'),
          if (spentOn.isEmpty)
            const Text('No spending in this period.')
          else
            _CategoryBreakdown(spending: spentOn, categories: categories),
          // With a filter on there is only ever one person to show.
          if (!filtered && spentBy.isNotEmpty) ...[
            const _Heading('Spending by member'),
            _MemberSplit(spending: spentBy, members: members),
          ],
        ],
      );
    }

    final sortedMembers = [...members.values]
      ..sort((a, b) => a.displayName.compareTo(b.displayName));

    return Scaffold(
      appBar: AppBar(title: const Text('Home')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SegmentedButton<_Period>(
              segments: [
                for (final p in _Period.values)
                  ButtonSegment(value: p, label: Text(p.label)),
              ],
              selected: {_period},
              onSelectionChanged: (s) => setState(() => _period = s.single),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                PickerChip<String>(
                  name: 'Member',
                  value: _memberId,
                  options: {for (final m in sortedMembers) m.id: m.displayName},
                  onChanged: (v) => setState(() => _memberId = v),
                ),
                PickerChip<String>(
                  name: 'Account',
                  value: _accountId,
                  options: {for (final a in accounts) a.id: a.name},
                  onChanged: (v) => setState(() => _accountId = v),
                ),
                if (filtered)
                  TextButton(
                    onPressed: () =>
                        setState(() => _memberId = _accountId = null),
                    child: const Text('Clear'),
                  ),
              ],
            ),
          ),
          Expanded(child: body()),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 12),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      );
}

class _Totals extends StatelessWidget {
  const _Totals({required this.income, required this.spending});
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
                      child: Text(formatPaise(value, showFraction: false),
                          style: theme.textTheme.titleLarge),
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

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    Widget key(String label, Color color, {double height = 10}) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(width: 10, height: height, color: color),
            const SizedBox(width: 6),
            Text(label, style: Theme.of(context).textTheme.labelMedium),
          ],
        );
    return Wrap(
      spacing: 16,
      children: [
        key('Income', incomeColor(context)),
        key('Spent', spendingColor(context)),
        key('Net savings', Theme.of(context).colorScheme.onSurface, height: 2),
      ],
    );
  }
}

/// The two six-month charts as numbers.
class _MonthTable extends StatelessWidget {
  const _MonthTable({required this.months});
  final List<MonthTotals> months;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    Widget cell(String text, {bool left = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: left ? Alignment.centerLeft : Alignment.centerRight,
            child: Text(text, style: style),
          ),
        );
    String money(int paise) => formatPaise(paise, showFraction: false);

    return ExpansionTile(
      title: const Text('Monthly figures'),
      tilePadding: EdgeInsets.zero,
      shape: const Border(),
      children: [
        Table(
          columnWidths: const {0: FlexColumnWidth(0.8)},
          children: [
            TableRow(children: [
              cell('Month', left: true),
              cell('Income'),
              cell('Spent'),
              cell('Net'),
            ]),
            for (final m in months.reversed)
              TableRow(children: [
                cell(
                    DateFormat('MMM yy')
                        .format(DateTime.parse('${m.month}-01')),
                    left: true),
                cell(money(m.incomeMinor)),
                cell(money(m.spendingMinor)),
                cell(money(m.incomeMinor - m.spendingMinor)),
              ]),
          ],
        ),
      ],
    );
  }
}

/// A donut of the biggest categories, then every category ranked.
class _CategoryBreakdown extends StatelessWidget {
  const _CategoryBreakdown({required this.spending, required this.categories});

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
    final rest = positive.skip(shown).fold(0, (sum, s) => sum + s.spendingMinor);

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
                      categories[s.categoryId]?.color ?? '#757575'),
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
            subtitle: Text(s.spendingMinor > 0
                ? _percent(s.spendingMinor, whole)
                : 'More refunded than spent'),
            trailing: Text(formatPaise(s.spendingMinor),
                style: Theme.of(context).textTheme.titleMedium),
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

/// One bar per member, scaled to the biggest spender.
class _MemberSplit extends StatelessWidget {
  const _MemberSplit({required this.spending, required this.members});

  /// Biggest first.
  final List<MemberSpending> spending;
  final Map<String, Member> members;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final biggest = spending.first.spendingMinor;
    return Column(
      children: [
        for (final s in spending)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                          members[s.memberId]?.displayName ?? 'Unknown member',
                          overflow: TextOverflow.ellipsis),
                    ),
                    Text(formatPaise(s.spendingMinor),
                        style: theme.textTheme.titleSmall),
                  ],
                ),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: s.spendingMinor > 0
                      ? s.spendingMinor / biggest
                      : 0.0,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(4),
                  color: spendingColor(context),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
