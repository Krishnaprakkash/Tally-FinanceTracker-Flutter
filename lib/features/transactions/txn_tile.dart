import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../categories/category_style.dart';
import '../common/tap_card.dart';

/// A transfer is neither spending nor income, so it gets an outlined icon, no
/// sign and a muted amount.
class TxnTile extends StatelessWidget {
  const TxnTile({
    super.key,
    required this.txn,
    required this.category,
    required this.account,
    required this.toAccount,
    required this.onTap,
  });

  final Txn txn;
  final Category? category;
  final String account;
  final String toAccount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isTransfer = txn.type == TransactionType.transfer;
    final note = txn.note ?? '';
    final route = '$account → $toAccount';
    final category = this.category;

    final (sign, amountColor) = switch (txn.type) {
      TransactionType.expense => ('-', colors.onSurface),
      TransactionType.income || TransactionType.refund => ('+', colors.primary),
      TransactionType.transfer => ('', colors.onSurfaceVariant),
    };
    final title = note.isNotEmpty
        ? note
        : isTransfer
        ? 'Transfer'
        : category?.name ?? '';

    return TapCard(
      child: ListTile(
        leading: isTransfer
            ? CircleAvatar(
                backgroundColor: Colors.transparent,
                foregroundColor: colors.onSurfaceVariant,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.outline),
                  ),
                  child: const SizedBox.expand(child: Icon(Icons.swap_horiz)),
                ),
              )
            : CategoryAvatar(
                icon: category?.icon ?? 'category',
                color: category?.color ?? '#757575',
              ),
        title: Row(
          children: [
            Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
            if (txn.recurringRuleId != null)
              const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Icon(Icons.repeat, size: 16, semanticLabel: 'Recurring'),
              ),
          ],
        ),
        subtitle: Text(
          [
            isTransfer ? route : account,
            if (txn.type == TransactionType.refund) 'refund',
          ].join(' · '),
        ),
        trailing: Text(
          '$sign${formatPaise(txn.amountMinor)}',
          style: theme.textTheme.titleMedium?.copyWith(color: amountColor),
        ),
        onTap: onTap,
      ),
    );
  }
}
