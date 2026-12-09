import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

/// A list row's icon in App Studio's own lists — the stack card, Publish to
/// Cloud, the start page's recent projects: a little over a list row's own,
/// so the rows read at a glance, and in the brand's ink. No tile behind it.
class ListRowIcon extends StatelessWidget {
  const ListRowIcon(this.icon, {super.key});

  final IconData icon;

  static const size = 22.0;

  @override
  Widget build(BuildContext context) => PhosphorIcon(
    icon,
    size: size,
    color: UnaTheme.of(context).colorScheme.tint,
  );
}
