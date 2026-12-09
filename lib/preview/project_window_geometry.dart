import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../platform/app_window.dart';
import 'preview_device.dart';

/// Transparent room around the floating shapes for their drop shadows, so
/// the window does not clip them. The panel's dark shadow (una's
/// `floatingShadowDark`: 16 down, spread -8, blur 40) is the one that reaches
/// furthest — about 60 under the panel and 44 to its sides before it fades
/// below 1% — and the device's (`DeviceChassisPainter`) less. Light comes
/// from above, so there is least room over the shapes.
const kFloatingMargin = EdgeInsets.fromLTRB(48, 32, 48, 64);

/// Room around the shapes when the platform cannot float them and they are
/// drawn inside an ordinary window instead.
const kOpaqueMargin = EdgeInsets.all(16);

/// Between the panel and the device.
const kFloatingGap = 16.0;

/// The floating panel's width beside a device: room for the log, and no
/// more.
const kFloatingPanelExtent = kPanelLogWidth;

/// The panel's height under a landscape phone, where its contents sit in two
/// halves side by side: the title row and its rule (41), the action row and
/// its rule (49), then the taller half — Publish to Cloud over the preview
/// card (186) — with the panel's padding above and below it (12 each), and
/// no more. `side_panel_test.dart` fails if the contents outgrow it or leave
/// uneven room. A stopped stack's footer is the one thing that may scroll.
const kFloatingPanelBelowHeight = 300.0;

/// The log's minimum width (`serverLogMinWidth`, ~355) and a little. The
/// logs take the panel's whole body while they are open, so no panel is
/// narrower than this.
const kPanelLogWidth = 360.0;

/// The docked panel beside a desktop preview: exactly room for the log.
const kDockedPanelWidth = kPanelLogWidth;

/// The minimized panel: its width beside a device or a desktop preview, its
/// height under a landscape phone — a column (or row) of icons.
const kSlimPanelExtent = 56.0;

/// How far a floating minimized panel stops short of each end of the
/// device's body: a pill beside it, not a bar as long as it.
const kSlimPanelInset = 16.0;

/// The smallest a desktop preview may get in the docked window.
const kDesktopPreviewMinSize = Size(480, 600);

/// The first size of the desktop window, before the user has resized it.
const kDesktopWindowSize = Size(1280, 820);

/// The window with no project open: the start page, first-run setup, the
/// requirements check and uninstall.
const kStartWindowSize = Size(720, 480);
const kStartWindowMinSize = Size(640, 440);

/// The screen assumed when the platform cannot say: a 1080p display, less a
/// menu bar and a Dock.
const kAssumedScreen = Size(1920, 1000);

/// Where the panel goes.
enum PanelPlacement {
  /// Down the left of the window, the full height of the preview — the
  /// docked panel, and the floating one beside a portrait phone or a tablet.
  left,

  /// Under a landscape phone, its contents in two halves side by side.
  below,
}

/// Where everything in the project window goes, in window coordinates.
@immutable
class ProjectWindowGeometry {
  const ProjectWindowGeometry({
    required this.view,
    required this.logsOpen,
    required this.collapsed,
    required this.floating,
    required this.transparent,
    required this.window,
    required this.panel,
    required this.device,
    required this.deviceScale,
    required this.placement,
  });

  final PreviewView view;
  final bool logsOpen;

  /// Whether the panel is minimized to [kSlimPanelExtent]: a column of icons
  /// beside the preview, or a row of them under a landscape phone. Never
  /// while the logs are open, which need the width.
  final bool collapsed;

  /// Whether the panel and the device are separate shapes: true for a phone
  /// or a tablet, false for the docked desktop layout.
  final bool floating;

  /// Whether the window around the shapes is see-through. Only where the
  /// platform can float a window; elsewhere the shapes sit on the app's
  /// background in an ordinary one.
  final bool transparent;

  /// The window's content size.
  final Size window;

  /// The panel. Docked, it is the left strip of the window.
  final Rect panel;

  /// The device frame at [deviceScale], or — docked — the preview area.
  final Rect device;

  /// How far the device frame is scaled down to fit the screen; 1 is its
  /// real size. Always 1 docked.
  final double deviceScale;

  final PanelPlacement placement;

  /// The room around the shapes. The device's frame starts at it; the panel
  /// lines up with the device's body, inside the frame's overhang.
  double get margin => floating ? device.top : 0;

  /// The native window this needs.
  WindowLayout get windowLayout => windowLayoutFrom(WindowAnchor.center);

  /// [windowLayout], resized about [anchor]: the corner that stays put when
  /// the size changes.
  WindowLayout windowLayoutFrom(WindowAnchor anchor) {
    if (!floating) {
      return WindowLayout.normal(
        size: window,
        minSize: Size(
          panel.width + kDesktopPreviewMinSize.width,
          kDesktopPreviewMinSize.height,
        ),
        frameKey: 'desktop',
      );
    }
    if (transparent) {
      return WindowLayout.floating(
        size: window,
        margin: margin,
        anchor: anchor,
      );
    }
    return WindowLayout.normal(
      size: window,
      minSize: window,
      resizable: false,
      anchor: anchor,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ProjectWindowGeometry &&
      other.view == view &&
      other.logsOpen == logsOpen &&
      other.collapsed == collapsed &&
      other.floating == floating &&
      other.transparent == transparent &&
      other.window == window &&
      other.panel == panel &&
      other.device == device &&
      other.deviceScale == deviceScale &&
      other.placement == placement;

  @override
  int get hashCode => Object.hash(
    view,
    logsOpen,
    collapsed,
    floating,
    transparent,
    window,
    panel,
    device,
    deviceScale,
    placement,
  );
}

/// Lays out the project window for [view] on a screen of [screen] (the area
/// a window may use; [kAssumedScreen] when unknown).
///
/// A device is drawn at its real size and only scaled down when the screen
/// cannot hold it — a phone never on a 1080p display, an 11" tablet always.
/// Opening the logs changes no size: the log takes the panel's body. A
/// [collapsed] panel is [kSlimPanelExtent] across, unless the logs are open.
ProjectWindowGeometry computeProjectWindowGeometry({
  required PreviewView view,
  required bool logsOpen,
  required bool transparent,
  bool collapsed = false,
  Size? screen,
  Size? desktopWindow,
}) {
  final available = screen ?? kAssumedScreen;
  final frame = view.frame;
  final slim = collapsed && !logsOpen;

  if (frame == null) {
    final size =
        desktopWindow ??
        Size(
          math.min(kDesktopWindowSize.width, available.width),
          math.min(kDesktopWindowSize.height, available.height),
        );
    final panelWidth = slim ? kSlimPanelExtent : kDockedPanelWidth;
    return ProjectWindowGeometry(
      view: view,
      logsOpen: logsOpen,
      collapsed: slim,
      floating: false,
      transparent: false,
      window: size,
      panel: Rect.fromLTWH(0, 0, panelWidth, size.height),
      device: Rect.fromLTWH(
        panelWidth,
        0,
        math.max(0, size.width - panelWidth),
        size.height,
      ),
      deviceScale: 1,
      placement: PanelPlacement.left,
    );
  }

  final m = transparent ? kFloatingMargin : kOpaqueMargin;
  const g = kFloatingGap;

  if (view.device == PreviewDevice.phone && view.isLandscape) {
    final panelHeight = slim ? kSlimPanelExtent : kFloatingPanelBelowHeight;
    final scale = _fit(
      frame,
      width: available.width - m.horizontal,
      height: available.height - m.vertical - g - panelHeight,
    );
    final device = Rect.fromLTWH(
      m.left,
      m.top,
      frame.width * scale,
      frame.height * scale,
    );
    // The frame reaches past the body by the overhang on every side; the
    // panel lines up with the body, a gap under it.
    final o = _overhang(view, scale);
    final inset = slim ? kSlimPanelInset : 0.0;
    final panel = Rect.fromLTWH(
      m.left + o + inset,
      device.bottom - o + g,
      device.width - 2 * (o + inset),
      panelHeight,
    );
    return ProjectWindowGeometry(
      view: view,
      logsOpen: logsOpen,
      collapsed: slim,
      floating: true,
      transparent: transparent,
      window: Size(device.right + m.right, panel.bottom + m.bottom),
      panel: panel,
      device: device,
      deviceScale: scale,
      placement: PanelPlacement.below,
    );
  }

  // Beside the device.
  final panelWidth = slim ? kSlimPanelExtent : kFloatingPanelExtent;
  final scale = _fit(
    frame,
    width: available.width - m.horizontal - panelWidth - g,
    height: available.height - m.vertical,
  );
  final deviceSize = Size(frame.width * scale, frame.height * scale);
  // The panel is as tall as the device's body, not its frame, which reaches
  // past the body by the overhang on every side; the gap is to the body too.
  final o = _overhang(view, scale);
  final inset = slim ? kSlimPanelInset : 0.0;
  final panel = Rect.fromLTWH(
    m.left,
    m.top + o + inset,
    panelWidth,
    deviceSize.height - 2 * (o + inset),
  );
  final device = Rect.fromLTWH(
    panel.right + g - o,
    m.top,
    deviceSize.width,
    deviceSize.height,
  );
  return ProjectWindowGeometry(
    view: view,
    logsOpen: logsOpen,
    collapsed: slim,
    floating: true,
    transparent: transparent,
    window: Size(device.right + m.right, device.bottom + m.bottom),
    panel: panel,
    device: device,
    deviceScale: scale,
    placement: PanelPlacement.left,
  );
}

/// How far [view]'s frame reaches past the device's body, at [scale].
double _overhang(PreviewView view, double scale) =>
    (view.spec?.overhang ?? 0) * scale;

/// The largest scale, at most 1, at which [frame] fits [width] × [height].
double _fit(Size frame, {required double width, required double height}) {
  final scale = math.min(
    1.0,
    math.min(width / frame.width, height / frame.height),
  );
  // A screen too small for anything still gets a device, if a tiny one.
  return math.max(scale, 0.25);
}
