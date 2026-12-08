import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../platform/app_window.dart';
import 'preview_device.dart';

/// Transparent room around the floating shapes for their drop shadows.
const kFloatingMargin = 36.0;

/// Room around the shapes when the platform cannot float them and they are
/// drawn inside an ordinary window instead.
const kOpaqueMargin = 16.0;

/// Between the panel and the device.
const kFloatingGap = 16.0;

/// The floating panel's width beside a device, and its height under a
/// landscape phone. With a portrait phone beside it the whole is about
/// square, as it is with the panel under the landscape phone.
const kFloatingPanelExtent = 420.0;

/// The panel's height under a landscape phone, where its contents sit in two
/// halves side by side and need less.
const kFloatingPanelBelowHeight = 400.0;

/// The docked panel beside a desktop preview.
const kDockedPanelWidth = 340.0;

/// What opening the logs adds to the panel's width beside a device or in the
/// docked panel: the log at its minimum.
const kPanelLogWidth = 380.0;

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

  /// Whether the open log takes the panel's whole body rather than a column
  /// beside its controls: under a landscape phone, where the panel does not
  /// widen.
  bool get logReplacesControls =>
      logsOpen && placement == PanelPlacement.below;

  /// The room around the shapes.
  double get margin => floating ? panel.top : 0;

  /// The native window this needs.
  WindowLayout get windowLayout {
    if (!floating) {
      return WindowLayout.normal(
        size: window,
        minSize: Size(
          kDockedPanelWidth +
              (logsOpen ? kPanelLogWidth : 0) +
              kDesktopPreviewMinSize.width,
          kDesktopPreviewMinSize.height,
        ),
        frameKey: 'desktop',
      );
    }
    if (transparent) {
      return WindowLayout.floating(size: window, margin: margin);
    }
    return WindowLayout.normal(
      size: window,
      minSize: window,
      resizable: false,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ProjectWindowGeometry &&
      other.view == view &&
      other.logsOpen == logsOpen &&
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
/// cannot hold it, with the log open beside it — a phone never on a 1080p
/// display, an 11" tablet always. Opening the logs widens the panel beside a
/// device without rescaling it, so the device stays exactly where it was;
/// under a landscape phone the log takes the panel's place instead.
ProjectWindowGeometry computeProjectWindowGeometry({
  required PreviewView view,
  required bool logsOpen,
  required bool transparent,
  Size? screen,
  Size? desktopWindow,
}) {
  final available = screen ?? kAssumedScreen;
  final frame = view.frame;

  if (frame == null) {
    final size = desktopWindow ??
        Size(
          math.min(kDesktopWindowSize.width, available.width),
          math.min(kDesktopWindowSize.height, available.height),
        );
    final panelWidth = kDockedPanelWidth + (logsOpen ? kPanelLogWidth : 0);
    return ProjectWindowGeometry(
      view: view,
      logsOpen: logsOpen,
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
    const panelHeight = kFloatingPanelBelowHeight;
    final scale = _fit(
      frame,
      width: available.width - 2 * m,
      height: available.height - 2 * m - g - panelHeight,
    );
    final device = Rect.fromLTWH(
      m,
      m,
      frame.width * scale,
      frame.height * scale,
    );
    final panel = Rect.fromLTWH(m, device.bottom + g, device.width, panelHeight);
    return ProjectWindowGeometry(
      view: view,
      logsOpen: logsOpen,
      floating: true,
      transparent: transparent,
      window: Size(device.right + m, panel.bottom + m),
      panel: panel,
      device: device,
      deviceScale: scale,
      placement: PanelPlacement.below,
    );
  }

  // Beside the device. The scale leaves room for the log, open or not, so
  // opening the logs never resizes the device or runs the window off the
  // screen. Only a landscape tablet is narrowed by this on a 1080p screen.
  final scale = _fit(
    frame,
    width: available.width - 2 * m - kFloatingPanelExtent - kPanelLogWidth - g,
    height: available.height - 2 * m,
  );
  final panelWidth = kFloatingPanelExtent + (logsOpen ? kPanelLogWidth : 0);
  final deviceSize = Size(frame.width * scale, frame.height * scale);
  final panel = Rect.fromLTWH(m, m, panelWidth, deviceSize.height);
  final device = Rect.fromLTWH(
    panel.right + g,
    m,
    deviceSize.width,
    deviceSize.height,
  );
  return ProjectWindowGeometry(
    view: view,
    logsOpen: logsOpen,
    floating: true,
    transparent: transparent,
    window: Size(device.right + m, device.bottom + m),
    panel: panel,
    device: device,
    deviceScale: scale,
    placement: PanelPlacement.left,
  );
}

/// The largest scale, at most 1, at which [frame] fits [width] × [height].
double _fit(Size frame, {required double width, required double height}) {
  final scale = math.min(
    1.0,
    math.min(width / frame.width, height / frame.height),
  );
  // A screen too small for anything still gets a device, if a tiny one.
  return math.max(scale, 0.25);
}
