import 'dart:convert';

import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:finance_tracker/data/db/app_database.dart';
import 'package:finance_tracker/data/db/enums.dart';
import 'package:finance_tracker/data/local_writer.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 12, 1, 10);

void main() {
  late AppDatabase db;
  late LocalWriter writer;
  var clock = _t0;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    clock = _t0;
    writer = LocalWriter(db, now: () => clock);
  });
  tearDown(() => db.close());

  Account account(String id, AccountType type, {int opening = 0}) => Account(
    id: id,
    vaultId: 'v1',
    ownerMemberId: 'm1',
    name: id,
    type: type,
    openingBalanceMinor: opening,
    closed: false,
    inBalance: true,
    inSavings: true,
    clientModifiedAt: DateTime.utc(2000),
    updatedAt: _t0,
  );

  Category category(String id, CategoryKind kind) => Category(
    id: id,
    vaultId: 'v1',
    name: id,
    kind: kind,
    icon: 'restaurant',
    color: '#112233',
    closed: false,
    clientModifiedAt: DateTime.utc(2000),
    updatedAt: _t0,
  );

  Txn txn(
    String id,
    TransactionType type,
    int amount, {
    required String account,
    String? to,
    String? category,
  }) => Txn(
    id: id,
    vaultId: 'v1',
    accountId: account,
    toAccountId: to,
    type: type,
    amountMinor: amount,
    categoryId: category,
    occurredOn: '2026-12-01',
    createdBy: 'm1',
    clientModifiedAt: DateTime.utc(2000),
    updatedAt: _t0,
  );

  Future<int> balanceOf(String id) async {
    final all = await db.accountBalances();
    return all.firstWhere((b) => b.account.id == id).balanceMinor;
  }

  group('write path', () {
    test('writes the row and one outbox entry with the wire payload', () async {
      clock = DateTime.utc(2026, 12, 2, 8, 30);
      await writer.saveAccount(
        account('a1', AccountType.creditCard, opening: 500),
      );

      final rows = await db.select(db.accounts).get();
      expect(rows, hasLength(1));
      expect(rows.single.clientModifiedAt, clock);

      final outbox = await db.select(db.outbox).get();
      expect(outbox, hasLength(1));
      expect(outbox.single.targetTable, 'accounts');
      expect(outbox.single.rowId, 'a1');
      expect(outbox.single.attempts, 0);

      final payload = jsonDecode(outbox.single.payload) as Map<String, dynamic>;
      expect(payload['type'], 'credit_card');
      expect(payload['opening_balance_minor'], 500);
      expect(payload['owner_member_id'], 'm1');
      expect(payload['client_modified_at'], '2026-12-02T08:30:00.000Z');
      expect(payload['deleted_at'], isNull);
      expect(payload.containsKey('updated_at'), isFalse);
      expect(payload.containsKey('category_kind'), isFalse);
    });

    test('an account can have a negative opening balance', () async {
      await writer.saveAccount(account('a1', AccountType.bank, opening: -2500));
      expect(await balanceOf('a1'), -2500);
    });

    test('outbox is FIFO and every edit is queued', () async {
      await writer.saveAccount(account('a1', AccountType.bank));
      await writer.saveCategory(category('c1', CategoryKind.expense));
      await writer.saveTransaction(
        txn('t1', TransactionType.expense, 100, account: 'a1', category: 'c1'),
      );
      clock = clock.add(const Duration(minutes: 1));
      await writer.saveTransaction(
        txn('t1', TransactionType.expense, 150, account: 'a1', category: 'c1'),
      );

      final outbox = await (db.select(
        db.outbox,
      )..orderBy([(o) => OrderingTerm.asc(o.id)])).get();
      expect(outbox.map((o) => o.targetTable), [
        'accounts',
        'categories',
        'transactions',
        'transactions',
      ]);
      expect(jsonDecode(outbox.last.payload)['amount_minor'], 150);
      expect(await db.select(db.transactions).get(), hasLength(1));
    });

    test('a failed outbox insert rolls back the row', () async {
      // amount 0 violates the local CHECK, so nothing may be left behind.
      await expectLater(
        writer.saveTransaction(
          txn('t1', TransactionType.expense, 0, account: 'a1', category: 'c1'),
        ),
        throwsA(anything),
      );
      expect(await db.select(db.transactions).get(), isEmpty);
      expect(await db.select(db.outbox).get(), isEmpty);
    });
  });

  group('soft delete', () {
    test('hides the row from reads and queues the deletion', () async {
      await writer.saveAccount(account('a1', AccountType.bank));
      await writer.saveCategory(category('c1', CategoryKind.expense));
      await writer.saveTransaction(
        txn('t1', TransactionType.expense, 100, account: 'a1', category: 'c1'),
      );
      clock = clock.add(const Duration(hours: 1));
      await writer.deleteTransaction('t1');

      expect(await db.watchTransactions().first, isEmpty);
      // The row is kept, marked deleted.
      final raw = await db.select(db.transactions).getSingle();
      expect(raw.deletedAt, clock);

      final last = (await db.select(db.outbox).get()).last;
      final payload = jsonDecode(last.payload) as Map<String, dynamic>;
      expect(last.rowId, 't1');
      expect(payload['deleted_at'], '2026-12-01T11:00:00.000Z');
      expect(payload['client_modified_at'], '2026-12-01T11:00:00.000Z');
    });

    test('deleted accounts and categories drop out of reads', () async {
      await writer.saveAccount(account('a1', AccountType.bank));
      await writer.saveCategory(category('c1', CategoryKind.expense));
      await writer.deleteAccount('a1');
      await writer.deleteCategory('c1');
      expect(await db.watchAccounts().first, isEmpty);
      expect(await db.watchCategories().first, isEmpty);
      expect(await db.accountBalances(), isEmpty);
    });
  });

  group('balances', () {
    setUp(() async {
      await writer.saveCategory(category('food', CategoryKind.expense));
      await writer.saveCategory(category('pay', CategoryKind.income));
    });

    test('bank: opening + income + refund - expense', () async {
      await writer.saveAccount(
        account('bank', AccountType.bank, opening: 100000),
      );
      await writer.saveTransaction(
        txn(
          't1',
          TransactionType.expense,
          30000,
          account: 'bank',
          category: 'food',
        ),
      );
      await writer.saveTransaction(
        txn(
          't2',
          TransactionType.income,
          500000,
          account: 'bank',
          category: 'pay',
        ),
      );
      await writer.saveTransaction(
        txn(
          't3',
          TransactionType.refund,
          5000,
          account: 'bank',
          category: 'food',
        ),
      );
      expect(await balanceOf('bank'), 100000 - 30000 + 500000 + 5000);
    });

    test('cash is an asset like a bank account', () async {
      await writer.saveAccount(
        account('cash', AccountType.cash, opening: 2000),
      );
      await writer.saveTransaction(
        txn(
          't1',
          TransactionType.expense,
          500,
          account: 'cash',
          category: 'food',
        ),
      );
      expect(await balanceOf('cash'), 1500);
    });

    test('transfer moves money on both sides', () async {
      await writer.saveAccount(
        account('bank', AccountType.bank, opening: 100000),
      );
      await writer.saveAccount(account('cash', AccountType.cash));
      await writer.saveTransaction(
        txn('t1', TransactionType.transfer, 20000, account: 'bank', to: 'cash'),
      );
      expect(await balanceOf('bank'), 80000);
      expect(await balanceOf('cash'), 20000);
    });

    test('credit card is a liability: spend raises it, refund and bill payment lower it', () async {
      await writer.saveAccount(
        account('bank', AccountType.bank, opening: 1000000),
      );
      await writer.saveAccount(
        account('card', AccountType.creditCard, opening: 10000),
      );
      await writer.saveTransaction(
        txn(
          't1',
          TransactionType.expense,
          50000,
          account: 'card',
          category: 'food',
        ),
      );
      expect(await balanceOf('card'), 60000);

      await writer.saveTransaction(
        txn(
          't2',
          TransactionType.refund,
          8000,
          account: 'card',
          category: 'food',
        ),
      );
      expect(await balanceOf('card'), 52000);

      // Paying the bill is a transfer from the bank to the card.
      await writer.saveTransaction(
        txn('t3', TransactionType.transfer, 40000, account: 'bank', to: 'card'),
      );
      expect(await balanceOf('card'), 12000);
      expect(await balanceOf('bank'), 960000);
    });

    test('investment holds contributions only', () async {
      await writer.saveAccount(
        account('bank', AccountType.bank, opening: 100000),
      );
      await writer.saveAccount(
        account('sip', AccountType.investment, opening: 5000),
      );
      await writer.saveTransaction(
        txn('t1', TransactionType.transfer, 10000, account: 'bank', to: 'sip'),
      );
      expect(await balanceOf('sip'), 15000);
      expect(await balanceOf('bank'), 90000);
    });

    test('soft-deleted transactions do not count', () async {
      await writer.saveAccount(
        account('bank', AccountType.bank, opening: 1000),
      );
      await writer.saveTransaction(
        txn(
          't1',
          TransactionType.expense,
          400,
          account: 'bank',
          category: 'food',
        ),
      );
      expect(await balanceOf('bank'), 600);
      await writer.deleteTransaction('t1');
      expect(await balanceOf('bank'), 1000);
    });

    test('the balance stream updates when a transaction is written', () async {
      await writer.saveAccount(
        account('bank', AccountType.bank, opening: 1000),
      );
      final expectation = expectLater(
        db.watchAccountBalances().map((l) => l.single.balanceMinor),
        emitsInOrder([1000, 700]),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await writer.saveTransaction(
        txn(
          't1',
          TransactionType.expense,
          300,
          account: 'bank',
          category: 'food',
        ),
      );
      await expectation;
    });
  });
}
