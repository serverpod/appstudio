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
    expect(window.titles, ['Serverpod App Studio']);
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

  test(
    'the desktop preview gets an ordinary window that keeps its size',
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
    },
  );

  test('the logs open inside the panel and leave the window alone', () async {
    build();
    controller.setProject('demo');
    final closed = window.lastLayout!;
    final applied = window.layouts.length;
    var notified = 0;
    controller.addListener(() => notified++);

    logs.value = true;
    expect(controller.geometry!.logsOpen, isTrue);
    expect(notified, 1);
    expect(window.layouts.length, applied);

    logs.value = false;
    expect(controller.geometry!.logsOpen, isFalse);
    expect(window.lastLayout, closed);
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
    expect(window.titles.last, 'Serverpod App Studio');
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

  group('minimizing the panel', () {
    test('keeps the device where it is, beside it and under it', () async {
      build();
      controller.setProject('demo');
      await pumpEventQueue();

      mode.togglePanel();
      expect(controller.geometry!.collapsed, isTrue);
      expect(controller.geometry!.panel.width, kSlimPanelExtent);
      // The panel is on the left: the right edge, with the device, stays.
      expect(window.lastLayout!.anchor, WindowAnchor.topRight);

      mode.togglePanel();
      expect(controller.geometry!.collapsed, isFalse);
      expect(window.lastLayout!.anchor, WindowAnchor.topRight);

      mode.setOrientation(PreviewOrientation.landscape);
      expect(window.lastLayout!.anchor, WindowAnchor.center);
      mode.togglePanel();
      // Under the device: the top, with the device, stays.
      expect(controller.geometry!.panel.height, kSlimPanelExtent);
      expect(window.lastLayout!.anchor, WindowAnchor.topLeft);
    });

    test('opening the logs brings the panel back, for good', () async {
      build();
      controller.setProject('demo');
      await pumpEventQueue();
      mode.togglePanel();
      expect(controller.geometry!.collapsed, isTrue);

      logs.value = true;
      expect(mode.panelCollapsed, isFalse);
      expect(controller.geometry!.collapsed, isFalse);
      expect(controller.geometry!.logsOpen, isTrue);

      logs.value = false;
      expect(controller.geometry!.collapsed, isFalse);
    });

    test('a project opens with the full panel', () {
      build();
      mode.togglePanel();
      mode.projectOpened();
      expect(mode.panelCollapsed, isFalse);
    });
  });
}
