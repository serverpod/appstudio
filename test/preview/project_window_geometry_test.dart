import 'package:appstudio/preview/preview_device.dart';
import 'package:appstudio/preview/project_window_geometry.dart';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';

const _phoneLandscape = PreviewView(
  PreviewDevice.phone,
  PreviewOrientation.landscape,
);
const _tablet = PreviewView(PreviewDevice.tablet, PreviewOrientation.portrait);
const _tabletLandscape = PreviewView(
  PreviewDevice.tablet,
  PreviewOrientation.landscape,
);

const _views = [
  PreviewView.phonePortrait,
  _phoneLandscape,
  _tablet,
  _tabletLandscape,
  PreviewView.desktop,
];

ProjectWindowGeometry _layout(
  PreviewView view, {
  bool logsOpen = false,
  bool transparent = true,
  Size? screen,
}) => computeProjectWindowGeometry(
  view: view,
  logsOpen: logsOpen,
  transparent: transparent,
  screen: screen,
);

void main() {
  test('the phone is drawn at its real size, with the panel its height', () {
    final g = _layout(PreviewView.phonePortrait);
    expect(g.floating, isTrue);
    expect(g.deviceScale, 1);
    expect(g.device.size, kPhoneSpec.frame(PreviewOrientation.portrait));
    expect(g.placement, PanelPlacement.left);
    expect(g.panel.height, g.device.height);
    expect(g.panel.top, g.device.top);
    expect(g.panel.right + kFloatingGap, g.device.left);
  });

  test('with its panel, the phone is roughly square either way up', () {
    for (final view in [PreviewView.phonePortrait, _phoneLandscape]) {
      final size = _layout(view).window;
      expect(
        size.width / size.height,
        inInclusiveRange(0.85, 1.15),
        reason: '$view is ${size.width}×${size.height}',
      );
    }
  });

  test('a landscape phone has its panel below, as wide as the device', () {
    final g = _layout(_phoneLandscape);
    expect(g.placement, PanelPlacement.below);
    expect(g.deviceScale, 1);
    expect(g.panel.top, g.device.bottom + kFloatingGap);
    expect(g.panel.width, g.device.width);
    expect(g.panel.height, kFloatingPanelBelowHeight);
  });

  test('opening the logs widens the panel and leaves the device alone', () {
    for (final view in [PreviewView.phonePortrait, _tablet, _tabletLandscape]) {
      final closed = _layout(view);
      final open = _layout(view, logsOpen: true);
      expect(open.panel.width, closed.panel.width + kPanelLogWidth);
      expect(open.device.size, closed.device.size, reason: '$view');
      expect(open.deviceScale, closed.deviceScale);
      // The window grows by exactly the log, which the native side adds on
      // the left: the device stays put on screen.
      expect(open.window.width, closed.window.width + kPanelLogWidth);
      expect(
        open.window.width - open.device.right,
        closed.window.width - closed.device.right,
      );
    }
  });

  test('under a landscape phone the log takes the panel, not more room', () {
    final closed = _layout(_phoneLandscape);
    final open = _layout(_phoneLandscape, logsOpen: true);
    expect(open.window, closed.window);
    expect(open.logReplacesControls, isTrue);
    expect(closed.logReplacesControls, isFalse);
  });

  test('a tablet is scaled down to fit the screen, never up', () {
    final upright = _layout(_tablet);
    expect(upright.deviceScale, lessThan(1));
    expect(upright.window.height, lessThanOrEqualTo(kAssumedScreen.height));

    final big = _layout(_tablet, screen: const Size(4000, 3000));
    expect(big.deviceScale, 1);
  });

  test('everything fits a 1080p screen, logs open or not', () {
    for (final view in _views) {
      for (final logsOpen in [false, true]) {
        final g = _layout(view, logsOpen: logsOpen);
        expect(
          g.window.width <= kAssumedScreen.width &&
              g.window.height <= kAssumedScreen.height,
          isTrue,
          reason:
              '$view, logs ${logsOpen ? 'open' : 'closed'}: '
              '${g.window}',
        );
      }
    }
  });

  test('a phone stays full size on a 1080p screen', () {
    expect(_layout(PreviewView.phonePortrait, logsOpen: true).deviceScale, 1);
    expect(_layout(_phoneLandscape).deviceScale, 1);
  });

  test('the desktop preview docks the panel in an ordinary window', () {
    final g = _layout(PreviewView.desktop);
    expect(g.floating, isFalse);
    expect(g.transparent, isFalse);
    expect(g.panel.width, kDockedPanelWidth);
    expect(g.window, kDesktopWindowSize);

    final layout = g.windowLayout;
    expect(layout.floating, isFalse);
    expect(layout.resizable, isTrue);
    expect(layout.frameKey, 'desktop');
    expect(
      layout.minSize.width,
      kDockedPanelWidth + kDesktopPreviewMinSize.width,
    );

    final open = _layout(PreviewView.desktop, logsOpen: true);
    expect(open.panel.width, kDockedPanelWidth + kPanelLogWidth);
    expect(
      open.windowLayout.minSize.width,
      layout.minSize.width + kPanelLogWidth,
    );
  });

  test('a floating window is see-through only where it can be', () {
    final clear = _layout(PreviewView.phonePortrait);
    expect(clear.windowLayout.floating, isTrue);
    expect(clear.margin, kFloatingMargin);

    final opaque = _layout(PreviewView.phonePortrait, transparent: false);
    expect(opaque.transparent, isFalse);
    expect(opaque.floating, isTrue);
    expect(opaque.margin, kOpaqueMargin);
    expect(opaque.windowLayout.floating, isFalse);
    expect(opaque.windowLayout.resizable, isFalse);
    expect(opaque.windowLayout.size, opaque.window);
  });
}
