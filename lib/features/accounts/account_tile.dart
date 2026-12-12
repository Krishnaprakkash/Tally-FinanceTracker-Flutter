import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/db/app_database.dart';
import '../common/tap_card.dart';
import 'account_type_ui.dart';

/// One open account with its balance.
class AccountTile extends StatelessWidget {
  const AccountTile({
    super.key,
    required this.balance,
    required this.onTap,
    this.owner = '',
  });

  final AccountBalance balance;
  final VoidCallback onTap;

  /// Shown under the name; leave empty where a heading already says it.
  final String owner;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final account = balance.account;
    final limit = account.creditLimitMinor;
    final details = [
      owner,
      if (limit != null) 'limit ${formatPaise(limit, showFraction: false)}',
    ].where((s) => s.isNotEmpty).join(' · ');
    return TapCard(
      child: ListTile(
        leading: Icon(account.type.icon),
        title: Text(account.name),
        subtitle: details.isEmpty ? null : Text(details),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(formatPaise(balance.balanceMinor), style: text.titleMedium),
            if (account.type.isLiability)
              Text('outstanding', style: text.bodySmall),
          ],
        ),
        onTap: onTap,
      ),
    );
  }
}
