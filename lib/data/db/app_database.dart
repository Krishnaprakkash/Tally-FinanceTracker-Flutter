import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'enums.dart';
import 'tables.dart';

part 'app_database.g.dart';

/// An account row with its computed balance (paise). For a credit card the
/// balance is the outstanding amount.
typedef AccountBalance = ({Account account, int balanceMinor});

@DriftDatabase(
  tables: [
    Vaults,
    Members,
    RecurringRules,
    Accounts,
    Categories,
    Transactions,
    Budgets,
    Outbox,
    SyncState,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  /// The on-disk database in the app's documents folder.
  factory AppDatabase.open() => AppDatabase(
        LazyDatabase(() async {
          final dir = await getApplicationDocumentsDirectory();
          return NativeDatabase.createInBackground(
            File(p.join(dir.path, 'finance.sqlite')),
          );
        }),
      );

  @override
  int get schemaVersion => 1;

  /// Upgrade steps, keyed by the version they upgrade *from*. Add
  /// `1: (m) async { ... }` when schemaVersion becomes 2. Until go-live the
  /// schema may simply be rewritten instead.
  static final Map<int, Future<void> Function(Migrator m)> _steps = {};

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) => m.createAll(),
        onUpgrade: (m, from, to) async {
          for (var v = from; v < to; v++) {
            final step = _steps[v];
            if (step == null) {
              throw StateError('No migration from schema version $v');
            }
            await step(m);
          }
        },
      );

  // ---- Reads: live rows only ----

  Stream<List<Account>> watchAccounts() =>
      (select(accounts)..where((a) => a.deletedAt.isNull())).watch();

  Stream<List<Category>> watchCategories() =>
      (select(categories)..where((c) => c.deletedAt.isNull())).watch();

  Stream<List<Txn>> watchTransactions() => (select(transactions)
        ..where((t) => t.deletedAt.isNull())
        ..orderBy([
          (t) => OrderingTerm.desc(t.occurredOn),
          (t) => OrderingTerm.desc(t.clientModifiedAt),
        ]))
      .watch();

  Stream<List<Budget>> watchBudgets() =>
      (select(budgets)..where((b) => b.deletedAt.isNull())).watch();

  // ---- Balances ----

  // Signed effect of one transaction on account `a`: money in is positive.
  //   expense -amt, income +amt, refund +amt,
  //   transfer: -amt on the source (account_id), +amt on the target.
  // A credit card is a liability, so the same effect is subtracted from what
  // was owed. Investment accounts are plain assets (contributions only).
  static const _balanceSql = '''
    SELECT a.*,
      a.opening_balance_minor
      + (CASE WHEN a.type = 'credit_card' THEN -1 ELSE 1 END)
      * COALESCE((
          SELECT SUM(
            CASE
              WHEN t.account_id = a.id THEN
                CASE t.type
                  WHEN 'income' THEN t.amount_minor
                  WHEN 'refund' THEN t.amount_minor
                  ELSE -t.amount_minor
                END
              ELSE t.amount_minor
            END)
          FROM transactions t
          WHERE t.deleted_at IS NULL
            AND (t.account_id = a.id OR t.to_account_id = a.id)
        ), 0) AS balance_minor
    FROM accounts a
    WHERE a.deleted_at IS NULL
    ORDER BY a.name COLLATE NOCASE
  ''';

  /// Live accounts with computed balances, updating as transactions change.
  Stream<List<AccountBalance>> watchAccountBalances() => customSelect(
        _balanceSql,
        readsFrom: {accounts, transactions},
      ).map((row) {
        return (
          account: accounts.map(row.data),
          balanceMinor: row.read<int>('balance_minor'),
        );
      }).watch();

  Future<List<AccountBalance>> accountBalances() => watchAccountBalances().first;
}
