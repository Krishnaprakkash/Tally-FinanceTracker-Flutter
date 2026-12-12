import 'package:material_ui/material_ui.dart';

import '../../data/db/app_database.dart';
import '../categories/category_style.dart';

// Pickers shared by the transaction and recurring forms.

/// An account dropdown. Other members' accounts carry their owner's name.
class AccountPicker extends StatelessWidget {
  const AccountPicker({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.members,
    required this.myMemberId,
    required this.onChanged,
    this.error,
  });

  final String label;
  final String? value;
  final List<Account> options;
  final Map<String, Member> members;
  final String? myMemberId;
  final ValueChanged<String?> onChanged;
  final String? error;

  String _name(Account a) {
    final owner = a.ownerMemberId == myMemberId
        ? null
        : members[a.ownerMemberId];
    return owner == null ? a.name : '${a.name} · ${owner.displayName}';
  }

  @override
  Widget build(BuildContext context) {
    final selected = options.any((a) => a.id == value) ? value : null;
    return DropdownButtonFormField<String>(
      // The value and the options can both arrive after the first build.
      key: ValueKey('$label $selected ${options.length}'),
      initialValue: selected,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        errorText: error,
        helperText: options.isEmpty
            ? 'No account to pick. Add one under More.'
            : null,
      ),
      items: [
        for (final a in options)
          DropdownMenuItem(
            value: a.id,
            child: Text(_name(a), overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: onChanged,
    );
  }
}

class CategoryChips extends StatelessWidget {
  const CategoryChips({
    super.key,
    required this.choices,
    required this.selectedId,
    required this.onSelected,
    this.showError = false,
  });

  final List<Category> choices;
  final String? selectedId;
  final ValueChanged<String> onSelected;
  final bool showError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (choices.isEmpty) const Text('No categories. Add one under More.'),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final c in choices)
              ChoiceChip(
                avatar: Icon(
                  categoryIcon(c.icon),
                  size: 18,
                  color: categoryColor(c.color),
                ),
                label: Text(c.name),
                showCheckmark: false,
                selected: c.id == selectedId,
                onSelected: (_) => onSelected(c.id),
              ),
          ],
        ),
        if (showError)
          Text(
            'Pick a category',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
      ],
    );
  }
}
