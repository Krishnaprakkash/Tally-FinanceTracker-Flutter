import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';

/// What the Home screen shows about balances. Closed accounts are left out.
class BalanceSummary {
  const BalanceSummary({required this.byOwner, required this.all});

  /// Open accounts by owner member id.
  final Map<String, List<AccountBalance>> byOwner;

  /// Every open account, from every member.
  final List<AccountBalance> all;

  /// The family's total: every account including investments, less card dues.
  int get jointMinor => all.fold(0, (sum, b) => sum + signedMinor(b));

  List<AccountBalance> accountsOf(String memberId) =>
      byOwner[memberId] ?? const [];

  /// Money [memberId] can spend: bank and cash, less card dues. No investments.
  int balanceOf(String memberId) => accountsOf(memberId)
      .where((b) => b.account.type != AccountType.investment)
      .fold(0, (sum, b) => sum + signedMinor(b));
}

/// A card's balance is the amount owed, so it counts against the rest.
int signedMinor(AccountBalance b) =>
    b.account.type.isLiability ? -b.balanceMinor : b.balanceMinor;

BalanceSummary summarize(List<AccountBalance> balances) {
  final byOwner = <String, List<AccountBalance>>{};
  final all = <AccountBalance>[];
  for (final b in balances) {
    if (b.account.closed) continue;
    byOwner.putIfAbsent(b.account.ownerMemberId, () => []).add(b);
    all.add(b);
  }
  return BalanceSummary(byOwner: byOwner, all: all);
}
