import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';

/// What the transaction list is narrowed to. A null field means "all".
class TxnFilter {
  const TxnFilter({
    this.month,
    this.memberId,
    this.accountId,
    this.categoryId,
    this.type,
  });

  /// `yyyy-MM`.
  final String? month;

  /// Owner of the paying account, not whoever entered the transaction.
  final String? memberId;

  /// Either side of a transfer.
  final String? accountId;
  final String? categoryId;
  final TransactionType? type;

  bool get isEmpty =>
      month == null &&
      memberId == null &&
      accountId == null &&
      categoryId == null &&
      type == null;

  /// [accountOwners] maps account id to owner member id.
  List<Txn> apply(List<Txn> all, Map<String, String> accountOwners) => [
        for (final t in all)
          if ((month == null || t.occurredOn.startsWith(month!)) &&
              (memberId == null || accountOwners[t.accountId] == memberId) &&
              (accountId == null ||
                  t.accountId == accountId ||
                  t.toAccountId == accountId) &&
              (categoryId == null || t.categoryId == categoryId) &&
              (type == null || t.type == type))
            t,
      ];
}
