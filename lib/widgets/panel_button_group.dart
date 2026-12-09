import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

/// `PanelActionButton`s joined into one control: a capsule of Liquid Glass
/// where the app draws Liquid Glass (macOS), and elsewhere — Windows, Linux —
/// an ordinary outlined button group.
///
/// One button on its own is a group of one, so a lone button looks like the
/// groups beside it. [axis] stacks them, for the minimized panel's column.
class PanelButtonGroup extends StatelessWidget {
  const PanelButtonGroup({
    super.key,
    required this.children,
    this.axis = Axis.horizontal,
  });

  final List<Widget> children;
  final Axis axis;

  /// Whether the buttons under [context] sit on glass, and so draw no outline
  /// of their own.
  static bool onGlass(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassScope>()?.glass ?? false;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    if (!LiquidGlass.isActive(context)) {
      return _GlassScope(
        glass: false,
        child: UnaButtonGroup(axis: axis, children: children),
      );
    }
    return _GlassScope(
      glass: true,
      // The bars' glass: the capsule a toolbar's buttons sit on.
      child: UnaGlass(
        level: UnaGlassLevel.bar,
        borderRadius: theme.radii.full,
        padding: const EdgeInsets.all(2),
        child: Flex(
          direction: axis,
          mainAxisSize: MainAxisSize.min,
          children: children,
        ),
      ),
    );
  }
}

class _GlassScope extends InheritedWidget {
  const _GlassScope({required this.glass, required super.child});

  final bool glass;

  @override
  bool updateShouldNotify(_GlassScope oldWidget) => glass != oldWidget.glass;
}
