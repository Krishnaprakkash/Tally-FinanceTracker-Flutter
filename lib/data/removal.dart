import 'package:drift/drift.dart';

import 'db/app_database.dart';
import 'local_writer.dart';

/// What "Remove" did.
enum Removal { deleted, closed }

/// Remove was refused because these active recurring rules use the row.
class UsedByRules implements Exception {
  const UsedByRules(this.rules);
  final List<RecurringRule> rules;
}

/// "Remove" for accounts and categories: delete if it has no transactions,
/// otherwise close it (hidden, history intact, reopenable). The server enforces
/// the same, in case another phone added a transaction this one hasn't seen.
class Remover {
  Remover(this._db, this._writer);
  final AppDatabase _db;
  final LocalWriter _writer;

  Future<Removal> removeAccount(String id) => _db.transaction(() async {
        await _checkRules((r) => r.accountId.equals(id) | r.toAccountId.equals(id));
        if (!await _hasTransactions(
            (t) => t.accountId.equals(id) | t.toAccountId.equals(id))) {
          await _writer.deleteAccount(id);
          return Removal.deleted;
        }
        final row = await (_db.select(_db.accounts)..where((a) => a.id.equals(id)))
            .getSingle();
        await _writer.saveAccount(row.copyWith(closed: true));
        return Removal.closed;
      });

  Future<Removal> removeCategory(String id) => _db.transaction(() async {
        await _checkRules((r) => r.categoryId.equals(id));
        if (!await _hasTransactions((t) => t.categoryId.equals(id))) {
          await _writer.deleteCategory(id);
          return Removal.deleted;
        }
        final row = await (_db.select(_db.categories)..where((c) => c.id.equals(id)))
            .getSingle();
        await _writer.saveCategory(row.copyWith(closed: true));
        return Removal.closed;
      });

  Future<void> _checkRules(
      Expression<bool> Function($RecurringRulesTable r) uses) async {
    final rules = await (_db.select(_db.recurringRules)
          ..where((r) => r.active & r.deletedAt.isNull() & uses(r)))
        .get();
    if (rules.isNotEmpty) throw UsedByRules(rules);
  }

  /// Soft-deleted transactions don't count.
  Future<bool> _hasTransactions(
      Expression<bool> Function($TransactionsTable t) uses) async {
    final rows = await (_db.select(_db.transactions)
          ..where((t) => t.deletedAt.isNull() & uses(t))
          ..limit(1))
        .get();
    return rows.isNotEmpty;
  }
}
