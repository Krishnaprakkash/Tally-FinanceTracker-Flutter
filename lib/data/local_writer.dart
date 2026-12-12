import 'dart:convert';

import 'package:drift/drift.dart';

import 'db/app_database.dart';

/// Outbox `target_table` values: the Postgres table names.
abstract final class SyncTables {
  static const accounts = 'accounts';
  static const categories = 'categories';
  static const transactions = 'transactions';
  static const budgets = 'budgets';
}

/// The only way two-way synced rows are written locally.
///
/// Each call stamps `client_modified_at`, writes the row and appends the full
/// row to the outbox in one SQLite transaction, so the two never disagree.
/// Callers supply the whole row (including a client-generated id and
/// `vault_id`); the server decides whether a stale write wins.
class LocalWriter {
  LocalWriter(this._db, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _now;

  DateTime _stamp() => _now().toUtc();

  Future<void> saveAccount(Account row) {
    final s = _stamp();
    return _put(
      _db.accounts,
      SyncTables.accounts,
      row.copyWith(clientModifiedAt: s),
    );
  }

  Future<void> saveCategory(Category row) {
    final s = _stamp();
    return _put(
      _db.categories,
      SyncTables.categories,
      row.copyWith(clientModifiedAt: s),
    );
  }

  Future<void> saveTransaction(Txn row) {
    final s = _stamp();
    return _put(
      _db.transactions,
      SyncTables.transactions,
      row.copyWith(clientModifiedAt: s),
    );
  }

  Future<void> saveBudget(Budget row) {
    final s = _stamp();
    return _put(
      _db.budgets,
      SyncTables.budgets,
      row.copyWith(clientModifiedAt: s),
    );
  }

  // Soft deletes: the row stays with `deleted_at` set so the deletion syncs.
  // Whether an account or category is deleted or closed is decided by the
  // caller (delete-if-empty, else close).

  Future<void> deleteAccount(String id) async {
    final row = await (_db.select(
      _db.accounts,
    )..where((a) => a.id.equals(id))).getSingle();
    final s = _stamp();
    await _put(
      _db.accounts,
      SyncTables.accounts,
      row.copyWith(deletedAt: Value(s), clientModifiedAt: s),
    );
  }

  Future<void> deleteCategory(String id) async {
    final row = await (_db.select(
      _db.categories,
    )..where((c) => c.id.equals(id))).getSingle();
    final s = _stamp();
    await _put(
      _db.categories,
      SyncTables.categories,
      row.copyWith(deletedAt: Value(s), clientModifiedAt: s),
    );
  }

  Future<void> deleteTransaction(String id) async {
    final row = await (_db.select(
      _db.transactions,
    )..where((t) => t.id.equals(id))).getSingle();
    final s = _stamp();
    await _put(
      _db.transactions,
      SyncTables.transactions,
      row.copyWith(deletedAt: Value(s), clientModifiedAt: s),
    );
  }

  Future<void> deleteBudget(String id) async {
    final row = await (_db.select(
      _db.budgets,
    )..where((b) => b.id.equals(id))).getSingle();
    final s = _stamp();
    await _put(
      _db.budgets,
      SyncTables.budgets,
      row.copyWith(deletedAt: Value(s), clientModifiedAt: s),
    );
  }

  Future<void> _put<T extends Table, D extends Insertable<D>>(
    TableInfo<T, D> table,
    String name,
    D row,
  ) {
    final payload = _wire(row);
    return _db.transaction(() async {
      // Replace, not upsert: Drift's upsert would leave a column that was
      // cleared to null (a note, `deleted_at`) at its old value.
      await _db.into(table).insert(row, mode: InsertMode.insertOrReplace);
      await _db
          .into(_db.outbox)
          .insert(
            OutboxCompanion.insert(
              targetTable: name,
              rowId: payload['id']! as String,
              payload: jsonEncode(payload),
              createdAt: _stamp(),
            ),
          );
    });
  }

  /// The row as the server expects it: snake_case columns, enum labels,
  /// ISO-8601 UTC timestamps. `updated_at` is server-owned, so it is dropped.
  Map<String, Object?> _wire(Insertable<Object?> row) {
    final out = <String, Object?>{};
    row.toColumns(false).forEach((column, expr) {
      if (column == 'updated_at') return;
      final value = (expr as Variable<Object>).value;
      out[column] = value is DateTime ? value.toUtc().toIso8601String() : value;
    });
    return out;
  }
}
