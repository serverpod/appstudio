import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

/// A labelled action in the side panel, with a spinner in the icon's place
/// while it runs.
///
/// Shared by Hot Restart and Full Restart so the two cannot drift in size or
/// in how they show being busy or unavailable — they sit side by side.
class PanelActionButton extends StatelessWidget {
  const PanelActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.busy = false,
    this.failed = false,
  });

  final String label;
  final IconData icon;

  /// Always shown, including when the button is unavailable: it is the one
  /// place that can say why.
  final String tooltip;

  /// Null disables the button.
  final VoidCallback? onPressed;

  /// Swaps the icon for a spinner. Does not disable on its own; a busy action
  /// should also pass a null [onPressed].
  final bool busy;

  /// Tints the icon destructive — for an action that ran and failed, as
  /// opposed to one that was never available.
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final scheme = UnaTheme.of(context).colorScheme;
    // UnaTooltip owns its MouseRegion, so it opens over a disabled button —
    // which is when its text matters most.
    return UnaTooltip(
      builder: (context) => Text(tooltip),
      child: UnaButton.outline(
        expands: true,
        loading: busy,
        onPressed: onPressed,
        leading: PhosphorIcon(
          icon,
          color: failed ? scheme.destructive : null,
        ),
        child: Text(label),
      ),
    );
  }
}
