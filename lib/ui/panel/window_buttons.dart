import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../../platform/app_window.dart';

/// The window's own buttons, drawn by the app because the floating window has
/// no title bar: close and minimize. Zoom is shown, greyed — a floating
/// window is exactly its contents' size.
///
/// On macOS they are the traffic lights at the start of the panel's title
/// row; elsewhere, minimize and close at its end. [leading] says which slot
/// is asking, so each platform's buttons land on its own side.
class WindowButtons extends StatelessWidget {
  const WindowButtons({
    super.key,
    required this.onPressed,
    required this.leading,
  });

  final ValueChanged<WindowButton> onPressed;
  final bool leading;

  static bool get _apple => defaultTargetPlatform == TargetPlatform.macOS;

  @override
  Widget build(BuildContext context) {
    if (leading != _apple) return const SizedBox.shrink();
    if (_apple) return _TrafficLights(onPressed: onPressed);
    return UnaRow(
      gap: GapSize.xs,
      children: [
        UnaIconButton.ghost(
          icon: const PhosphorIcon(PhosphorIconsRegular.minus),
          semanticLabel: 'Minimize',
          tooltip: 'Minimize',
          onPressed: () => onPressed(WindowButton.minimize),
        ),
        UnaIconButton.ghost(
          icon: const PhosphorIcon(PhosphorIconsRegular.x),
          semanticLabel: 'Close',
          tooltip: 'Close',
          onPressed: () => onPressed(WindowButton.close),
        ),
      ],
    );
  }
}

/// macOS's close, minimize and zoom, drawn as AppKit draws them: 12-point
/// discs 8 points apart, their glyphs showing while the pointer is over any
/// of them. Platform chrome, so the colours are AppKit's rather than the
/// theme's.
class _TrafficLights extends StatefulWidget {
  const _TrafficLights({required this.onPressed});

  final ValueChanged<WindowButton> onPressed;

  @override
  State<_TrafficLights> createState() => _TrafficLightsState();
}

class _TrafficLightsState extends State<_TrafficLights> {
  bool _hovered = false;

  static const _close = Color(0xFFFF5F57);
  static const _minimize = Color(0xFFFEBC2E);
  static const _glyph = Color(0x99000000);

  @override
  Widget build(BuildContext context) {
    final scheme = UnaTheme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _light(
            color: _close,
            glyph: PhosphorIconsBold.x,
            label: 'Close',
            onTap: () => widget.onPressed(WindowButton.close),
          ),
          const SizedBox(width: 8),
          _light(
            color: _minimize,
            glyph: PhosphorIconsBold.minus,
            label: 'Minimize',
            onTap: () => widget.onPressed(WindowButton.minimize),
          ),
          const SizedBox(width: 8),
          // Zoom does nothing here: the window is exactly its contents.
          _light(color: scheme.border, label: 'Zoom'),
        ],
      ),
    );
  }

  Widget _light({
    required Color color,
    required String label,
    IconData? glyph,
    VoidCallback? onTap,
  }) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0x1F000000), width: 0.5),
          ),
          child: SizedBox.square(
            dimension: 12,
            child: _hovered && glyph != null
                ? Icon(glyph, size: 8, color: _glyph)
                : null,
          ),
        ),
      ),
    );
  }
}
