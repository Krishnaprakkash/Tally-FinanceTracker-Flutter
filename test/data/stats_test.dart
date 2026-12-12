import 'package:drift/native.dart';
import 'package:finance_tracker/core/vault_time.dart';
import 'package:finance_tracker/data/db/app_database.dart';
import 'package:finance_tracker/data/db/enums.dart';
import 'package:finance_tracker/data/local_writer.dart';
import 'package:finance_tracker/data/stats.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 12, 1);
const _months = ['2026-11', '2026-12'];

void main() {
  late AppDatabase db;
  late LocalWriter writer;
  var nextId = 0;

  /// [category] defaults to `food`, or `salary` for income; transfers have
  /// none and go to `savings`.
  Future<String> add(
    TransactionType type,
    int amount,
    String date, {
    String account = 'asha-bank',
    String? category,
  }) async {
    final id = 't${nextId++}';
    final transfer = type == TransactionType.transfer;
    await writer.saveTransaction(
      Txn(
        id: id,
        vaultId: 'v1',
        accountId: account,
        toAccountId: transfer ? 'savings' : null,
        type: type,
        amountMinor: amount,
        categoryId: transfer
            ? null
            : category ?? (type == TransactionType.income ? 'salary' : 'food'),
        occurredOn: date,
        createdBy: 'asha',
        clientModifiedAt: _t0,
        updatedAt: _t0,
      ),
    );
    return id;
  }

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    writer = LocalWriter(db);
    for (final (id, owner, type) in [
      ('asha-bank', 'asha', AccountType.bank),
      ('savings', 'asha', AccountType.investment),
      ('ravi-card', 'ravi', AccountType.creditCard),
    ]) {
      await writer.saveAccount(
        Account(
          id: id,
          vaultId: 'v1',
          ownerMemberId: owner,
          name: id,
          type: type,
          openingBalanceMinor: 0,
          closed: false,
          inBalance: true,
          inSavings: true,
          clientModifiedAt: _t0,
          updatedAt: _t0,
        ),
      );
    }
  });
  tearDown(() => db.close());

  test(
    'transfers and deleted rows are left out; refunds net off spending',
    () async {
      await add(TransactionType.income, 100000, '2026-12-01');
      await add(TransactionType.expense, 5000, '2026-12-02');
      await add(TransactionType.refund, 1200, '2026-12-03');
      await add(
        TransactionType.expense,
        7000,
        '2026-12-04',
        account: 'ravi-card',
        category: 'travel',
      );
      await add(TransactionType.transfer, 40000, '2026-12-05');
      await writer.deleteTransaction(
        await add(TransactionType.expense, 999, '2026-12-06'),
      );
      await writer.deleteTransaction(
        await add(TransactionType.income, 999, '2026-12-06'),
      );

      expect(await db.watchMonthTotals(['2026-12']).first, [
        (month: '2026-12', incomeMinor: 100000, spendingMinor: 10800),
      ]);
      expect(await db.watchCategorySpending(['2026-12']).first, [
        (categoryId: 'travel', spendingMinor: 7000),
        (categoryId: 'food', spendingMinor: 3800),
      ]);
      expect(await db.watchMemberSpending(['2026-12']).first, [
        (memberId: 'ravi', spendingMinor: 7000),
        (memberId: 'asha', spendingMinor: 3800),
      ]);
    },
  );

  test('month edges, empty months, and a refund after its expense', () async {
    await add(TransactionType.expense, 1, '2026-10-31');
    await add(TransactionType.expense, 300, '2026-11-01');
    await add(TransactionType.expense, 500, '2026-11-30');
    await add(TransactionType.refund, 200, '2027-01-01');
    await add(TransactionType.expense, 1, '2027-02-01');

    const months = ['2026-11', '2026-12', '2027-01'];
    expect(await db.watchMonthTotals(months).first, [
      (month: '2026-11', incomeMinor: 0, spendingMinor: 800),
      (month: '2026-12', incomeMinor: 0, spendingMinor: 0),
      (month: '2027-01', incomeMinor: 0, spendingMinor: -200),
    ]);
    expect(await db.watchCategorySpending(months).first, [
      (categoryId: 'food', spendingMinor: 600),
    ]);
    expect(await db.watchCategorySpending(['2027-01']).first, [
      (categoryId: 'food', spendingMinor: -200),
    ]);
    expect(await db.watchCategorySpending(['2026-12']).first, isEmpty);
  });

  test('member and account filters go by the paying account', () async {
    await add(TransactionType.expense, 100, '2026-12-01');
    await add(TransactionType.expense, 20, '2026-12-01', account: 'savings');
    // Entered by asha, paid from ravi's card.
    await add(TransactionType.expense, 3, '2026-11-01', account: 'ravi-card');

    Future<int> spent({String? memberId, String? accountId}) async =>
        (await db
                .watchMonthTotals(
                  _months,
                  memberId: memberId,
                  accountId: accountId,
                )
                .first)
            .fold<int>(0, (sum, m) => sum + m.spendingMinor);

    expect(await spent(), 123);
    expect(await spent(memberId: 'asha'), 120);
    expect(await spent(memberId: 'ravi'), 3);
    expect(await spent(accountId: 'savings'), 20);
    expect(await spent(memberId: 'ravi', accountId: 'savings'), 0);
    expect(await db.watchCategorySpending(_months, memberId: 'ravi').first, [
      (categoryId: 'food', spendingMinor: 3),
    ]);
    expect(
      await db.watchMemberSpending(_months, accountId: 'asha-bank').first,
      [(memberId: 'asha', spendingMinor: 100)],
    );
  });

  test('periods follow the vault\'s today, across a year end', () {
    // 20:00 UTC on 31 Dec is already January in India.
    final now = DateTime.utc(2026, 12, 31, 20);
    expect(monthsEnding(vaultToday('Asia/Kolkata', now: now), 1), ['2027-01']);
    expect(monthsEnding(vaultToday('Etc/UTC', now: now), 1), ['2026-12']);
    expect(monthsEnding(vaultToday('Asia/Kolkata', now: now), 6), [
      '2026-08',
      '2026-09',
      '2026-10',
      '2026-11',
      '2026-12',
      '2027-01',
    ]);
  });
}
