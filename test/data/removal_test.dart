import 'package:drift/native.dart';
import 'package:finance_tracker/data/db/app_database.dart';
import 'package:finance_tracker/data/db/enums.dart';
import 'package:finance_tracker/data/local_writer.dart';
import 'package:finance_tracker/data/removal.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 12, 1);

void main() {
  late AppDatabase db;
  late LocalWriter writer;
  late Remover remover;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    writer = LocalWriter(db);
    remover = Remover(db, writer);
    for (final id in ['a', 'b']) {
      await writer.saveAccount(
        Account(
          id: id,
          vaultId: 'v1',
          ownerMemberId: 'm1',
          name: id,
          type: AccountType.bank,
          openingBalanceMinor: 0,
          closed: false,
          inBalance: true,
          inSavings: true,
          clientModifiedAt: _t0,
          updatedAt: _t0,
        ),
      );
    }
    await writer.saveCategory(
      Category(
        id: 'c',
        vaultId: 'v1',
        name: 'Food',
        kind: CategoryKind.expense,
        icon: 'restaurant',
        color: '#112233',
        closed: false,
        clientModifiedAt: _t0,
        updatedAt: _t0,
      ),
    );
  });
  tearDown(() => db.close());

  /// An expense on `a` in `c`, or a transfer from `a` to `b`.
  Future<void> addTransaction({bool transfer = false}) =>
      writer.saveTransaction(
        Txn(
          id: 't',
          vaultId: 'v1',
          accountId: 'a',
          toAccountId: transfer ? 'b' : null,
          type: transfer ? TransactionType.transfer : TransactionType.expense,
          amountMinor: 100,
          categoryId: transfer ? null : 'c',
          occurredOn: '2026-12-01',
          createdBy: 'm1',
          clientModifiedAt: _t0,
          updatedAt: _t0,
        ),
      );

  /// A monthly rule shaped like [addTransaction].
  Future<void> addRule({
    bool transfer = false,
    bool active = true,
    DateTime? deletedAt,
  }) => db
      .into(db.recurringRules)
      .insert(
        RecurringRule(
          id: 'r',
          vaultId: 'v1',
          type: transfer ? TransactionType.transfer : TransactionType.expense,
          amountMinor: 100,
          accountId: 'a',
          toAccountId: transfer ? 'b' : null,
          categoryId: transfer ? null : 'c',
          createdBy: 'm1',
          freq: RecurringFreq.monthly,
          intervalN: 1,
          dayOfMonth: 1,
          startOn: '2026-12-01',
          nextRunOn: '2027-01-01',
          active: active,
          updatedAt: _t0,
          deletedAt: deletedAt,
        ),
      );

  Future<Account> account(String id) =>
      (db.select(db.accounts)..where((a) => a.id.equals(id))).getSingle();
  Future<Category> category() => db.select(db.categories).getSingle();

  test('an unused account or category is deleted', () async {
    expect(await remover.removeAccount('a'), Removal.deleted);
    expect(await remover.removeCategory('c'), Removal.deleted);
    expect((await account('a')).deletedAt, isNotNull);
    expect((await category()).deletedAt, isNotNull);
  });

  test(
    'with transactions it is closed, not deleted, and queued to sync',
    () async {
      await addTransaction();
      expect(await remover.removeAccount('a'), Removal.closed);
      expect(await remover.removeCategory('c'), Removal.closed);

      final a = await account('a');
      expect(a.closed, isTrue);
      expect(a.deletedAt, isNull);
      final c = await category();
      expect(c.closed, isTrue);
      expect(c.deletedAt, isNull);
      final last = (await db.select(db.outbox).get()).last;
      expect(last.targetTable, 'categories');
      expect(last.payload, contains('"closed":true'));
    },
  );

  test('receiving a transfer counts as having transactions', () async {
    await addTransaction(transfer: true);
    expect(await remover.removeAccount('b'), Removal.closed);
  });

  test('deleted transactions do not count', () async {
    await addTransaction();
    await writer.deleteTransaction('t');
    expect(await remover.removeAccount('a'), Removal.deleted);
    expect(await remover.removeCategory('c'), Removal.deleted);
  });

  test('an active rule blocks removal and nothing is written', () async {
    await addRule();
    final queued = (await db.select(db.outbox).get()).length;

    await expectLater(
      remover.removeAccount('a'),
      throwsA(isA<UsedByRules>().having((e) => e.rules.single.id, 'rule', 'r')),
    );
    await expectLater(remover.removeCategory('c'), throwsA(isA<UsedByRules>()));

    expect((await account('a')).deletedAt, isNull);
    expect(await db.select(db.outbox).get(), hasLength(queued));
  });

  test('a rule also blocks the account it transfers into', () async {
    await addRule(transfer: true);
    await expectLater(remover.removeAccount('b'), throwsA(isA<UsedByRules>()));
  });

  test('a paused or deleted rule does not block', () async {
    await addRule(active: false);
    expect(await remover.removeAccount('a'), Removal.deleted);
    await db.delete(db.recurringRules).go();
    await addRule(deletedAt: _t0);
    expect(await remover.removeCategory('c'), Removal.deleted);
  });
}
