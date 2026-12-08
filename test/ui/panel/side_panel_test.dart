import 'package:appstudio/preview/preview_device.dart';
import 'package:appstudio/preview/preview_phase.dart';
import 'package:appstudio/runner/server_status.dart';
import 'package:appstudio/ui/panel/stack_status_card.dart';
import 'package:appstudio/ui/server_log/server_log_view.dart';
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
      await unmount(tester);
    });

    testWidgets('launching the app: the server and database are up',
        (tester) async {
      await pump(
        tester,
        const StudioWindowMock(phase: PreviewPhase.connecting),
      );

      StackPartState stateOf(String row) => tester
          .widget<StackLight>(inRow(row, find.byType(StackLight)))
          .state;
      expect(stateOf('stack-server'), StackPartState.up);
      expect(stateOf('stack-database'), StackPartState.up);
      expect(stateOf('stack-app'), StackPartState.busy);
      expect(inRow('stack-app', find.byType(UnaSpinner)), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('stopped: a way to the logs and a way back up',
        (tester) async {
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
      expect(
        inRow('stack-database', find.text('Damaged')),
        findsOneWidget,
      );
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

    testWidgets('beside a phone, the logs open beside the controls',
        (tester) async {
      await pump(tester, const StudioWindowMock());
      expect(find.byType(ServerLogView), findsNothing);
      final device = tester.getRect(find.byType(StackStatusCard));

      await tester.tap(find.text('Show Logs'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ServerLogView), findsOneWidget);
      expect(find.text('Hot Restart'), findsOneWidget);
      expect(find.text('Hide Logs'), findsOneWidget);
      // The window grew by the log, on the panel's left; the controls kept
      // their width.
      expect(tester.getRect(find.byType(StackStatusCard)).width, device.width);
      await unmount(tester);
    });

    testWidgets('under a landscape phone, the log takes the panel',
        (tester) async {
      await pump(
        tester,
        const StudioWindowMock(
          view: PreviewView(PreviewDevice.phone, PreviewOrientation.landscape),
        ),
      );
      expect(find.text('Hot Restart'), findsOneWidget);

      await tester.tap(find.text('Show Logs'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ServerLogView), findsOneWidget);
      expect(find.text('Hot Restart'), findsNothing);
      expect(find.byType(StackStatusCard), findsNothing);
      await unmount(tester);
    });

    testWidgets('the desktop has no orientation, and no floating title',
        (tester) async {
      await pump(tester, const StudioWindowMock());
      expect(find.text('Portrait'), findsOneWidget);

      await tester.tap(find.text('Desktop'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Portrait'), findsNothing);
      // Docked, the window's own title bar names the project, and moves it.
      expect(find.byKey(const ValueKey('panel-title')), findsNothing);
      expect(find.byKey(const ValueKey('panel-drag-area')), findsNothing);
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
  });
}
