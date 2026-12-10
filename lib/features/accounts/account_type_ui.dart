import 'package:material_ui/material_ui.dart';

import '../../data/db/enums.dart';

extension AccountTypeUi on AccountType {
  String get label => switch (this) {
        AccountType.bank => 'Bank',
        AccountType.cash => 'Cash',
        AccountType.creditCard => 'Credit card',
        AccountType.investment => 'Investment',
      };

  IconData get icon => switch (this) {
        AccountType.bank => Icons.account_balance_outlined,
        AccountType.cash => Icons.payments_outlined,
        AccountType.creditCard => Icons.credit_card,
        AccountType.investment => Icons.trending_up,
      };
}
