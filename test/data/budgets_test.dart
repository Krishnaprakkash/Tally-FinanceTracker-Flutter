import 'package:drift/native.dart';
import 'package:finance_tracker/data/budgets.dart';
import 'package:finance_tracker/data/db/app_database.dart';
import 'package:finance_tracker/data/db/enums.dart';
import 'package:finance_tracker/data/local_writer.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 12, 1);

void main() {
  late AppDatabase db;
  late LocalWriter writer;
  late List<(String, int)> alerts;
  late DateTime now;
  var canNotify = true;
  var nextId = 0;

  BudgetAlerter alerter() => BudgetAlerter(db, (a) async {
    if (canNotify) alerts.add((a.month, a.threshold));
    return canNotify;
  }, now: () => now);

  Future<String> spend(
    int amount,
    String date, {
    TransactionType type = TransactionType.expense,
  }) async {
    final id = 't${nextId++}';
    await writer.saveTransaction(
      Txn(
        id: id,
        vaultId: 'v1',
        accountId: 'bank',
        type: type,
        amountMinor: amount,
        categoryId: 'food',
        occurredOn: date,
        createdBy: 'asha',
        clientModifiedAt: _t0,
        updatedAt: _t0,
      ),
    );
    return id;
  }

  final food = Category(
    id: 'food',
    vaultId: 'v1',
    name: 'Food',
    kind: CategoryKind.expense,
    icon: 'restaurant',
    color: '#000000',
    closed: false,
    clientModifiedAt: _t0,
    updatedAt: _t0,
  );

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    writer = LocalWriter(db);
    alerts = [];
    now = DateTime.utc(2026, 12, 10);
    canNotify = true;
    await writer.saveCategory(food);
    await writer.saveBudget(
      Budget(
        id: budgetId('v1', 'food'),
        vaultId: 'v1',
        categoryId: 'food',
        monthlyLimitMinor: 10000,
        clientModifiedAt: _t0,
        updatedAt: _t0,
      ),
    );
  });
  tearDown(() => db.close());

  Future<int> spent(String month) async =>
      (await db.budgetProgress(month).get()).single.spentMinor;

  test('spending is this month\'s expenses minus refunds', () async {
    await spend(5000, '2026-12-01');
    await spend(1500, '2026-12-31', type: TransactionType.refund);
    await spend(9000, '2026-11-30');
    await writer.deleteTransaction(await spend(700, '2026-12-02'));

    expect(await spent('2026-12'), 3500);
    expect(await spent('2026-11'), 9000);
    expect(await spent('2027-01'), 0);
  });

  test('budgets of closed or deleted categories are ignored', () async {
    await spend(20000, '2026-12-01');
    await writer.saveCategory(food.copyWith(closed: true));
    expect(await db.budgetProgress('2026-12').get(), isEmpty);
    await writer.deleteCategory('food');
    expect(await db.budgetProgress('2026-12').get(), isEmpty);
    await alerter().check();
    expect(alerts, isEmpty);
  });

  test('each threshold alerts once a month', () async {
    await spend(7999, '2026-12-01');
    await alerter().check();
    expect(alerts, isEmpty);

    await spend(1, '2026-12-02');
    await alerter().check();
    await alerter().check();
    expect(alerts, [('2026-12', 80)]);

    final over = await spend(2000, '2026-12-03');
    await alerter().check();
    expect(alerts, [('2026-12', 80), ('2026-12', 100)]);

    // Dropping back under and crossing again says nothing new.
    await writer.deleteTransaction(over);
    await alerter().check();
    await spend(5000, '2026-12-04');
    await alerter().check();
    expect(alerts, hasLength(2));

    now = DateTime.utc(2027, 1, 5);
    await spend(8000, '2027-01-02');
    await alerter().check();
    expect(alerts.last, ('2027-01', 80));
  });

  test('crossing both at once sends only the 100% alert', () async {
    await spend(12000, '2026-12-01');
    final one = alerter();
    await Future.wait([one.check(), one.check()]);
    expect(alerts, [('2026-12', 100)]);
  });

  test('an alert that could not be shown is tried again', () async {
    await spend(8000, '2026-12-01');
    canNotify = false;
    await alerter().check();
    canNotify = true;
    await alerter().check();
    expect(alerts, [('2026-12', 80)]);
  });

  test('the month is the vault\'s, not UTC\'s', () async {
    // 20:00 UTC on 31 Dec is already January in India.
    now = DateTime.utc(2026, 12, 31, 20);
    await spend(8000, '2027-01-01');
    await alerter().check();
    expect(alerts, [('2027-01', 80)]);
  });

  test('a category always gets the same budget id', () {
    expect(budgetId('v1', 'food'), budgetId('v1', 'food'));
    expect(budgetId('v1', 'food'), isNot(budgetId('v1', 'travel')));
  });
}
