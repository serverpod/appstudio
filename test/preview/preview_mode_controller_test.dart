import 'package:appstudio/preview/preview_device.dart';
import 'package:appstudio/preview/preview_mode_controller.dart';
import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('starts on an upright phone in light mode', () {
    final mode = PreviewModeController();
    expect(mode.view, PreviewView.phonePortrait);
    expect(mode.previewBrightness, Brightness.light);
  });

  test('notifies only for a change', () {
    final mode = PreviewModeController();
    var notified = 0;
    mode.addListener(() => notified++);

    mode.setDevice(PreviewDevice.phone);
    mode.setOrientation(PreviewOrientation.portrait);
    mode.setPreviewBrightness(Brightness.light);
    expect(notified, 0);

    mode.setDevice(PreviewDevice.tablet);
    mode.setOrientation(PreviewOrientation.landscape);
    mode.setPreviewBrightness(Brightness.dark);
    expect(notified, 3);
    expect(
      mode.view,
      const PreviewView(PreviewDevice.tablet, PreviewOrientation.landscape),
    );
  });

  test('the desktop has no orientation, and the device keeps its own', () {
    final mode = PreviewModeController()
      ..setOrientation(PreviewOrientation.landscape)
      ..setDevice(PreviewDevice.desktop);
    expect(mode.view.isLandscape, isFalse);
    expect(mode.view.isDevice, isFalse);

    mode.setDevice(PreviewDevice.phone);
    expect(mode.view.isLandscape, isTrue);
  });

  test('a project opens on an upright phone, keeping the brightness', () {
    final mode = PreviewModeController()
      ..setDevice(PreviewDevice.desktop)
      ..setOrientation(PreviewOrientation.landscape)
      ..setPreviewBrightness(Brightness.dark);
    var notified = 0;
    mode.addListener(() => notified++);

    mode.projectOpened();
    expect(mode.view, PreviewView.phonePortrait);
    expect(mode.previewBrightness, Brightness.dark);
    expect(notified, 1);

    mode.projectOpened();
    expect(notified, 1, reason: 'already upright: nothing to say');
  });
}
