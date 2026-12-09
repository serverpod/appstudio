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

  /// Whether this platform's window buttons start the title row (macOS's
  /// traffic lights) rather than end it.
  static bool get leadingOnThisPlatform => _apple;

  @override
  Widget build(BuildContext context) {
    if (leading != _apple) return const SizedBox.shrink();
    if (_apple) return _TrafficLights(onPressed: onPressed);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: UnaTheme.of(context).layoutTheme.gap(GapSize.xs),
      children: [
        UnaIconButton.ghost(
          size: UnaButtonSize.sm,
          icon: const PhosphorIcon(PhosphorIconsRegular.minus),
          // No tooltips: like the window buttons of any other window, the
          // glyphs say what they do.
          semanticLabel: 'Minimize',
          onPressed: () => onPressed(WindowButton.minimize),
        ),
        UnaIconButton.ghost(
          size: UnaButtonSize.sm,
          icon: const PhosphorIcon(PhosphorIconsRegular.x),
          semanticLabel: 'Close',
          onPressed: () => onPressed(WindowButton.close),
        ),
      ],
    );
  }
}

/// macOS's close, minimize and zoom, drawn as AppKit draws them: 14-point
/// discs 9 points apart, each with a rim a shade darker than its fill, their
/// glyphs showing while the pointer is over any of them, and a shade darker
/// while held down. Platform chrome, so
/// the colours are AppKit's rather than the theme's. Zoom is greyed out: the
/// floating window is exactly its contents' size.
class _TrafficLights extends StatefulWidget {
  const _TrafficLights({required this.onPressed});

  final ValueChanged<WindowButton> onPressed;

  @override
  State<_TrafficLights> createState() => _TrafficLightsState();
}

class _TrafficLightsState extends State<_TrafficLights> {
  bool _hovered = false;

  static const _size = 14.0;
  static const _gap = 9.0;

  static const _close = _LightColors(
    fill: Color(0xFFFF5F57),
    rim: Color(0xFFE0443E),
    glyph: Color(0xFF8C1A10),
  );
  static const _minimize = _LightColors(
    fill: Color(0xFFFEBC2E),
    rim: Color(0xFFDEA123),
    glyph: Color(0xFF985712),
  );
  static const _disabledLight = _LightColors(
    fill: Color(0xFFDDDDDD),
    rim: Color(0xFFC8C8C8),
    glyph: Color(0x00000000),
  );
  static const _disabledDark = _LightColors(
    fill: Color(0xFF4A4A4C),
    rim: Color(0xFF5A5A5C),
    glyph: Color(0x00000000),
  );

  @override
  Widget build(BuildContext context) {
    final dark = UnaTheme.of(context).brightness == Brightness.dark;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: _gap,
        children: [
          _light(
            colors: _close,
            glyph: _Glyph.close,
            label: 'Close',
            onTap: () => widget.onPressed(WindowButton.close),
          ),
          _light(
            colors: _minimize,
            glyph: _Glyph.minimize,
            label: 'Minimize',
            onTap: () => widget.onPressed(WindowButton.minimize),
          ),
          // Zoom does nothing here: the window is exactly its contents.
          _light(
            colors: dark ? _disabledDark : _disabledLight,
            glyph: null,
            label: 'Zoom',
          ),
        ],
      ),
    );
  }

  Widget _light({
    required _LightColors colors,
    required _Glyph? glyph,
    required String label,
    VoidCallback? onTap,
  }) {
    return _Light(
      colors: colors,
      glyph: glyph,
      label: label,
      hovered: _hovered,
      onTap: onTap,
    );
  }
}

/// One light. Pressed, it darkens as AppKit's do, and it fires when the
/// mouse comes up over it — moving off first cancels, as on a real window.
///
/// A press here never moves the window: the panel's title row starts a
/// drag on a pan, and a click that wobbles a pixel or two would otherwise
/// be taken for one — the native move then swallows the mouse-up, and the
/// click is lost. The light's own pan recognizer sees the pointer first and
/// wins that contest, and does nothing.
class _Light extends StatefulWidget {
  const _Light({
    required this.colors,
    required this.glyph,
    required this.label,
    required this.hovered,
    required this.onTap,
  });

  final _LightColors colors;
  final _Glyph? glyph;
  final String label;

  /// Whether the pointer is over any of the three, which shows the glyphs.
  final bool hovered;
  final VoidCallback? onTap;

  @override
  State<_Light> createState() => _LightState();
}

class _LightState extends State<_Light> {
  bool _down = false;
  bool _inside = false;

  bool get _pressed => _down && _inside;

  void _track(Offset local) {
    final inside = (Offset.zero & context.size!).contains(local);
    if (inside != _inside) setState(() => _inside = inside);
  }

  @override
  Widget build(BuildContext context) {
    final onTap = widget.onTap;
    final colors = _pressed ? widget.colors.pressed : widget.colors;
    final paint = CustomPaint(
      size: const Size.square(_TrafficLightsState._size),
      painter: _LightPainter(
        colors: colors,
        glyph: widget.hovered || _pressed ? widget.glyph : null,
      ),
    );
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: widget.label,
      onTap: onTap,
      child: GestureDetector(
        // Claims the drag, so the title row never starts a window move here.
        onPanStart: (_) {},
        behavior: HitTestBehavior.opaque,
        child: onTap == null
            ? paint
            : Listener(
                onPointerDown: (event) => setState(() {
                  _down = true;
                  _inside = true;
                }),
                onPointerMove: (event) => _track(event.localPosition),
                onPointerUp: (event) {
                  final fire = _pressed;
                  setState(() => _down = false);
                  if (fire) onTap();
                },
                onPointerCancel: (_) => setState(() => _down = false),
                child: paint,
              ),
      ),
    );
  }
}

@immutable
class _LightColors {
  const _LightColors({
    required this.fill,
    required this.rim,
    required this.glyph,
  });

  final Color fill;
  final Color rim;
  final Color glyph;

  /// Held down: the disc a shade darker, as AppKit draws it.
  _LightColors get pressed => _LightColors(
    fill: Color.lerp(fill, const Color(0xFF000000), 0.2)!,
    rim: Color.lerp(rim, const Color(0xFF000000), 0.2)!,
    glyph: glyph,
  );

  @override
  bool operator ==(Object other) =>
      other is _LightColors &&
      other.fill == fill &&
      other.rim == rim &&
      other.glyph == glyph;

  @override
  int get hashCode => Object.hash(fill, rim, glyph);
}

enum _Glyph { close, minimize }

class _LightPainter extends CustomPainter {
  const _LightPainter({required this.colors, required this.glyph});

  final _LightColors colors;
  final _Glyph? glyph;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final disc = Rect.fromCircle(center: center, radius: radius);

    // A touch lighter towards the bottom, as AppKit's are.
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            colors.fill,
            Color.lerp(colors.fill, const Color(0xFFFFFFFF), 0.12)!,
          ],
        ).createShader(disc),
    );
    canvas.drawCircle(
      center,
      radius - 0.5,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = colors.rim,
    );

    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..color = colors.glyph;
    switch (glyph) {
      case _Glyph.close:
        const arm = 3.0;
        canvas
          ..drawLine(
            center + const Offset(-arm, -arm),
            center + const Offset(arm, arm),
            stroke,
          )
          ..drawLine(
            center + const Offset(arm, -arm),
            center + const Offset(-arm, arm),
            stroke,
          );
      case _Glyph.minimize:
        const half = 3.6;
        canvas.drawLine(
          center + const Offset(-half, 0),
          center + const Offset(half, 0),
          stroke,
        );
      case null:
        break;
    }
  }

  @override
  bool shouldRepaint(_LightPainter old) =>
      old.colors != colors || old.glyph != glyph;
}
