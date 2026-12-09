import 'package:appstudio/agent/agent_controller.dart';
import 'package:appstudio/platform/host_platform.dart';
import 'package:appstudio/platform/linux/desktop_integration.dart';
import 'package:appstudio/platform/windows_app_menu.dart';
import 'package:appstudio/process/serverpod_process.dart';
import 'package:appstudio/session/project_session.dart';
import 'package:appstudio/theme/theme_controller.dart';
import 'package:appstudio/ui/server_log/log_view_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/toolchain_support.dart';
import '../support/una_test_app.dart';

/// The menu strip and its `Ctrl` shortcuts. It is plain Flutter, so unlike the
/// macOS menu it runs on any host.
void main() {
  late LogViewController logView;
  late ServerpodProcessController process;
  late ProjectSession session;
  late AgentController agent;
  var newProjects = 0;
  var migrations = 0;
  var canOpenProjects = true;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    newProjects = 0;
    migrations = 0;
    canOpenProjects = true;
    final toolchains = await emptyToolchainController();
    session = ProjectSession();
    process = ServerpodProcessController(
      toolchains: toolchains,
      session: session,
      dependencies: (_, _, _) async {},
    );
    agent = AgentController(
      toolchains: toolchains,
      session: session,
      process: process,
    );
    logView = LogViewController();
  });

  tearDown(() => process.dispose());

  Future<void> pumpMenu(
    WidgetTester tester, {
    ChangeNotifier? changes,
    bool Function()? stripHidden,
    Widget child = const SizedBox.expand(),
    HostPlatform host = HostPlatform.windows,
    DesktopIntegrationStatus? desktopIntegration,
  }) async {
    await tester.pumpWidget(
      testApp(
        WindowsAppMenuBar(
          session: session,
          process: process,
          agent: agent,
          themeController: ThemeController(),
          logView: logView,
          onNewProject: () => newProjects++,
          onCheckForUpdates: () {},
          onUninstall: () {},
          onAbout: () {},
          canCheckForUpdates: () => false,
          updatesUnavailableReason: () => null,
          onSetAutomaticUpdates: (_) {},
          automaticUpdatesEnabled: () => false,
          canOpenProjects: () => canOpenProjects,
          onCreateAndApplyMigrations: () => migrations++,
          onCreateRepairMigration: () {},
          changes: changes ?? ChangeNotifier(),
          stripHidden: stripHidden,
          host: host,
          desktopIntegrationStatus: desktopIntegration == null
              ? null
              : () => desktopIntegration,
          onAddToApplications: () {},
          onRemoveFromApplications: () {},
          child: child,
        ),
      ),
    );
  }

  Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  testWidgets('the menus in the Windows order', (tester) async {
    await pumpMenu(tester);

    for (final title in ['File', 'View', 'Server', 'Logs', 'Help']) {
      expect(find.text(title), findsOneWidget);
    }
    final x = [
      for (final title in ['File', 'View', 'Server', 'Logs', 'Help'])
        tester.getTopLeft(find.text(title)).dx,
    ];
    expect(x, [...x]..sort());
  });

  testWidgets('Ctrl+N opens the New Project screen', (tester) async {
    await pumpMenu(tester);

    await ctrl(tester, LogicalKeyboardKey.keyN);

    expect(newProjects, 1);
  });

  testWidgets('no New Project while setup owns the screen', (tester) async {
    canOpenProjects = false;
    await pumpMenu(tester);

    await ctrl(tester, LogicalKeyboardKey.keyN);

    expect(newProjects, 0);
  });

  testWidgets('Ctrl+M does nothing with no server to migrate', (tester) async {
    await pumpMenu(tester);

    await ctrl(tester, LogicalKeyboardKey.keyM);

    expect(migrations, 0);
  });

  testWidgets('Ctrl+L needs a project to show the logs of', (tester) async {
    await pumpMenu(tester);

    await ctrl(tester, LogicalKeyboardKey.keyL);

    expect(logView.visible, isFalse);
  });

  testWidgets('a key without Ctrl is left alone', (tester) async {
    await pumpMenu(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pump();

    expect(newProjects, 0);
  });

  testWidgets('a hidden strip keeps its shortcuts and the app under it', (
    tester,
  ) async {
    final changes = ChangeNotifier();
    var hidden = false;
    final counter = GlobalKey<_CounterState>();
    await pumpMenu(
      tester,
      changes: changes,
      stripHidden: () => hidden,
      child: _Counter(key: counter),
    );
    counter.currentState!.count = 7;

    hidden = true;
    changes.notifyListeners();
    await tester.pump();

    expect(find.text('File'), findsNothing);
    // The app under the strip was not rebuilt from scratch: the preview's
    // webview must survive the swap.
    expect(counter.currentState!.count, 7);
    await ctrl(tester, LogicalKeyboardKey.keyN);
    expect(newProjects, 1);

    hidden = false;
    changes.notifyListeners();
    await tester.pump();
    expect(find.text('File'), findsOneWidget);
    expect(counter.currentState!.count, 7);
  });

  Future<void> openMenu(WidgetTester tester, String title) async {
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
  }

  testWidgets('Windows quits with Exit on Alt+F4', (tester) async {
    await pumpMenu(tester);

    await openMenu(tester, 'File');

    expect(find.text('Exit'), findsOneWidget);
    expect(find.text('Alt+F4'), findsOneWidget);
    expect(find.text('Quit'), findsNothing);
  });

  testWidgets('Linux quits with Quit on Ctrl+Q', (tester) async {
    await pumpMenu(tester, host: HostPlatform.linux);

    await openMenu(tester, 'File');

    expect(find.text('Quit'), findsOneWidget);
    expect(find.text('Ctrl+Q'), findsOneWidget);
    expect(find.text('Exit'), findsNothing);
  });

  testWidgets('Windows offers Uninstall', (tester) async {
    await pumpMenu(tester);

    await openMenu(tester, 'Help');

    expect(find.text('Uninstall App Studio...'), findsOneWidget);
  });

  testWidgets('Linux offers no Uninstall until it knows Linux\'s folders', (
    tester,
  ) async {
    await pumpMenu(tester, host: HostPlatform.linux);

    await openMenu(tester, 'Help');

    expect(find.text('About App Studio'), findsOneWidget);
    expect(find.text('Uninstall App Studio...'), findsNothing);
  });

  testWidgets('Linux offers Add to Applications for an AppImage nobody added', (
    tester,
  ) async {
    await pumpMenu(
      tester,
      host: HostPlatform.linux,
      desktopIntegration: DesktopIntegrationStatus.notAdded,
    );

    await openMenu(tester, 'Help');

    expect(find.text('Add to Applications...'), findsOneWidget);
    expect(find.text('Remove from Applications...'), findsNothing);
  });

  testWidgets(
    'Linux offers Remove from Applications once App Studio added it',
    (tester) async {
      await pumpMenu(
        tester,
        host: HostPlatform.linux,
        desktopIntegration: DesktopIntegrationStatus.addedByAppStudio,
      );

      await openMenu(tester, 'Help');

      expect(find.text('Remove from Applications...'), findsOneWidget);
      expect(find.text('Add to Applications...'), findsNothing);
    },
  );

  testWidgets('neither item shows where another tool or no AppImage is', (
    tester,
  ) async {
    for (final status in [
      DesktopIntegrationStatus.managedByOther,
      DesktopIntegrationStatus.unavailable,
    ]) {
      await pumpMenu(
        tester,
        host: HostPlatform.linux,
        desktopIntegration: status,
      );

      await openMenu(tester, 'Help');

      expect(find.text('Add to Applications...'), findsNothing);
      expect(find.text('Remove from Applications...'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Windows never offers either item', (tester) async {
    await pumpMenu(
      tester,
      desktopIntegration: DesktopIntegrationStatus.notAdded,
    );

    await openMenu(tester, 'Help');

    expect(find.text('Add to Applications...'), findsNothing);
  });

  testWidgets('Linux binds the same Ctrl shortcuts', (tester) async {
    await pumpMenu(tester, host: HostPlatform.linux);

    await ctrl(tester, LogicalKeyboardKey.keyN);

    expect(newProjects, 1);
  });

  testWidgets('the shortcuts go with the menu', (tester) async {
    await pumpMenu(tester);
    await tester.pumpWidget(const SizedBox());

    await ctrl(tester, LogicalKeyboardKey.keyN);

    expect(newProjects, 0);
  });
}

class _Counter extends StatefulWidget {
  const _Counter({super.key});

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int count = 0;

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
