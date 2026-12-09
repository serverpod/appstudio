import 'dart:ui';

import 'package:flutter/foundation.dart';

/// What the preview pretends to be.
enum PreviewDevice {
  /// An iPhone 15 class phone, drawn at its real size.
  phone,

  /// An 11" iPad, scaled down to fit the screen when it has to.
  tablet,

  /// The app filling the window beside a docked panel.
  desktop,
}

enum PreviewOrientation { portrait, landscape }

/// How a device is built: its screen in CSS pixels, upright, and the frame
/// around it.
@immutable
class DeviceSpec {
  const DeviceSpec({
    required this.portraitViewport,
    required this.bezel,
    required this.overhang,
    required this.screenRadius,
  });

  /// The screen, upright, in logical (CSS) pixels.
  final Size portraitViewport;

  /// Black glass between the screen and the metal edge.
  final double bezel;

  /// How far the side buttons stand proud of the body. The frame box
  /// includes it on every side, so it is the same in both orientations and
  /// the buttons are drawn inside the device's own bounds.
  final double overhang;

  /// The screen's corner radius (the inner clip).
  final double screenRadius;

  /// The body's radius: the screen's plus the bezel, so the bezel is an even
  /// width around the corners.
  double get outerRadius => screenRadius + bezel;

  Size viewport(PreviewOrientation orientation) => switch (orientation) {
        PreviewOrientation.portrait => portraitViewport,
        PreviewOrientation.landscape => portraitViewport.flipped,
      };

  /// The viewport plus the bezel and the overhang on every side.
  Size frame(PreviewOrientation orientation) {
    final edge = (bezel + overhang) * 2;
    final screen = viewport(orientation);
    return Size(screen.width + edge, screen.height + edge);
  }
}

/// iPhone 14/15 class: 390×844.
const kPhoneSpec = DeviceSpec(
  portraitViewport: Size(390, 844),
  bezel: 10,
  overhang: 3,
  screenRadius: 36,
);

/// iPad Air/Pro 11": 820×1180.
const kTabletSpec = DeviceSpec(
  portraitViewport: Size(820, 1180),
  bezel: 16,
  overhang: 3,
  screenRadius: 18,
);

/// The preview's device and how it is held.
@immutable
class PreviewView {
  const PreviewView(this.device, this.orientation);

  /// What every project opens in.
  static const phonePortrait =
      PreviewView(PreviewDevice.phone, PreviewOrientation.portrait);
  static const desktop =
      PreviewView(PreviewDevice.desktop, PreviewOrientation.portrait);

  final PreviewDevice device;

  /// Meaningless for the desktop, which has none.
  final PreviewOrientation orientation;

  /// A phone or a tablet: a framed device floating beside the panel.
  bool get isDevice => device != PreviewDevice.desktop;

  bool get isLandscape =>
      isDevice && orientation == PreviewOrientation.landscape;

  /// The device's build, or null for the desktop.
  DeviceSpec? get spec => switch (device) {
        PreviewDevice.phone => kPhoneSpec,
        PreviewDevice.tablet => kTabletSpec,
        PreviewDevice.desktop => null,
      };

  /// The device's screen in CSS pixels, or null for the desktop.
  Size? get viewport => spec?.viewport(orientation);

  /// The device's frame at its natural size, or null for the desktop.
  Size? get frame => spec?.frame(orientation);

  @override
  bool operator ==(Object other) =>
      other is PreviewView &&
      other.device == device &&
      (!isDevice || other.orientation == orientation);

  @override
  int get hashCode =>
      Object.hash(device, isDevice ? orientation : PreviewOrientation.portrait);

  @override
  String toString() => 'PreviewView(${device.name}'
      '${isDevice ? ', ${orientation.name}' : ''})';
}

/// What a desktop preview is created at when the pane has not been laid out
/// yet. The real size follows as soon as it has.
const previewDesktopFallbackViewport = Size(1280, 800);

/// The size the preview's browser is created at, before its surface has been
/// laid out and can report one.
///
/// A device preview is always its viewport — the CEF page is that size, and
/// a device scaled to fit the screen is scaled as a picture. A desktop one
/// fills the pane, so it takes [available] — the room the pane has for it —
/// when that is known and not degenerate.
///
/// It has to be a real size: the browser otherwise starts at 1x1, and the
/// page loads and lays itself out in that single pixel until the surface is
/// mounted — which can be after the app has already started.
Size previewInitialSurfaceSize(PreviewView view, {Size? available}) {
  final viewport = view.viewport;
  if (viewport != null) return viewport;
  if (available != null && available.width >= 1 && available.height >= 1) {
    return available;
  }
  return previewDesktopFallbackViewport;
}
