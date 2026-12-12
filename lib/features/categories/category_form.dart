import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ids.dart';
import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../../data/providers.dart';
import '../auth/session_provider.dart';
import '../common/remove_action.dart';
import 'category_style.dart';

/// Add a category of [kind], or edit [category]. The kind is fixed once created,
/// because its transactions depend on it.
class CategoryFormScreen extends ConsumerStatefulWidget {
  const CategoryFormScreen({super.key, this.category, required this.kind});
  final Category? category;
  final CategoryKind kind;

  @override
  ConsumerState<CategoryFormScreen> createState() => _CategoryFormState();
}

class _CategoryFormState extends ConsumerState<CategoryFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.category?.name);
  late String _icon = widget.category?.icon ?? 'category';
  late String _color = widget.category?.color ?? categoryColors.first;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final me = ref.read(sessionProvider).value;
    if (me == null) return;
    setState(() => _saving = true);
    final now = DateTime.now().toUtc();
    final base =
        widget.category ??
        Category(
          id: newId(),
          vaultId: me.vaultId,
          name: '',
          kind: widget.kind,
          icon: _icon,
          color: _color,
          closed: false,
          clientModifiedAt: now,
          updatedAt: now,
        );
    await ref
        .read(localWriterProvider)
        .saveCategory(
          base.copyWith(name: _name.text.trim(), icon: _icon, color: _color),
        );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _remove(Category category) async {
    final removed = await confirmAndRemove(
      context,
      ref,
      name: category.name,
      remove: () => ref.read(removerProvider).removeCategory(category.id),
    );
    if (removed && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.category;
    final scheme = Theme.of(context).colorScheme;
    final kind = widget.kind.wire;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          existing == null ? 'New $kind category' : 'Edit $kind category',
        ),
        actions: [
          if (existing != null)
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _remove(existing),
            ),
        ],
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextFormField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
              textCapitalization: TextCapitalization.words,
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Enter a name' : null,
            ),
            const SizedBox(height: 16),
            const Text('Colour'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in categoryColors)
                  InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => setState(() => _color = c),
                    child: CircleAvatar(
                      radius: 18,
                      backgroundColor: categoryColor(c),
                      child: c == _color
                          ? const Icon(Icons.check, color: Colors.white)
                          : null,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('Icon'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                for (final e in categoryIcons.entries)
                  IconButton(
                    style: IconButton.styleFrom(
                      backgroundColor: e.key == _icon
                          ? scheme.secondaryContainer
                          : null,
                    ),
                    icon: Icon(e.value),
                    onPressed: () => setState(() => _icon = e.key),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
