import 'package:material_ui/material_ui.dart';

import '../../data/db/enums.dart';
import '../common/picker_chip.dart';
import 'transaction_filter.dart';

/// A scrolling row of filter chips. Each opens a sheet of choices.
class FilterBar extends StatelessWidget {
  const FilterBar({
    super.key,
    required this.filter,
    required this.onChanged,
    required this.months,
    required this.members,
    required this.accounts,
    required this.categories,
    required this.types,
  });

  final TxnFilter filter;
  final ValueChanged<TxnFilter> onChanged;
  final FilterOptions<String> months, members, accounts, categories;
  final FilterOptions<TransactionType> types;

  @override
  Widget build(BuildContext context) {
    final f = filter;

    Widget chip<T extends Object>(
      String name,
      T? value,
      FilterOptions<T> options,
      TxnFilter Function(T? v) withValue,
    ) => PickerChip<T>(
      name: name,
      value: value,
      options: options,
      onChanged: (v) => onChanged(withValue(v)),
    );

    TxnFilter copy({
      String? Function()? month,
      String? Function()? memberId,
      String? Function()? accountId,
      String? Function()? categoryId,
      TransactionType? Function()? type,
    }) => TxnFilter(
      month: month == null ? f.month : month(),
      memberId: memberId == null ? f.memberId : memberId(),
      accountId: accountId == null ? f.accountId : accountId(),
      categoryId: categoryId == null ? f.categoryId : categoryId(),
      type: type == null ? f.type : type(),
    );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          chip('Month', f.month, months, (v) => copy(month: () => v)),
          chip('Member', f.memberId, members, (v) => copy(memberId: () => v)),
          chip(
            'Account',
            f.accountId,
            accounts,
            (v) => copy(accountId: () => v),
          ),
          chip(
            'Category',
            f.categoryId,
            categories,
            (v) => copy(categoryId: () => v),
          ),
          chip('Type', f.type, types, (v) => copy(type: () => v)),
          if (!f.isEmpty)
            TextButton(
              onPressed: () => onChanged(const TxnFilter()),
              child: const Text('Clear'),
            ),
        ],
      ),
    );
  }
}
