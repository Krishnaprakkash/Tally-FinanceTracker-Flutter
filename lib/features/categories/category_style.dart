import 'package:material_ui/material_ui.dart';

/// Category icons are stored as Material icon names (the server seeds them).
const categoryIcons = <String, IconData>{
  'restaurant': Icons.restaurant,
  'shopping_basket': Icons.shopping_basket,
  'checkroom': Icons.checkroom,
  'directions_car': Icons.directions_car,
  'receipt_long': Icons.receipt_long,
  'home': Icons.home,
  'medical_services': Icons.medical_services,
  'school': Icons.school,
  'movie': Icons.movie,
  'shopping_bag': Icons.shopping_bag,
  'flight': Icons.flight,
  'redeem': Icons.redeem,
  'account_balance': Icons.account_balance,
  'shield': Icons.shield,
  'spa': Icons.spa,
  'category': Icons.category,
  'payments': Icons.payments,
  'storefront': Icons.storefront,
  'savings': Icons.savings,
  'attach_money': Icons.attach_money,
  // Extra choices.
  'local_cafe': Icons.local_cafe,
  'phone_android': Icons.phone_android,
  'bolt': Icons.bolt,
  'water_drop': Icons.water_drop,
  'pets': Icons.pets,
  'child_care': Icons.child_care,
  'fitness_center': Icons.fitness_center,
  'sports_esports': Icons.sports_esports,
  'build': Icons.build,
  'work': Icons.work,
};

IconData categoryIcon(String name) => categoryIcons[name] ?? Icons.category;

const categoryColors = <String>[
  '#E4572E', '#D7263D', '#C2185B', '#AD1457', '#EC6F9E', '#8E5AA8', //
  '#3F51B5', '#1565C0', '#2D7DD2', '#0097A7', '#00897B', '#2E7D32',
  '#4C9F38', '#7CB342', '#F9A825', '#F2A900', '#8C6D46', '#5D4037',
  '#546E7A', '#607D8B', '#757575',
];

/// `#RRGGBB` to a colour.
Color categoryColor(String hex) => Color(0xFF000000 |
    (int.tryParse(hex.replaceFirst('#', ''), radix: 16) ?? 0x757575));

class CategoryAvatar extends StatelessWidget {
  const CategoryAvatar({super.key, required this.icon, required this.color});
  final String icon;
  final String color;

  @override
  Widget build(BuildContext context) => CircleAvatar(
        backgroundColor: categoryColor(color),
        foregroundColor: Colors.white,
        child: Icon(categoryIcon(icon), size: 20),
      );
}
