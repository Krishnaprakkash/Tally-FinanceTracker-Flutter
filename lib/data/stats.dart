import 'package:drift/drift.dart';

import '../core/vault_time.dart';
import 'db/app_database.dart';

// Chart aggregations. Everywhere here:
//   * spending is expenses minus refunds, so it can be negative (a refund
//     landing in a later month than its expense);
//   * transfers are neither spending nor income;
//   * the member filter and split use the owner of the paying account.
//
// Months are `yyyy-MM`. `occurred_on` is already a calendar date in the vault,
// so only picking the months (from `vaultToday`) involves the timezone.

/// The [count] months up to and including [today]'s, oldest first.
List<String> monthsEnding(CalendarDate today, int count) => [
      for (var back = count - 1; back >= 0; back--)
        // DateTime rolls a month below 1 into the previous year.
        CalendarDate(
          DateTime.utc(today.year, today.month - back).year,
          DateTime.utc(today.year, today.month - back).month,
          1,
        ).toString().substring(0, 7),
    ];

typedef MonthTotals = ({String month, int incomeMinor, int spendingMinor});
typedef CategorySpending = ({String categoryId, int spendingMinor});
typedef MemberSpending = ({String memberId, int spendingMinor});

const _spending = '''
  SUM(CASE t.type
        WHEN 'expense' THEN t.amount_minor
        WHEN 'refund' THEN -t.amount_minor
        ELSE 0
      END)''';

extension StatsQueries on AppDatabase {
  /// Income and spending for each of [months] (ascending, no gaps), including
  /// months with nothing in them.
  Stream<List<MonthTotals>> watchMonthTotals(
    List<String> months, {
    String? memberId,
    String? accountId,
  }) =>
      _stats(
        '''
        SELECT substr(t.occurred_on, 1, 7) AS month,
          SUM(CASE t.type WHEN 'income' THEN t.amount_minor ELSE 0 END)
            AS income,
          $_spending AS spending
        ''',
        'GROUP BY month',
        months,
        memberId,
        accountId,
      ).watch().map((rows) {
        final byMonth = {for (final r in rows) r.read<String>('month'): r};
        return [
          for (final month in months)
            (
              month: month,
              incomeMinor: byMonth[month]?.read<int>('income') ?? 0,
              spendingMinor: byMonth[month]?.read<int>('spending') ?? 0,
            ),
        ];
      });

  /// Spending per expense category over [months], biggest first. Categories
  /// that net to zero are left out.
  Stream<List<CategorySpending>> watchCategorySpending(
    List<String> months, {
    String? memberId,
    String? accountId,
  }) =>
      _stats(
        'SELECT t.category_id, $_spending AS spending',
        '''
        GROUP BY t.category_id HAVING spending <> 0
        ORDER BY spending DESC, t.category_id
        ''',
        months,
        memberId,
        accountId,
        where: "t.type IN ('expense', 'refund')",
      ).map((r) {
        return (
          categoryId: r.read<String>('category_id'),
          spendingMinor: r.read<int>('spending'),
        );
      }).watch();

  /// Spending per account owner over [months], biggest first. Members who net
  /// to zero are left out.
  Stream<List<MemberSpending>> watchMemberSpending(
    List<String> months, {
    String? memberId,
    String? accountId,
  }) =>
      _stats(
        'SELECT a.owner_member_id AS member_id, $_spending AS spending',
        '''
        GROUP BY a.owner_member_id HAVING spending <> 0
        ORDER BY spending DESC, a.owner_member_id
        ''',
        months,
        memberId,
        accountId,
        // A pull can bring a transaction before its account.
        where: "t.type IN ('expense', 'refund') AND a.id IS NOT NULL",
      ).map((r) {
        return (
          memberId: r.read<String>('member_id'),
          spendingMinor: r.read<int>('spending'),
        );
      }).watch();

  /// The shared FROM and WHERE. A deleted account still counts: its live
  /// transactions are history.
  Selectable<QueryRow> _stats(
    String select,
    String tail,
    List<String> months,
    String? memberId,
    String? accountId, {
    String where = "t.type <> 'transfer'",
  }) =>
      customSelect(
        '''
        $select
        FROM transactions t
        LEFT JOIN accounts a ON a.id = t.account_id
        WHERE t.deleted_at IS NULL
          AND $where
          AND substr(t.occurred_on, 1, 7) BETWEEN ?1 AND ?2
          AND (?3 IS NULL OR a.owner_member_id = ?3)
          AND (?4 IS NULL OR t.account_id = ?4)
        $tail
        ''',
        variables: [
          Variable<String>(months.first),
          Variable<String>(months.last),
          Variable<String>(memberId),
          Variable<String>(accountId),
        ],
        readsFrom: {transactions, accounts},
      );
}
