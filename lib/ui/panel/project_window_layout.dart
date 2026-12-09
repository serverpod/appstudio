import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../../preview/project_window_geometry.dart';
import '../../widgets/app_dialog.dart';
import 'side_panel.dart';

/// The side panel and the preview, placed as [geometry] says.
///
/// Docked, they share an ordinary window: the panel on the left at its
/// width, the preview taking the rest. Floating, each sits at its own
/// rectangle — on a see-through window with nothing behind them, or, where
/// the window cannot be see-through (Linux), on an ordinary window's
/// background, scaled down if a window manager made the window smaller than
/// asked.
///
/// The shell and Widgetbook's studio window both build this, so what
/// Widgetbook shows is the app's own arrangement.
class ProjectWindowLayout extends StatelessWidget {
  const ProjectWindowLayout({
    super.key,
    required this.geometry,
    required this.panel,
    required this.preview,
    this.dialogOpen,
  });

  final ProjectWindowGeometry geometry;
  final Widget panel;
  final Widget preview;

  /// [ShapedDialogScrim.open].
  final bool? dialogOpen;

  @override
  Widget build(BuildContext context) {
    if (!geometry.floating) {
      return UnaScaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(width: geometry.panel.width, child: panel),
            Expanded(child: preview),
          ],
        ),
      );
    }

    final shapes = SizedBox.fromSize(
      size: geometry.window,
      child: Stack(
        children: [
          Positioned.fromRect(rect: geometry.panel, child: panel),
          Positioned.fromRect(rect: geometry.device, child: preview),
          ShapedDialogScrim(geometry: geometry, open: dialogOpen),
        ],
      ),
    );
    if (geometry.transparent) {
      // Nothing behind the shapes: the desktop shows through.
      return Align(alignment: Alignment.topLeft, child: shapes);
    }
    return ColoredBox(
      color: UnaTheme.of(context).colorScheme.muted,
      child: Center(
        child: FittedBox(fit: BoxFit.scaleDown, child: shapes),
      ),
    );
  }
}

/// The dialog barrier of a see-through window, drawn on the shapes only.
///
/// A dialog over the floating window spans the panel and the device; its
/// ordinary barrier would tint the transparent gaps around them, which shows
/// as a grey sheet over the desktop. So `showAppDialog` leaves its barrier
/// clear there and this dims the panel and the device (blurring them only if
/// the theme's barrier blurs), each in its
/// own outline. The dialog's own shadow is not clipped, and falls across the
/// gaps as it would over any window.
class ShapedDialogScrim extends StatelessWidget {
  const ShapedDialogScrim({super.key, required this.geometry, this.open});

  final ProjectWindowGeometry geometry;

  /// Shown whatever [DialogScrim.openDialogs] says — for Widgetbook, which
  /// draws a dialog in place rather than opening one.
  final bool? open;

  @override
  Widget build(BuildContext context) {
    if (!geometry.transparent) return const SizedBox.shrink();
    final theme = UnaTheme.of(context);
    final spec = geometry.view.spec;
    final scale = geometry.deviceScale;
    final color =
        theme.alertDialogTheme.barrierColor ?? const Color(0x1A000000);
    final blur = theme.alertDialogTheme.barrierBlurSigma ?? 0;

    Widget scrim(Rect rect, BorderRadius radius) => Positioned.fromRect(
      rect: rect,
      child: Backdrop(
        blur: blur,
        borderRadius: radius,
        child: DecoratedBox(
          decoration: BoxDecoration(color: color, borderRadius: radius),
        ),
      ),
    );

    return ValueListenableBuilder<int>(
      valueListenable: DialogScrim.openDialogs,
      builder: (context, count, _) {
        if (!(open ?? count > 0)) return const SizedBox.shrink();
        final body = spec == null
            ? geometry.device
            : geometry.device.deflate(spec.overhang * scale);
        return Positioned.fill(
          child: IgnorePointer(
            child: Stack(
              children: [
                scrim(
                  geometry.panel,
                  FloatingSurface.radiusOf(theme, pill: geometry.collapsed),
                ),
                scrim(
                  body,
                  BorderRadius.circular((spec?.outerRadius ?? 0) * scale),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
