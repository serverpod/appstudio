import 'dart:ui';

import 'package:appstudio/platform/app_window.dart';
import 'package:appstudio/preview/preview_device.dart';
import 'package:appstudio/preview/preview_mode_controller.dart';
import 'package:appstudio/preview/project_window_controller.dart';
import 'package:appstudio/preview/project_window_geometry.dart';
import 'package:appstudio/widgets/app_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_app_window.dart';

void main() {
  late FakeAppWindow window;
  late PreviewModeController mode;
  late ValueNotifier<bool> logs;
  late ProjectWindowController controller;

  void build({bool floating = true, Size? screen}) {
    window = FakeAppWindow(supportsFloating: floating, screen: screen);
    mode = PreviewModeController();
    logs = ValueNotifier(false);
    controller = ProjectWindowController(
      window: window,
      previewMode: mode,
      logs: logs,
      logsOpen: () => logs.value,
    );
  }

  tearDown(() {
    controller.dispose();
    DialogScrim.shaped = false;
  });

  test('with no project, the small start window', () {
    build();
    controller.setProject(null);

    expect(controller.geometry, isNull);
    expect(controller.transparent, isFalse);
    expect(window.layouts, hasLength(1));
    final layout = window.lastLayout!;
    expect(layout.floating, isFalse);
    expect(layout.size, kStartWindowSize);
    expect(layout.minSize, kStartWindowMinSize);
    expect(layout.frameKey, 'start');
    expect(window.titles, ['App Studio']);
  });

  test('a project opens on a phone in a see-through window', () async {
    build();
    controller.setProject(null);
    controller.setProject('demo');
    await pumpEventQueue();

    final geometry = controller.geometry!;
    expect(geometry.view, PreviewView.phonePortrait);
    expect(controller.transparent, isTrue);
    expect(controller.borderless, isTrue);
    expect(DialogScrim.shaped, isTrue);
    expect(window.lastLayout!.floating, isTrue);
    expect(window.lastLayout!.size, geometry.window);
    expect(window.titles.last, 'demo');
  });

  test('the desktop preview gets an ordinary window that keeps its size',
      () async {
    build();
    controller.setProject('demo');
    mode.setDevice(PreviewDevice.desktop);
    await pumpEventQueue();

    expect(controller.borderless, isFalse);
    expect(DialogScrim.shaped, isFalse);
    final layout = window.lastLayout!;
    expect(layout.floating, isFalse);
    expect(layout.resizable, isTrue);
    expect(layout.frameKey, 'desktop');
  });

  test('the logs grow the window away from the device beside the panel',
      () async {
    build();
    controller.setProject('demo');
    final closed = window.lastLayout!;

    logs.value = true;
    final open = window.lastLayout!;
    expect(open.anchor, WindowAnchor.topRight);
    expect(open.size.width, closed.size.width + kPanelLogWidth);
    expect(controller.geometry!.logsOpen, isTrue);

    logs.value = false;
    expect(window.lastLayout!.anchor, WindowAnchor.topRight);
    expect(window.lastLayout!.size, closed.size);
  });

  test('something else about the logs changes nothing', () async {
    build();
    controller.setProject('demo');
    final count = window.layouts.length;
    var notified = 0;
    controller.addListener(() => notified++);

    // The log view notifies for its tab and level too.
    logs.notifyListeners();
    expect(window.layouts, hasLength(count));
    expect(notified, 0);
  });

  test('where it cannot float, the layout is drawn in a fixed window', () {
    build(floating: false);
    controller.setProject('demo');

    expect(controller.transparent, isFalse);
    expect(controller.borderless, isFalse);
    expect(controller.geometry!.floating, isTrue);
    final layout = window.lastLayout!;
    expect(layout.floating, isFalse);
    expect(layout.resizable, isFalse);
  });

  test('a small screen scales the device down to fit it', () async {
    build(screen: const Size(1280, 700));
    controller.setProject('demo');
    expect(controller.geometry!.deviceScale, 1, reason: 'not measured yet');

    await pumpEventQueue();
    final geometry = controller.geometry!;
    expect(geometry.deviceScale, lessThan(1));
    expect(geometry.window.height, lessThanOrEqualTo(700));
  });

  test('closing the project goes back to the start window', () async {
    build();
    controller.setProject('demo');
    await pumpEventQueue();
    controller.setProject(null);

    expect(controller.geometry, isNull);
    expect(DialogScrim.shaped, isFalse);
    expect(window.lastLayout!.frameKey, 'start');
    expect(window.titles.last, 'App Studio');
  });

  test('drags and window buttons go to the native window', () {
    build();
    controller
      ..setProject('demo')
      ..startDrag()
      ..press(WindowButton.minimize)
      ..press(WindowButton.close);
    expect(window.calls, ['startDrag', 'press:minimize', 'press:close']);
  });
}
