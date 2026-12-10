import 'package:material_ui/material_ui.dart';

/// The choices for one filter, as value to label, in display order.
typedef FilterOptions<T> = Map<T, String>;

/// A filter chip that opens a sheet of choices. A null [value] means "All" and
/// shows [name].
class PickerChip<T extends Object> extends StatelessWidget {
  const PickerChip({
    super.key,
    required this.name,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String name;
  final T? value;
  final FilterOptions<T> options;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: FilterChip(
          label: Text(value == null ? name : options[value] ?? name),
          selected: value != null,
          showCheckmark: false,
          onSelected: (_) async {
            final picked = await _pick(context);
            if (picked != null) onChanged(picked.value);
          },
        ),
      );

  /// Null if dismissed; otherwise the choice, where a null value is "All".
  Future<({T? value})?> _pick(BuildContext context) =>
      showModalBottomSheet<({T? value})>(
        context: context,
        useRootNavigator: true,
        showDragHandle: true,
        builder: (ctx) {
          Widget option(T? v, String label) => ListTile(
                title: Text(label),
                trailing: v == value ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, (value: v)),
              );
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                option(null, 'All'),
                for (final e in options.entries) option(e.key, e.value),
              ],
            ),
          );
        },
      );
}
