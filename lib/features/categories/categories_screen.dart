import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/db/app_database.dart';
import '../../data/db/enums.dart';
import '../../data/providers.dart';
import '../common/tap_card.dart';
import 'category_form.dart';
import 'category_style.dart';

class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories = ref.watch(categoriesProvider);
    return DefaultTabController(
      length: CategoryKind.values.length,
      child: Builder(
        builder: (context) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('Categories'),
              // Same order as CategoryKind.
              bottom: const TabBar(
                tabs: [
                  Tab(text: 'Expense'),
                  Tab(text: 'Income'),
                ],
              ),
            ),
            floatingActionButton: FloatingActionButton.extended(
              // A new category takes the kind of the tab being viewed.
              onPressed: () => _edit(
                context,
                kind:
                    CategoryKind.values[DefaultTabController.of(context).index],
              ),
              icon: const Icon(Icons.add),
              label: const Text('Category'),
            ),
            body: categories.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) =>
                  Center(child: Text('Could not read categories: $e')),
              data: (all) => TabBarView(
                children: [
                  for (final kind in CategoryKind.values)
                    _CategoryList(
                      all.where((c) => c.kind == kind).toList()..sort(
                        (a, b) => a.name.toLowerCase().compareTo(
                          b.name.toLowerCase(),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

void _edit(
  BuildContext context, {
  Category? category,
  required CategoryKind kind,
}) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => CategoryFormScreen(category: category, kind: kind),
    ),
  );
}

class _CategoryList extends ConsumerWidget {
  const _CategoryList(this.categories);
  final List<Category> categories;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (categories.isEmpty) {
      return const Center(child: Text('No categories yet.'));
    }
    final closed = categories.where((c) => c.closed).toList();
    return ListView(
      padding: const EdgeInsets.only(bottom: 88),
      children: [
        for (final c in categories.where((c) => !c.closed))
          TapCard(
            child: ListTile(
              leading: CategoryAvatar(icon: c.icon, color: c.color),
              title: Text(c.name),
              onTap: () => _edit(context, category: c, kind: c.kind),
            ),
          ),
        if (closed.isNotEmpty)
          ExpansionTile(
            title: Text('Closed (${closed.length})'),
            children: [
              for (final c in closed)
                TapCard(
                  child: ListTile(
                    leading: CategoryAvatar(icon: c.icon, color: c.color),
                    title: Text(c.name),
                    trailing: TextButton(
                      onPressed: () => ref
                          .read(localWriterProvider)
                          .saveCategory(c.copyWith(closed: false)),
                      child: const Text('Reopen'),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
