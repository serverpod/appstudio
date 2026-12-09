import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import 'panel_button_group.dart';

/// An icon action in the side panel. It goes in a [PanelButtonGroup]: ghost
/// on its glass, outlined where there is none.
///
/// Shared by Hot Restart, Full Restart and the logs toggle so they cannot
/// drift in size or in how they show being unavailable — they sit side by
/// side. No spinner while an action runs: the button is disabled, and the
/// stack card already says what is happening.
class PanelActionButton extends StatelessWidget {
  const PanelActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.showTooltipWhenDisabled = true,
    this.failed = false,
  });

  /// What a screen reader says; the [tooltip] is what a pointer sees.
  final String label;
  final IconData icon;

  /// Always shown, including when the button is unavailable: it is the one
  /// place that can say why.
  final String tooltip;

  /// Null disables the button.
  final VoidCallback? onPressed;

  /// Tints the icon destructive — for an action that ran and failed, as
  /// opposed to one that was never available.
  final bool failed;

  /// The chosen one of a set — the minimized panel's device and theme.
  final bool selected;

  /// Whether the tooltip still opens with [onPressed] null. Off for a button
  /// whose being unavailable needs no explaining.
  final bool showTooltipWhenDisabled;

  @override
  Widget build(BuildContext context) {
    final scheme = UnaTheme.of(context).colorScheme;
    final glyph = PhosphorIcon(
      icon,
      color: failed
          ? scheme.destructive
          : selected
          ? scheme.tint
          : null,
    );
    // The chosen one of a set, as a segmented control marks its segment.
    final style = selected
        ? UnaButtonTheme(
            backgroundColor: scheme.accent,
            hoverBackgroundColor: scheme.accent,
          )
        : null;
    final button = PanelButtonGroup.onGlass(context)
        ? UnaIconButton.ghost(
            size: UnaButtonSize.sm,
            semanticLabel: label,
            onPressed: onPressed,
            style: style,
            icon: glyph,
          )
        : UnaIconButton.outline(
            size: UnaButtonSize.sm,
            semanticLabel: label,
            onPressed: onPressed,
            style: style,
            icon: glyph,
          );
    if (onPressed == null && !showTooltipWhenDisabled) return button;
    // UnaTooltip owns its MouseRegion, so it opens over a disabled button —
    // which is when its text usually matters most.
    return UnaTooltip(builder: (context) => Text(tooltip), child: button);
  }
}
