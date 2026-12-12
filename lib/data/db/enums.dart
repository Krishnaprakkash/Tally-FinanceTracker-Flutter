import 'package:drift/drift.dart';

/// An enum whose database and wire value is the Postgres enum label.
abstract interface class WireEnum {
  String get wire;
}

enum MemberRole implements WireEnum {
  admin('admin'),
  member('member');

  const MemberRole(this.wire);
  @override
  final String wire;
}

enum AccountType implements WireEnum {
  bank('bank'),
  cash('cash'),
  creditCard('credit_card'),
  investment('investment');

  const AccountType(this.wire);
  @override
  final String wire;

  /// A credit card holds an outstanding amount, not money.
  bool get isLiability => this == AccountType.creditCard;
}

enum CategoryKind implements WireEnum {
  expense('expense'),
  income('income');

  const CategoryKind(this.wire);
  @override
  final String wire;
}

enum TransactionType implements WireEnum {
  expense('expense'),
  income('income'),
  transfer('transfer'),
  refund('refund');

  const TransactionType(this.wire);
  @override
  final String wire;
}

enum RecurringFreq implements WireEnum {
  daily('daily'),
  weekly('weekly'),
  monthly('monthly'),
  yearly('yearly');

  const RecurringFreq(this.wire);
  @override
  final String wire;
}

/// Stores an enum as its Postgres label, so local rows and push payloads agree.
class WireConverter<E extends WireEnum> extends TypeConverter<E, String> {
  const WireConverter(this.values);
  final List<E> values;

  @override
  E fromSql(String fromDb) => values.firstWhere((e) => e.wire == fromDb);

  @override
  String toSql(E value) => value.wire;
}

const memberRoleConverter = WireConverter<MemberRole>(MemberRole.values);
const accountTypeConverter = WireConverter<AccountType>(AccountType.values);
const categoryKindConverter = WireConverter<CategoryKind>(CategoryKind.values);
const transactionTypeConverter = WireConverter<TransactionType>(
  TransactionType.values,
);
const recurringFreqConverter = WireConverter<RecurringFreq>(
  RecurringFreq.values,
);
