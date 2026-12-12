import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/vault_time.dart';
import 'db/app_database.dart';

/// A budget's id comes from its category, so two phones that budget the same
/// category while offline write the same row (the server allows only one).
String budgetId(String vaultId, String categoryId) =>
    const Uuid().v5(Namespace.url.value, 'budget:$vaultId:$categoryId');

/// A budget against one month's spending (expenses minus refunds, so it can be
/// negative).
typedef BudgetProgress = ({Budget budget, String categoryName, int spentMinor});

/// Percentages of the limit that raise an alert, lowest first.
const budgetThresholds = [80, 100];

/// The thresholds that [spentMinor] has reached.
List<int> reachedThresholds(int spentMinor, int limitMinor) => [
  for (final t in budgetThresholds)
    if (spentMinor * 100 >= limitMinor * t) t,
];

extension BudgetQueries on AppDatabase {
  /// Every budget with its spending in [month] (`yyyy-MM`), by category name.
  /// Budgets of deleted or closed categories are left out.
  Selectable<BudgetProgress> budgetProgress(String month) =>
      customSelect(
        '''
        SELECT b.*, c.name AS category_name,
          COALESCE((
            SELECT SUM(CASE t.type
                         WHEN 'expense' THEN t.amount_minor
                         ELSE -t.amount_minor
                       END)
            FROM transactions t
            WHERE t.deleted_at IS NULL
              AND t.category_id = b.category_id
              AND t.type IN ('expense', 'refund')
              AND substr(t.occurred_on, 1, 7) = ?1
          ), 0) AS spent
        FROM budgets b
        JOIN categories c ON c.id = b.category_id
        WHERE b.deleted_at IS NULL
          AND c.deleted_at IS NULL
          AND c.closed = 0
        ORDER BY c.name COLLATE NOCASE
        ''',
        variables: [Variable<String>(month)],
        readsFrom: {budgets, categories, transactions},
      ).map(
        (row) => (
          budget: budgets.map(row.data),
          categoryName: row.read<String>('category_name'),
          spentMinor: row.read<int>('spent'),
        ),
      );
}

typedef BudgetAlert = ({
  String categoryId,
  String categoryName,
  String month,
  int threshold,
  int spentMinor,
  int limitMinor,
});

/// Raises this month's budget alerts, each (category, month, threshold) once on
/// this device.
class BudgetAlerter {
  BudgetAlerter(this._db, this._notify, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AppDatabase _db;

  /// Returns false if the alert could not be shown, so it is tried again later.
  final Future<bool> Function(BudgetAlert alert) _notify;
  final DateTime Function() _now;
  Future<void> _last = Future.value();

  /// Overlapping calls run one after another, so none sends an alert twice.
  Future<void> check() =>
      _last = _last.catchError((Object _) {}).then((_) => _check());

  Future<void> _check() async {
    final vault = await _db.select(_db.vaults).getSingleOrNull();
    final month = vaultToday(
      vault?.timezone ?? defaultVaultTimezone,
      now: _now(),
    ).toString().substring(0, 7);

    for (final p in await _db.budgetProgress(month).get()) {
      final categoryId = p.budget.categoryId;
      final reached = reachedThresholds(
        p.spentMinor,
        p.budget.monthlyLimitMinor,
      );
      if (reached.isEmpty) continue;
      final sent =
          await (_db.select(_db.budgetAlerts)..where(
                (a) => a.categoryId.equals(categoryId) & a.month.equals(month),
              ))
              .get();
      // Only the highest is worth saying when both are crossed at once.
      final highest = reached.last;
      if (sent.any((a) => a.threshold >= highest)) continue;

      final shown = await _notify((
        categoryId: categoryId,
        categoryName: p.categoryName,
        month: month,
        threshold: highest,
        spentMinor: p.spentMinor,
        limitMinor: p.budget.monthlyLimitMinor,
      ));
      if (!shown) continue;
      for (final threshold in reached) {
        await _db
            .into(_db.budgetAlerts)
            .insert(
              BudgetAlertsCompanion.insert(
                categoryId: categoryId,
                month: month,
                threshold: threshold,
              ),
              mode: InsertMode.insertOrIgnore,
            );
      }
    }
  }
}
