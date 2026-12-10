import 'package:drift/drift.dart' show Value;

import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';

extension TransactionTypeUi on TransactionType {
  String get label => switch (this) {
        TransactionType.expense => 'Expense',
        TransactionType.income => 'Income',
        TransactionType.transfer => 'Transfer',
        TransactionType.refund => 'Refund',
      };

  /// The kind of category this type takes. A refund takes an expense category;
  /// a transfer takes none.
  CategoryKind? get categoryKind => switch (this) {
        TransactionType.expense || TransactionType.refund => CategoryKind.expense,
        TransactionType.income => CategoryKind.income,
        TransactionType.transfer => null,
      };
}

enum TxnError { amount, account, toAccount, sameAccount, category }

/// What the form holds. Fields that don't apply to [type] may still be set (the
/// user switched type) and are dropped by [applyTo].
class TxnDraft {
  const TxnDraft({
    required this.type,
    required this.amountMinor,
    required this.accountId,
    required this.toAccountId,
    required this.category,
    required this.occurredOn,
    this.note = '',
  });

  final TransactionType type;
  final int? amountMinor;
  final String? accountId;
  final String? toAccountId;
  final Category? category;
  final String occurredOn;
  final String note;

  /// Mirrors the server CHECKs and the category-kind foreign key, so a saved
  /// row is never refused on push.
  Set<TxnError> validate() {
    final kind = type.categoryKind;
    return {
      if ((amountMinor ?? 0) <= 0) TxnError.amount,
      if (accountId == null) TxnError.account,
      if (kind == null && toAccountId == null) TxnError.toAccount,
      if (kind == null && toAccountId != null && toAccountId == accountId)
        TxnError.sameAccount,
      if (kind != null && category?.kind != kind) TxnError.category,
    };
  }

  /// [base] with this draft's fields. Only call when [validate] is empty. Audit
  /// and recurring fields are left as they were.
  Txn applyTo(Txn base) {
    assert(validate().isEmpty);
    final isTransfer = type == TransactionType.transfer;
    final trimmed = note.trim();
    return base.copyWith(
      type: type,
      amountMinor: amountMinor,
      accountId: accountId,
      toAccountId: Value(isTransfer ? toAccountId : null),
      categoryId: Value(isTransfer ? null : category!.id),
      occurredOn: occurredOn,
      note: Value(trimmed.isEmpty ? null : trimmed),
    );
  }
}
