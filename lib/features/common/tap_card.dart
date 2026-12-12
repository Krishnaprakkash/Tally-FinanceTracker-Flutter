import 'package:material_ui/material_ui.dart';

/// Wraps something tappable (usually a `ListTile`) in a card, so it looks it.
class TapCard extends StatelessWidget {
  const TapCard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    clipBehavior: Clip.antiAlias,
    child: child,
  );
}
