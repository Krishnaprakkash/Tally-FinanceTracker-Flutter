import 'dart:convert';

import 'package:drift/drift.dart';

import '../db/app_database.dart';
import 'sync_remote.dart';

/// Pulled tables, parents first. Of these, accounts, categories, transactions
/// and budgets are also pushed, through the outbox.
const pulledTables = [
  'vaults',
  'members',
  'accounts',
  'categories',
  'recurring_rules',
  'transactions',
  'budgets',
];

/// Moves rows between the local database and the server.
///
/// Push drains the outbox oldest first. Pull reads each table from its cursor.
/// Both throw on temporary errors (offline), leaving everything resumable.
class SyncEngine {
  SyncEngine(
    this._db,
    this._remote, {
    this.pageSize = 500,
    this.overlap = const Duration(minutes: 5),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final AppDatabase _db;
  final SyncRemote _remote;
  final int pageSize;

  /// How far behind the cursor each pull starts. `updated_at` is the server
  /// transaction's start time, so a row can commit after a later-stamped one.
  final Duration overlap;
  final DateTime Function() _now;

  /// Push, then pull. Returns messages the user should see about changes the
  /// server undid.
  Future<List<String>> sync() async {
    final notices = await push();
    await pull();
    return notices;
  }

  // ---- Push ----

  Future<List<String>> push() async {
    final notices = <String>[];
    while (true) {
      final entry =
          await (_db.select(_db.outbox)
                ..where((o) => o.parkedAt.isNull())
                ..orderBy([(o) => OrderingTerm.asc(o.id)])
                ..limit(1))
              .getSingleOrNull();
      if (entry == null) return notices;

      final table = entry.targetTable;
      try {
        final payload = jsonDecode(entry.payload) as Map<String, dynamic>;
        var stored = await _remote.upsert(table, payload);
        // Ignored as stale: take the newer row the server kept.
        stored ??= await _remote.fetchRow(table, entry.rowId);
        await _settle(entry, stored);
      } on RemoteRejected catch (e) {
        if (e.message.contains('in_use_by_rule')) {
          // A close or delete the server will never accept: undo it locally.
          await _settle(entry, await _remote.fetchRow(table, entry.rowId));
          notices.add(
            "Couldn't remove it: a recurring transaction still uses it.",
          );
        } else {
          // Set it aside so the rest of the queue can go through.
          await _recordFailure(entry, e, park: true);
        }
      } on Object catch (e) {
        await _recordFailure(entry, e, park: false);
        rethrow;
      }
    }
  }

  /// Drops a finished entry and, if nothing newer is queued for the row, takes
  /// the server's version of it.
  Future<void> _settle(OutboxEntry entry, WireRow? server) {
    return _db.transaction(() async {
      // Older parked entries for this row are superseded by this one.
      await (_db.delete(_db.outbox)..where(
            (o) =>
                o.targetTable.equals(entry.targetTable) &
                o.rowId.equals(entry.rowId) &
                o.id.isSmallerOrEqualValue(entry.id),
          ))
          .go();
      if (server != null && !await _hasQueued(entry.targetTable, entry.rowId)) {
        await _write(_table(entry.targetTable), server);
      }
    });
  }

  Future<void> _recordFailure(
    OutboxEntry entry,
    Object error, {
    required bool park,
  }) {
    return (_db.update(_db.outbox)..where((o) => o.id.equals(entry.id))).write(
      OutboxCompanion(
        attempts: Value(entry.attempts + 1),
        lastError: Value(error.toString()),
        parkedAt: Value(park ? _now().toUtc() : null),
      ),
    );
  }

  /// Puts rejected entries back in the queue, in their original order.
  Future<void> retryParked() =>
      (_db.update(_db.outbox)..where((o) => o.parkedAt.isNotNull())).write(
        const OutboxCompanion(parkedAt: Value(null)),
      );

  // ---- Pull ----

  Future<void> pull() async {
    for (final name in pulledTables) {
      await _pullTable(name);
    }
  }

  Future<void> _pullTable(String name) async {
    final table = _table(name);
    final state = await (_db.select(
      _db.syncState,
    )..where((s) => s.targetTable.equals(name))).getSingleOrNull();
    var cursor = state?.cursor;
    final since = cursor?.subtract(overlap);

    PageKey? after;
    while (true) {
      final rows = await _remote.fetchPage(
        name,
        since: since,
        after: after,
        limit: pageSize,
      );
      // Rows and cursor move together, so an interrupted pull resumes cleanly.
      await _db.transaction(() async {
        for (final row in rows) {
          await _merge(table, row);
          final updatedAt = DateTime.parse(row['updated_at'] as String).toUtc();
          if (cursor == null || updatedAt.isAfter(cursor!)) cursor = updatedAt;
        }
        await _db
            .into(_db.syncState)
            .insertOnConflictUpdate(
              SyncStateCompanion.insert(
                targetTable: name,
                cursor: Value(cursor),
                // Only a finished table counts as pulled.
                lastPulledAt: Value(
                  rows.length < pageSize ? _now().toUtc() : state?.lastPulledAt,
                ),
              ),
            );
      });
      if (rows.length < pageSize) return;
      after = (
        updatedAt: rows.last['updated_at'] as String,
        id: rows.last['id'] as String,
      );
    }
  }

  /// Applies one pulled row unless it is already here, or a newer local edit is
  /// still waiting to be pushed.
  Future<void> _merge(TableInfo<Table, Object?> table, WireRow server) async {
    final name = table.actualTableName;
    final id = server['id'] as String;
    final local = await _db
        .customSelect(
          'SELECT * FROM $name WHERE id = ?',
          variables: [Variable<String>(id)],
        )
        .getSingleOrNull();

    if (local != null) {
      final serverUpdated = DateTime.parse(server['updated_at'] as String);
      // Seen before: the overlap window re-reads recent rows.
      if (local.read<DateTime>('updated_at').isAtSameMomentAs(serverUpdated)) {
        return;
      }

      final serverEdit = server['client_modified_at'] as String?;
      if (serverEdit != null && await _hasQueued(name, id)) {
        // On a tie the server wins: it may have turned a delete into a close.
        if (local
            .read<DateTime>('client_modified_at')
            .isAfter(DateTime.parse(serverEdit))) {
          return;
        }
      }
    }
    await _write(table, server);
  }

  Future<bool> _hasQueued(String table, String rowId) async {
    final rows =
        await (_db.select(_db.outbox)
              ..where(
                (o) => o.targetTable.equals(table) & o.rowId.equals(rowId),
              )
              ..limit(1))
            .get();
    return rows.isNotEmpty;
  }

  TableInfo<Table, Object?> _table(String name) =>
      _db.allTables.firstWhere((t) => t.actualTableName == name);

  /// Replaces the local row. Server-only columns are ignored.
  Future<void> _write(TableInfo<Table, Object?> table, WireRow row) async {
    final columns = table.$columns;
    await _db.customInsert(
      'INSERT OR REPLACE INTO ${table.actualTableName} '
      '(${columns.map((c) => c.name).join(', ')}) '
      'VALUES (${List.filled(columns.length, '?').join(', ')})',
      variables: [for (final c in columns) _variable(c.type, row[c.name])],
      updates: {table},
    );
  }

  Variable<Object> _variable(Object type, Object? value) {
    if (value == null) return const Variable(null);
    return switch (type) {
      DriftSqlType.dateTime => Variable<DateTime>(
        DateTime.parse(value as String).toUtc(),
      ),
      DriftSqlType.bool => Variable<bool>(value as bool),
      DriftSqlType.int => Variable<int>((value as num).toInt()),
      DriftSqlType.string => Variable<String>(value as String),
      _ => throw StateError('Unsynced column type $type'),
    };
  }
}
