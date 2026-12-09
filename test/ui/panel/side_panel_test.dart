import 'package:appstudio/preview/preview_device.dart';
import 'package:appstudio/preview/preview_phase.dart';
import 'package:appstudio/preview/project_window_geometry.dart';
import 'package:appstudio/runner/server_status.dart';
import 'package:appstudio/ui/panel/side_panel.dart';
import 'package:appstudio/widgets/list_row_icon.dart';
import 'package:appstudio/ui/open_in_editor_buttons.dart';
import 'package:appstudio/ui/panel/window_buttons.dart';
import 'package:appstudio/ui/publish_to_cloud_button.dart';
import 'package:appstudio/ui/panel/stack_status_card.dart';
import 'package:appstudio/ui/server_log/server_log_view.dart';
import 'package:appstudio/widgets/panel_button_group.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:una/una.dart';

import '../../../widgetbook/fakes/project.dart';
import '../../../widgetbook/studio_window.dart';
import '../../support/una_test_app.dart';

/// The side panel, through Widgetbook's studio window: the real panel and the
/// app's own layout, with fakes for everything behind them.
void main() {
  Future<void> pump(WidgetTester tester, StudioWindowMock window) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(testApp(studio(window)));
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// Unmount, and let the fakes' delays and the spinners run out.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  }

  Finder inRow(String key, Finder finder) =>
      find.descendant(of: find.byKey(ValueKey(key)), matching: finder);

  group('the full stack', () {
    testWidgets('running: three green lights', (tester) async {
      await pump(tester, const StudioWindowMock());

      for (final row in ['stack-server', 'stack-database', 'stack-app']) {
        expect(inRow(row, find.byType(StackLight)), findsOneWidget);
        expect(
          tester.widget<StackLight>(inRow(row, find.byType(StackLight))).state,
          StackPartState.up,
          reason: row,
        );
      }
      expect(find.byType(UnaSpinner), findsNothing);
      // Three named rows need no heading.
      expect(find.text('Full stack'), findsNothing);
      await unmount(tester);
    });

    testWidgets('the app goes by its name, with its address as a link', (
      tester,
    ) async {
      await pump(tester, const StudioWindowMock());

      expect(inRow('stack-app', find.text('Demo app')), findsOneWidget);
      expect(inRow('stack-app', find.text('App')), findsNothing);
      expect(
        inRow('stack-app', find.byKey(const ValueKey('stack-app-link'))),
        findsOneWidget,
      );
      await unmount(tester);
    });

    testWidgets('launching the app: the server and database are up', (
      tester,
    ) async {
      await pump(
        tester,
        const StudioWindowMock(phase: PreviewPhase.connecting),
      );

      StackPartState stateOf(String row) =>
          tester.widget<StackLight>(inRow(row, find.byType(StackLight))).state;
      expect(stateOf('stack-server'), StackPartState.up);
      expect(stateOf('stack-database'), StackPartState.up);
      expect(stateOf('stack-app'), StackPartState.busy);
      expect(inRow('stack-app', find.byType(UnaSpinner)), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('stopped: a way to the logs and a way back up', (tester) async {
      await pump(tester, const StudioWindowMock(phase: PreviewPhase.idle));

      expect(find.text('View Logs'), findsOneWidget);
      expect(find.text('Try Again'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('a damaged database is reset, not retried', (tester) async {
      await pump(
        tester,
        StudioWindowMock(
          phase: PreviewPhase.failed,
          status: const ServerStatus.stopped('Database error'),
          stack: const StackStatus(
            server: StackPart(StackPartState.down, 'Stopped'),
            database: StackPart(StackPartState.down, 'Damaged'),
            app: StackPart(StackPartState.down, 'Stopped'),
          ),
          process: FakeFullRestart(isStopped: true),
          database: FakeDatabaseRepair(databaseIsDamaged: true),
        ),
      );

      expect(find.text('Reset Database'), findsOneWidget);
      expect(find.text('Try Again'), findsNothing);
      expect(inRow('stack-database', find.text('Damaged')), findsOneWidget);
      await unmount(tester);
    });
  });

  group('the panel', () {
    testWidgets('names the project in its title row', (tester) async {
      await pump(tester, const StudioWindowMock());

      expect(find.byKey(const ValueKey('panel-title')), findsOneWidget);
      expect(find.byKey(const ValueKey('panel-drag-area')), findsOneWidget);
      expect(find.byKey(const ValueKey('device-drag-area')), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('the restarts and the logs toggle sit under the title row', (
      tester,
    ) async {
      await pump(tester, const StudioWindowMock());

      final header = find.byKey(const ValueKey('panel-drag-area'));
      final headerBottom = tester.getRect(header).bottom;
      for (final label in ['Hot Restart', 'Full Restart', 'Show Logs']) {
        final button = find.bySemanticsLabel(label);
        expect(button, findsOneWidget, reason: label);
        expect(
          find.descendant(of: header, matching: button),
          findsNothing,
          reason: label,
        );
        expect(tester.getRect(button).top, greaterThan(headerBottom));
      }
      // The two restarts are one group, the logs another.
      expect(find.byType(PanelButtonGroup), findsNWidgets(2));
      await unmount(tester);
    });

    for (final (name, view) in [
      ('beside a phone', PreviewView.phonePortrait),
      (
        'under a landscape phone',
        const PreviewView(PreviewDevice.phone, PreviewOrientation.landscape),
      ),
      ('docked', PreviewView.desktop),
    ]) {
      testWidgets('$name, the logs replace the whole panel until toggled off', (
        tester,
      ) async {
        await pump(tester, StudioWindowMock(view: view));
        final panel = tester.getRect(find.byType(SidePanel));
        expect(find.byType(ServerLogView), findsNothing);

        await tester.tap(find.byKey(const ValueKey('logs-toggle')));
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byType(ServerLogView), findsOneWidget);
        expect(find.byType(StackStatusCard), findsNothing);
        expect(find.text('Publish to Cloud'), findsNothing);
        expect(find.text('Rotate Device'), findsNothing);
        // Nothing moved or grew to make room.
        expect(tester.getRect(find.byType(SidePanel)), panel);

        await tester.tap(find.byKey(const ValueKey('logs-toggle')));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(ServerLogView), findsNothing);
        expect(find.byType(StackStatusCard), findsOneWidget);
        await unmount(tester);
      });
    }

    testWidgets(
      'the desktop disables Rotate Device, and has no floating title',
      (tester) async {
        await pump(tester, const StudioWindowMock());
        expect(find.text('Rotate Device'), findsOneWidget);

        await tester.tap(find.text('Desktop'));
        await tester.pump(const Duration(milliseconds: 300));

        // Still there, disabled: the desktop has no orientation.
        expect(find.text('Rotate Device'), findsOneWidget);
        expect(
          tester
              .widget<UnaButton>(find.byKey(const ValueKey('rotate-device')))
              .onPressed,
          isNull,
        );
        // The theme keeps its place.
        expect(find.byKey(const ValueKey('preview-theme')), findsOneWidget);
        // Docked, the window's own title bar names the project, and moves it.
        expect(find.byKey(const ValueKey('panel-title')), findsNothing);
        expect(find.byKey(const ValueKey('panel-drag-area')), findsNothing);
        await unmount(tester);
      },
    );

    testWidgets('Rotate Device turns the phone, and back', (tester) async {
      await pump(tester, const StudioWindowMock());
      Rect panel() => tester.getRect(find.byType(SidePanel));
      expect(panel().height, greaterThan(panel().width));

      await tester.tap(find.text('Rotate Device'));
      await tester.pump(const Duration(milliseconds: 300));
      // Under the landscape phone the panel is wider than tall.
      expect(panel().width, greaterThan(panel().height));

      await tester.tap(find.text('Rotate Device'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(panel().height, greaterThan(panel().width));
      await unmount(tester);
    });

    testWidgets('under a landscape phone the two halves start level', (
      tester,
    ) async {
      await pump(
        tester,
        const StudioWindowMock(
          view: PreviewView(PreviewDevice.phone, PreviewOrientation.landscape),
        ),
      );
      final stack = tester.getRect(find.byType(StackStatusCard));
      final preview = tester.getRect(
        find
            .ancestor(
              of: find.text('Rotate Device'),
              matching: find.byType(UnaCard),
            )
            .first,
      );
      final publish = tester.getRect(
        find.ancestor(
          of: find.text('Publish to Cloud'),
          matching: find.byType(PublishToCloudButton),
        ),
      );
      // Publish to Cloud heads the right half, level with the stack, and
      // the preview card follows it.
      expect(publish.top, stack.top);
      expect(publish.left, greaterThan(stack.right));
      expect(preview.top, greaterThan(publish.bottom));
      // The panel is fitted to its taller half: nothing scrolls, and the
      // room under the preview card is the room over the stack.
      for (final scrollable in tester.stateList<ScrollableState>(
        find.descendant(
          of: find.byType(SidePanel),
          matching: find.byType(Scrollable),
        ),
      )) {
        expect(scrollable.position.maxScrollExtent, 0);
      }
      final panel = tester.getRect(find.byType(SidePanel));
      final rule = tester
          .getRect(
            find
                .descendant(
                  of: find.byType(SidePanel),
                  matching: find.byType(UnaDivider),
                )
                .at(1),
          )
          .bottom;
      expect(panel.bottom - preview.bottom, closeTo(stack.top - rule, 1));
      await unmount(tester);
    });

    testWidgets('Rotate Device is as tall as the segmented controls', (
      tester,
    ) async {
      await pump(tester, const StudioWindowMock());
      expect(
        tester.getRect(find.byKey(const ValueKey('rotate-device'))).height,
        tester.getRect(find.byKey(const ValueKey('preview-theme'))).height,
      );
      await unmount(tester);
    });

    testWidgets('a rule runs under the action row, and no Preview label', (
      tester,
    ) async {
      await pump(tester, const StudioWindowMock());
      expect(find.text('Preview'), findsNothing);
      final actions = tester.getRect(find.bySemanticsLabel('Hot Restart'));
      final rules = tester
          .widgetList<UnaDivider>(
            find.descendant(
              of: find.byType(SidePanel),
              matching: find.byType(UnaDivider),
            ),
          )
          .length;
      expect(rules, greaterThanOrEqualTo(2));
      expect(
        tester.getRect(find.byType(StackStatusCard)).top,
        greaterThan(actions.bottom),
      );
      await unmount(tester);
    });

    testWidgets('fits every arrangement without overflowing', (tester) async {
      const views = [
        PreviewView.phonePortrait,
        PreviewView(PreviewDevice.phone, PreviewOrientation.landscape),
        PreviewView(PreviewDevice.tablet, PreviewOrientation.portrait),
        PreviewView(PreviewDevice.tablet, PreviewOrientation.landscape),
        PreviewView.desktop,
      ];
      for (final view in views) {
        for (final logsOpen in [false, true]) {
          await pump(tester, StudioWindowMock(view: view, logsOpen: logsOpen));
          expect(tester.takeException(), isNull, reason: '$view, $logsOpen');
        }
      }
      await unmount(tester);
    });

    testWidgets('is dark in a light app', (tester) async {
      await pump(tester, const StudioWindowMock());
      Brightness at(Finder finder) =>
          UnaTheme.of(tester.element(finder)).brightness;
      // testApp is light: the window around the panel follows it.
      expect(at(find.byType(SidePanel)), Brightness.light);
      expect(at(find.byKey(const ValueKey('panel-title'))), Brightness.dark);
      expect(at(find.byType(StackStatusCard)), Brightness.dark);
      await unmount(tester);
    });

    testWidgets('the preview controls carry no tooltips', (tester) async {
      await pump(tester, const StudioWindowMock());
      for (final key in ['preview-theme', 'rotate-device']) {
        final control = find.byKey(ValueKey(key));
        expect(
          find.ancestor(of: control, matching: find.byType(UnaTooltip)),
          findsNothing,
          reason: key,
        );
        expect(
          find.descendant(of: control, matching: find.byType(UnaTooltip)),
          findsNothing,
          reason: key,
        );
      }
      await unmount(tester);
    });

    group('on Windows', () {
      Future<void> pumpOnWindows(WidgetTester tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        await pump(tester, const StudioWindowMock());
      }

      testWidgets('minimizing sits beside the way back, the window buttons '
          'at the end', (tester) async {
        await pumpOnWindows(tester);
        try {
          final back = tester.getRect(find.bySemanticsLabel('Close project'));
          final toggle = tester.getRect(
            find.byKey(const ValueKey('panel-toggle')),
          );
          final title = tester.getRect(
            find.byKey(const ValueKey('panel-title')),
          );
          final minimize = tester.getRect(find.bySemanticsLabel('Minimize'));
          final panel = tester.getRect(find.byType(SidePanel));
          expect(toggle.left, greaterThan(back.right));
          expect(title.left, greaterThan(toggle.right));
          expect(minimize.left, greaterThan(title.right));
          // No room is kept at the start for buttons that are at the end:
          // the back button is inset as far as the close button.
          final close = tester.getRect(find.bySemanticsLabel('Close'));
          expect(back.left - panel.left, closeTo(panel.right - close.right, 2));
          // The window's own buttons explain themselves, as on any window.
          expect(
            find.descendant(
              of: find.byType(WindowButtons),
              matching: find.byType(UnaTooltip),
            ),
            findsNothing,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
        await unmount(tester);
      });

      testWidgets('the preview controls stand on the panel, with no card', (
        tester,
      ) async {
        await pumpOnWindows(tester);
        try {
          expect(
            find.ancestor(
              of: find.text('Rotate Device'),
              matching: find.byType(UnaCard),
            ),
            findsNothing,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
        await unmount(tester);
      });
    });
  });

  group('the minimized panel', () {
    double panelWidth(WidgetTester tester) =>
        tester.getRect(find.byType(SidePanel)).width;

    testWidgets('its button turns the panel into a column of icons, and back', (
      tester,
    ) async {
      await pump(tester, const StudioWindowMock());
      expect(find.byType(StackStatusCard), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('panel-toggle')));
      await tester.pump(const Duration(milliseconds: 300));

      expect(panelWidth(tester), kSlimPanelExtent);
      expect(find.byType(StackStatusCard), findsNothing);
      expect(
        tester.widget<FloatingSurface>(find.byType(FloatingSurface)).pill,
        isTrue,
      );
      expect(find.byType(StackStatusIcons), findsOneWidget);
      // The rest as icons: the restarts, the logs and the preview's
      // controls.
      for (final key in [
        'logs-toggle',
        'slim-device-phone',
        'slim-device-tablet',
        'slim-device-desktop',
        'slim-rotate-device',
        'slim-theme-light',
        'slim-theme-dark',
      ]) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
      }
      expect(find.bySemanticsLabel('Hot Restart'), findsOneWidget);
      expect(find.bySemanticsLabel('Full Restart'), findsOneWidget);
      // No text: the project's name is in the back button's tooltip.
      expect(find.byKey(const ValueKey('panel-title')), findsNothing);
      // The full panel carries the window's buttons, the rules, Open in and
      // Publish to Cloud.
      expect(find.byType(WindowButtons), findsNothing);
      expect(find.byType(PublishToCloudButton), findsNothing);
      expect(find.byType(UnaDivider), findsNothing);
      expect(find.byType(OpenInEditorButtons), findsNothing);
      // The stack's parts are cards, the light under the icon.
      for (final part in ['server', 'database', 'app']) {
        final card = find.byKey(ValueKey('stack-icon-$part'));
        final icon = tester.getRect(
          find.descendant(of: card, matching: find.byType(ListRowIcon)),
        );
        final light = tester.getRect(
          find.descendant(of: card, matching: find.byType(StackLight)),
        );
        expect(light.top, greaterThanOrEqualTo(icon.bottom), reason: part);
        expect(light.center.dx, closeTo(icon.center.dx, 1), reason: part);
        expect(
          find.descendant(of: card, matching: find.byType(UnaCard)),
          findsOneWidget,
        );
      }

      await tester.tap(find.byKey(const ValueKey('panel-toggle')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(StackStatusCard), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('its tooltips open to the right of the column', (tester) async {
      await pump(tester, const StudioWindowMock(panelCollapsed: true));
      final toggle = find.byKey(const ValueKey('panel-toggle'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await tester.pump();
      await mouse.moveTo(tester.getCenter(toggle));
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final bubble = tester.getRect(find.text('Expand panel'));
      final button = tester.getRect(toggle);
      expect(bubble.left, greaterThan(button.right));
      expect(bubble.center.dy, closeTo(button.center.dy, 4));
      await mouse.moveTo(Offset.zero);
      await unmount(tester);
    });

    testWidgets('its device and theme icons work', (tester) async {
      await pump(tester, const StudioWindowMock(panelCollapsed: true));
      await tester.tap(find.byKey(const ValueKey('slim-rotate-device')));
      await tester.pump(const Duration(milliseconds: 300));
      // A landscape phone: the strip is a row under it.
      expect(tester.getRect(find.byType(SidePanel)).height, kSlimPanelExtent);

      await tester.tap(find.byKey(const ValueKey('slim-device-desktop')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(panelWidth(tester), kSlimPanelExtent);
      // The desktop has no orientation.
      expect(
        tester
            .widget<UnaIconButton>(
              find.descendant(
                of: find.byKey(const ValueKey('slim-rotate-device')),
                matching: find.byType(UnaIconButton),
              ),
            )
            .onPressed,
        isNull,
      );
      await unmount(tester);
    });

    testWidgets('opening the logs brings the full panel back', (tester) async {
      await pump(tester, const StudioWindowMock(panelCollapsed: true));
      await tester.tap(find.byKey(const ValueKey('logs-toggle')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(panelWidth(tester), kFloatingPanelExtent);
      expect(find.byType(ServerLogView), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('fits a landscape phone and the desktop without scrolling', (
      tester,
    ) async {
      for (final view in [
        PreviewView.phonePortrait,
        const PreviewView(PreviewDevice.phone, PreviewOrientation.landscape),
        const PreviewView(PreviewDevice.tablet, PreviewOrientation.portrait),
        PreviewView.desktop,
      ]) {
        await pump(tester, StudioWindowMock(view: view, panelCollapsed: true));
        for (final scrollable in tester.stateList<ScrollableState>(
          find.descendant(
            of: find.byType(SidePanel),
            matching: find.byType(Scrollable),
          ),
        )) {
          expect(scrollable.position.maxScrollExtent, 0, reason: '$view');
        }
        await unmount(tester);
      }
    });
  });
}
