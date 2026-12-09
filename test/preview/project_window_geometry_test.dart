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
  bool collapsed = false,
  bool transparent = true,
  Size? screen,
}) => computeProjectWindowGeometry(
  view: view,
  logsOpen: logsOpen,
  collapsed: collapsed,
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
    // The frame reaches past the phone's body by the overhang on every
    // side; the panel lines up with the body, not the frame.
    const o = 3.0;
    expect(kPhoneSpec.overhang, o);
    expect(g.panel.top, g.device.top + o);
    expect(g.panel.bottom, g.device.bottom - o);
    expect(g.panel.right + kFloatingGap, g.device.left + o);
    expect(g.margin, g.device.top);
  });

  test('a scaled tablet lines its panel up with the scaled body', () {
    final g = _layout(_tablet);
    expect(g.deviceScale, lessThan(1));
    final o = kTabletSpec.overhang * g.deviceScale;
    expect(g.panel.top, closeTo(g.device.top + o, 1e-9));
    expect(g.panel.bottom, closeTo(g.device.bottom - o, 1e-9));
  });

  test('under a landscape phone the panel is as short as its contents', () {
    // Fitted, not squared off: `side_panel_test.dart` checks the contents
    // fill it with even room above and below.
    expect(_layout(_phoneLandscape).panel.height, kFloatingPanelBelowHeight);
  });

  test('a landscape phone has its panel below, as wide as the device', () {
    final g = _layout(_phoneLandscape);
    expect(g.placement, PanelPlacement.below);
    expect(g.deviceScale, 1);
    const o = 3.0;
    expect(g.panel.top, g.device.bottom - o + kFloatingGap);
    expect(g.panel.left, g.device.left + o);
    expect(g.panel.width, g.device.width - 2 * o);
    expect(g.panel.height, kFloatingPanelBelowHeight);
  });

  test('opening the logs changes no size: the log takes the panel', () {
    for (final view in [
      PreviewView.phonePortrait,
      _phoneLandscape,
      _tablet,
      _tabletLandscape,
      PreviewView.desktop,
    ]) {
      final closed = _layout(view);
      final open = _layout(view, logsOpen: true);
      expect(open.window, closed.window, reason: '$view');
      expect(open.panel, closed.panel, reason: '$view');
      expect(open.device, closed.device, reason: '$view');
      expect(open.windowLayout, closed.windowLayout, reason: '$view');
      expect(open.logsOpen, isTrue);
    }
  });

  test('every panel has room for the log at its minimum', () {
    for (final view in [PreviewView.phonePortrait, _tablet, _tabletLandscape]) {
      expect(_layout(view).panel.width, greaterThanOrEqualTo(kPanelLogWidth));
    }
    expect(
      _layout(PreviewView.desktop).panel.width,
      greaterThanOrEqualTo(kPanelLogWidth),
    );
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
  });

  test('a floating window is see-through only where it can be', () {
    final clear = _layout(PreviewView.phonePortrait);
    expect(clear.windowLayout.floating, isTrue);
    expect(clear.margin, kFloatingMargin.top);

    final opaque = _layout(PreviewView.phonePortrait, transparent: false);
    expect(opaque.transparent, isFalse);
    expect(opaque.floating, isTrue);
    expect(opaque.margin, kOpaqueMargin.top);
    expect(opaque.windowLayout.floating, isFalse);
    expect(opaque.windowLayout.resizable, isFalse);
    expect(opaque.windowLayout.size, opaque.window);
  });

  test('the transparent room holds the shapes\' shadows', () {
    // The panel's dark shadow: 16 down, spread -8, blur 40 (sigma 23.6),
    // which fades under 1% about 52 past its edge.
    const reach = 52.0;
    for (final view in [PreviewView.phonePortrait, _tablet, _phoneLandscape]) {
      final g = _layout(view);
      expect(
        g.window.height - g.panel.bottom,
        greaterThanOrEqualTo(16 - 8 + reach),
      );
      expect(g.panel.left, greaterThanOrEqualTo(reach - 8));
      expect(g.window.width - g.device.right, greaterThanOrEqualTo(reach - 8));
      expect(g.panel.top, greaterThanOrEqualTo(reach - 16 - 8));
    }
  });

  group('a minimized panel', () {
    test('is a slim column beside a device, the device unchanged', () {
      final full = _layout(PreviewView.phonePortrait);
      final slim = _layout(PreviewView.phonePortrait, collapsed: true);
      expect(slim.collapsed, isTrue);
      expect(slim.panel.width, kSlimPanelExtent);
      // A pill, stopping short of each end of the device's body.
      expect(slim.panel.height, full.panel.height - 2 * kSlimPanelInset);
      expect(slim.panel.top, full.panel.top + kSlimPanelInset);
      expect(slim.device.size, full.device.size);
      expect(
        full.window.width - slim.window.width,
        kFloatingPanelExtent - kSlimPanelExtent,
      );
    });

    test('is a slim row under a landscape phone', () {
      final full = _layout(_phoneLandscape);
      final slim = _layout(_phoneLandscape, collapsed: true);
      expect(slim.panel.height, kSlimPanelExtent);
      expect(slim.panel.width, full.panel.width - 2 * kSlimPanelInset);
      expect(slim.panel.left, full.panel.left + kSlimPanelInset);
      expect(
        full.window.height - slim.window.height,
        kFloatingPanelBelowHeight - kSlimPanelExtent,
      );
    });

    test('is a slim strip docked beside the desktop, which widens', () {
      final slim = _layout(PreviewView.desktop, collapsed: true);
      expect(slim.panel.width, kSlimPanelExtent);
      expect(slim.device.left, kSlimPanelExtent);
      expect(
        slim.windowLayout.minSize.width,
        kSlimPanelExtent + kDesktopPreviewMinSize.width,
      );
    });

    test('is never minimized while the logs are open', () {
      final g = _layout(
        PreviewView.phonePortrait,
        collapsed: true,
        logsOpen: true,
      );
      expect(g.collapsed, isFalse);
      expect(g.panel.width, kFloatingPanelExtent);
    });
  });
}
