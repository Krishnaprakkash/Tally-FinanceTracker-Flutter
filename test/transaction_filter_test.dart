import 'package:finance_tracker/data/db/app_database.dart';
import 'package:finance_tracker/data/db/enums.dart';
import 'package:finance_tracker/features/transactions/transaction_filter.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 12, 1);

Txn _txn(String id, String account, {String? to, String on = '2026-12-01'}) =>
    Txn(
      id: id,
      vaultId: 'v1',
      accountId: account,
      toAccountId: to,
      type: to == null ? TransactionType.expense : TransactionType.transfer,
      amountMinor: 100,
      categoryId: to == null ? 'c' : null,
      occurredOn: on,
      // Everything is entered by m1: the member filter must ignore this.
      createdBy: 'm1',
      clientModifiedAt: _t0,
      updatedAt: _t0,
    );

void main() {
  final all = [
    _txn('mine', 'a'),
    _txn('theirs', 'b', on: '2026-11-30'),
    _txn('transfer', 'a', to: 'b'),
  ];
  const owners = {'a': 'm1', 'b': 'm2'};
  List<String> ids(TxnFilter f) => [for (final t in f.apply(all, owners)) t.id];

  test('member means the owner of the paying account', () {
    expect(ids(const TxnFilter(memberId: 'm2')), ['theirs']);
    expect(ids(const TxnFilter(memberId: 'm1')), ['mine', 'transfer']);
  });

  test('account matches either side of a transfer', () {
    expect(ids(const TxnFilter(accountId: 'b')), ['theirs', 'transfer']);
  });

  test('filters combine', () {
    expect(ids(const TxnFilter(month: '2026-12', categoryId: 'c')), ['mine']);
    expect(
      ids(const TxnFilter(month: '2026-12', type: TransactionType.transfer)),
      ['transfer'],
    );
  });
}
