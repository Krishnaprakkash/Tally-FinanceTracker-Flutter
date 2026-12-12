import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:finance_tracker/data/db/app_database.dart';
import 'package:finance_tracker/data/db/enums.dart';
import 'package:finance_tracker/data/local_writer.dart';
import 'package:finance_tracker/data/sync/supabase_remote.dart';
import 'package:finance_tracker/data/sync/sync_engine.dart';
import 'package:finance_tracker/data/sync/sync_providers.dart';
import 'package:finance_tracker/data/sync/sync_remote.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 12, 1, 10);

/// An in-memory server with the same newest-edit-wins rule as the real one.
class FakeRemote implements SyncRemote {
  final tables = <String, Map<String, WireRow>>{};

  /// `table/id` of every upsert that reached the server, in order.
  final upserts = <String>[];
  var offline = false;

  /// Rows the server refuses, by id, with the error message.
  final reject = <String, String>{};
  var clock = _t0;

  WireRow? row(String table, String id) => tables[table]?[id];

  /// Stores a row as the server would, stamping `updated_at`.
  WireRow put(String table, WireRow row, {DateTime? updatedAt}) {
    clock = clock.add(const Duration(seconds: 1));
    final stored = {
      ...row,
      'updated_at': (updatedAt ?? clock).toIso8601String(),
    };
    (tables[table] ??= {})[row['id'] as String] = stored;
    return stored;
  }

  void _connect() {
    if (offline) throw Exception('no network');
  }

  @override
  Future<WireRow?> upsert(String table, Map<String, dynamic> row) async {
    _connect();
    final id = row['id'] as String;
    upserts.add('$table/$id');
    final message = reject[id];
    if (message != null) throw RemoteRejected(message);
    final old = this.row(table, id);
    if (old != null &&
        DateTime.parse(row['client_modified_at'] as String)
            .isBefore(DateTime.parse(old['client_modified_at'] as String))) {
      return null;
    }
    return put(table, row);
  }

  @override
  Future<WireRow?> fetchRow(String table, String id) async {
    _connect();
    return row(table, id);
  }

  @override
  Future<List<WireRow>> fetchPage(
    String table, {
    DateTime? since,
    PageKey? after,
    required int limit,
  }) async {
    _connect();
    int compare(String at, String id, String otherAt, String otherId) {
      final c = DateTime.parse(at).compareTo(DateTime.parse(otherAt));
      return c != 0 ? c : id.compareTo(otherId);
    }

    final rows =
        (tables[table]?.values ?? const <WireRow>[]).where((r) {
          final at = r['updated_at'] as String;
          if (after != null) {
            return compare(at, r['id'] as String, after.updatedAt, after.id) >
                0;
          }
          return since == null || DateTime.parse(at).isAfter(since);
        }).toList()..sort(
          (a, b) => compare(
            a['updated_at'] as String,
            a['id'] as String,
            b['updated_at'] as String,
            b['id'] as String,
          ),
        );
    return rows.take(limit).toList();
  }
}

WireRow accountRow(
  String id, {
  String name = 'Bank',
  bool closed = false,
  DateTime? edited,
  DateTime? deleted,
}) => {
  'id': id,
  'vault_id': 'v1',
  'owner_member_id': 'm1',
  'name': name,
  'type': 'bank',
  'opening_balance_minor': 0,
  'credit_limit_minor': null,
  'closed': closed,
  'in_balance': true,
  'in_savings': true,
  'client_modified_at': (edited ?? _t0).toIso8601String(),
  'deleted_at': deleted?.toIso8601String(),
};

void main() {
  late AppDatabase db;
  late LocalWriter writer;
  late FakeRemote remote;
  late SyncEngine engine;
  var clock = _t0;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    clock = _t0;
    writer = LocalWriter(db, now: () => clock);
    remote = FakeRemote();
    engine = SyncEngine(db, remote, pageSize: 2);
  });
  tearDown(() => db.close());

  Account account(String id, {String name = 'Bank', bool closed = false}) =>
      Account(
        id: id,
        vaultId: 'v1',
        ownerMemberId: 'm1',
        name: name,
        type: AccountType.bank,
        openingBalanceMinor: 0,
        closed: closed,
        inBalance: true,
        inSavings: true,
        clientModifiedAt: _t0,
        updatedAt: _t0,
      );

  Future<Account> local(String id) =>
      (db.select(db.accounts)..where((a) => a.id.equals(id))).getSingle();

  Future<List<OutboxEntry>> outbox() => db.select(db.outbox).get();

  group('push', () {
    test('sends entries oldest first and empties the outbox', () async {
      await writer.saveAccount(account('b'));
      await writer.saveAccount(account('a'));
      await writer.saveAccount(account('b', name: 'Renamed'));
      await engine.push();

      expect(remote.upserts, ['accounts/b', 'accounts/a', 'accounts/b']);
      expect(remote.row('accounts', 'b')!['name'], 'Renamed');
      expect(await outbox(), isEmpty);
    });

    test('keeps everything in order while offline, then retries', () async {
      await writer.saveAccount(account('a'));
      await writer.saveAccount(account('b'));
      remote.offline = true;
      await expectLater(engine.push(), throwsException);
      await expectLater(engine.push(), throwsException);

      final queued = await outbox();
      expect(queued.map((e) => e.rowId), ['a', 'b']);
      expect(queued.first.attempts, 2);
      expect(queued.first.parkedAt, isNull);

      remote.offline = false;
      await engine.push();
      expect(remote.upserts, ['accounts/a', 'accounts/b']);
      expect(await outbox(), isEmpty);
    });

    test(
      'parks a refused row without blocking the rest, and can retry it',
      () async {
        remote.reject['bad'] = 'violates check constraint';
        await writer.saveAccount(account('bad'));
        await writer.saveAccount(account('good'));
        await engine.push();

        expect(remote.row('accounts', 'good'), isNotNull);
        final parked = (await outbox()).single;
        expect(parked.rowId, 'bad');
        expect(parked.parkedAt, isNotNull);
        expect(parked.lastError, contains('check constraint'));

        remote.reject.clear();
        await engine.retryParked();
        await engine.push();
        expect(remote.row('accounts', 'bad'), isNotNull);
        expect(await outbox(), isEmpty);
      },
    );

    test('a later accepted edit replaces a parked one', () async {
      remote.reject['a'] = 'violates check constraint';
      await writer.saveAccount(account('a'));
      await engine.push();
      remote.reject.clear();
      await writer.saveAccount(account('a', name: 'Fixed'));
      await engine.push();

      expect(await outbox(), isEmpty);
      expect(remote.row('accounts', 'a')!['name'], 'Fixed');
    });

    test('a close blocked by a recurring rule is undone locally', () async {
      remote.put('accounts', accountRow('a'));
      await engine.pull();
      remote.reject['a'] = 'in_use_by_rule';
      await writer.saveAccount(account('a', closed: true));

      final notices = await engine.push();

      expect(notices, hasLength(1));
      expect((await local('a')).closed, isFalse);
      expect(await outbox(), isEmpty);
    });

    test('a stale write is ignored and the newer server row wins', () async {
      remote.put(
        'accounts',
        accountRow(
          'a',
          name: 'Newer',
          edited: _t0.add(const Duration(hours: 1)),
        ),
      );
      await writer.saveAccount(account('a', name: 'Older'));

      await engine.push();

      expect(remote.row('accounts', 'a')!['name'], 'Newer');
      expect((await local('a')).name, 'Newer');
      expect(await outbox(), isEmpty);
    });
  });

  group('pull', () {
    test('first sync fetches every page', () async {
      for (var i = 0; i < 5; i++) {
        // Same timestamp, so paging has to break the tie on id.
        remote.put('accounts', accountRow('a$i'), updatedAt: _t0);
      }
      await engine.pull();

      expect(await db.select(db.accounts).get(), hasLength(5));
      final states = await db.select(db.syncState).get();
      expect(states.map((s) => s.targetTable).toSet(), pulledTables.toSet());
      expect(states.every((s) => s.lastPulledAt != null), isTrue);
    });

    test('pulls read-only tables', () async {
      remote.put('members', {
        'id': 'm1',
        'vault_id': 'v1',
        'auth_uid': 'server-only column',
        'display_name': 'Asha',
        'role': 'admin',
        'active': true,
        'created_at': _t0.toIso8601String(),
      });
      await engine.pull();

      final member = await db.select(db.members).getSingle();
      expect(member.role, MemberRole.admin);
      expect(member.active, isTrue);
    });

    test(
      'the overlap window catches a late commit and skips rows already seen',
      () async {
        remote.put('accounts', accountRow('a'), updatedAt: _t0);
        await engine.pull();
        // Marks the local copy, to show that re-reading it changes nothing.
        await (db.update(db.accounts)..where((a) => a.id.equals('a'))).write(
          const AccountsCompanion(name: Value('untouched')),
        );

        // Committed after that pull, but stamped a minute before the cursor.
        remote.put(
          'accounts',
          accountRow('late'),
          updatedAt: _t0.subtract(const Duration(minutes: 1)),
        );
        await engine.pull();

        expect((await local('late')).name, 'Bank');
        expect((await local('a')).name, 'untouched');
      },
    );

    test('keeps a newer local edit that has not been pushed yet', () async {
      remote.put('accounts', accountRow('a'));
      clock = _t0.add(const Duration(hours: 1));
      await writer.saveAccount(account('a', name: 'Mine'));

      await engine.pull();

      expect((await local('a')).name, 'Mine');
    });

    test('replaces an older local edit even if it is still queued', () async {
      await writer.saveAccount(account('a', name: 'Mine'));
      remote.put(
        'accounts',
        accountRow(
          'a',
          name: 'Theirs',
          edited: _t0.add(const Duration(hours: 1)),
        ),
      );

      await engine.pull();

      expect((await local('a')).name, 'Theirs');
    });

    test('a soft delete propagates', () async {
      remote.put('accounts', accountRow('a'));
      await engine.pull();
      final later = _t0.add(const Duration(hours: 1));
      remote.put('accounts', accountRow('a', edited: later, deleted: later));

      await engine.pull();

      expect(await db.watchAccounts().first, isEmpty);
    });

    test('a delete the server turned into a close clears deleted_at', () async {
      await writer.saveAccount(account('a'));
      await writer.deleteAccount('a');
      // Same client_modified_at as the local delete.
      remote.put('accounts', accountRow('a', closed: true));

      await engine.pull();

      final row = await local('a');
      expect(row.deletedAt, isNull);
      expect(row.closed, isTrue);
    });
  });

  test('a local write can clear a column back to null', () async {
    await writer.saveAccount(account('a'));
    await writer.deleteAccount('a');
    await writer.saveAccount(account('a'));
    expect((await local('a')).deletedAt, isNull);
  });

  test('only errors about the row itself are permanent', () {
    for (final code in ['23503', '23514', '42501', 'P0001', 'PGRST204']) {
      expect(isPermanentCode(code), isTrue, reason: code);
    }
    for (final code in [null, 'PGRST301', '40001', '53300', '503']) {
      expect(isPermanentCode(code), isFalse, reason: '$code');
    }
  });

  test('retry delay doubles up to five minutes', () {
    expect(retryDelay(1), const Duration(seconds: 2));
    expect(retryDelay(3), const Duration(seconds: 8));
    expect(retryDelay(40), const Duration(minutes: 5));
  });
}
