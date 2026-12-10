import 'package:finance_tracker/data/db/app_database.dart';
import 'package:finance_tracker/data/db/enums.dart';
import 'package:finance_tracker/features/transactions/transaction_draft.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 12, 1);

Category _category(CategoryKind kind) => Category(
      id: kind.wire,
      vaultId: 'v1',
      name: kind.wire,
      kind: kind,
      icon: 'category',
      color: '#112233',
      closed: false,
      clientModifiedAt: _t0,
      updatedAt: _t0,
    );

final _expense = _category(CategoryKind.expense);
final _income = _category(CategoryKind.income);

TxnDraft _draft(
  TransactionType type, {
  int? amount = 100,
  String? account = 'a',
  String? to,
  Category? category,
  String note = '',
}) =>
    TxnDraft(
      type: type,
      amountMinor: amount,
      accountId: account,
      toAccountId: to,
      category: category,
      occurredOn: '2026-12-10',
      note: note,
    );

void main() {
  test('each type takes only its own kind of category', () {
    for (final (type, right, wrong) in [
      (TransactionType.expense, _expense, _income),
      (TransactionType.refund, _expense, _income),
      (TransactionType.income, _income, _expense),
    ]) {
      expect(_draft(type, category: right).validate(), isEmpty);
      expect(_draft(type, category: wrong).validate(), {TxnError.category});
      expect(_draft(type).validate(), {TxnError.category});
    }
  });

  test('a transfer needs a different target account and no category', () {
    expect(_draft(TransactionType.transfer, to: 'b').validate(), isEmpty);
    expect(_draft(TransactionType.transfer).validate(), {TxnError.toAccount});
    expect(_draft(TransactionType.transfer, to: 'a').validate(),
        {TxnError.sameAccount});
  });

  test('amount must be positive and an account picked', () {
    for (final amount in [null, 0, -1]) {
      expect(
          _draft(TransactionType.expense, category: _expense, amount: amount)
              .validate(),
          {TxnError.amount});
    }
    expect(
        _draft(TransactionType.expense, category: _expense, account: null)
            .validate(),
        {TxnError.account});
  });

  test('applying drops fields left over from another type', () {
    final base = Txn(
      id: 't',
      vaultId: 'v1',
      accountId: 'a',
      type: TransactionType.expense,
      amountMinor: 1,
      categoryId: 'expense',
      note: 'old',
      occurredOn: '2026-12-01',
      createdBy: 'm1',
      recurringRuleId: 'r',
      occurrenceDate: '2026-12-01',
      clientModifiedAt: _t0,
      updatedAt: _t0,
    );

    final transfer =
        _draft(TransactionType.transfer, to: 'b', category: _expense)
            .applyTo(base);
    expect(transfer.toAccountId, 'b');
    expect(transfer.categoryId, isNull);
    expect(transfer.note, isNull);
    // The link to the rule survives an edit.
    expect(transfer.recurringRuleId, 'r');
    expect(transfer.occurrenceDate, '2026-12-01');

    final expense =
        _draft(TransactionType.expense, to: 'b', category: _expense, note: ' x ')
            .applyTo(transfer);
    expect(expense.toAccountId, isNull);
    expect(expense.categoryId, 'expense');
    expect(expense.note, 'x');
  });
}
