import 'package:finance_tracker/data/db/app_database.dart';
import 'package:finance_tracker/data/db/enums.dart';
import 'package:finance_tracker/features/home/balance_summary.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 12, 1);

AccountBalance _account(
  String owner,
  AccountType type,
  int balance, {
  bool closed = false,
}) => (
  account: Account(
    id: '$owner-${type.name}-$balance',
    vaultId: 'v1',
    ownerMemberId: owner,
    name: type.name,
    type: type,
    openingBalanceMinor: 0,
    closed: closed,
    inBalance: true,
    inSavings: true,
    clientModifiedAt: _t0,
    updatedAt: _t0,
  ),
  balanceMinor: balance,
);

void main() {
  final all = [
    _account('me', AccountType.bank, 10000),
    _account('me', AccountType.cash, 500),
    _account('me', AccountType.creditCard, 2000),
    _account('me', AccountType.investment, 70000),
    _account('me', AccountType.bank, 999, closed: true),
    _account('them', AccountType.bank, 30000),
    _account('them', AccountType.cash, 800),
    _account('them', AccountType.creditCard, 4000),
    _account('them', AccountType.investment, 5000),
  ];
  final summary = summarize(all);

  test('a balance is bank and cash less card dues, without investments', () {
    expect(summary.balanceOf('me'), 10000 + 500 - 2000);
    expect(summary.balanceOf('them'), 30000 + 800 - 4000);
  });

  test('the joint balance is every open account, investments included', () {
    expect(
      summary.jointMinor,
      (10000 + 500 - 2000 + 70000) + (30000 + 800 - 4000 + 5000),
    );
  });

  test('accounts are split by owner, closed ones left out', () {
    expect(summary.accountsOf('me'), hasLength(4));
    expect(summary.accountsOf('them'), hasLength(4));
    expect(summary.accountsOf('nobody'), isEmpty);
  });
}
