import '../../widgetbook/fakes/tools.dart';
import 'package:appstudio/toolchain/install_plan.dart';
import 'package:appstudio/toolchain/tool_status.dart';
import 'package:appstudio/ui/toolchain/manage_tools_pane.dart';
import 'package:appstudio/widgets/command_block.dart';
import 'package:appstudio/widgets/error_banner.dart';
import 'package:appstudio/widgets/settings_table.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:una/una.dart';

import '../support/host_skips.dart';
import '../support/una_test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpPane(WidgetTester tester, FakeToolsView tools) async {
    await tester.pumpWidget(
      testApp(UnaScaffold(body: ManageToolsPane(toolchains: tools))),
    );
    await tester.pump();
  }

  testWidgets('a failed install shows why, and copies all of it', (
    tester,
  ) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );
    final failure = sampleInstallFailure;
    await pumpPane(
      tester,
      FakeToolsView(
        inventory: mixedInventory,
        installError: failure.message,
        installErrorLog: failure.detail,
        installErrorOutput: failure.output,
      ),
    );

    final banner = tester.widget<ErrorBanner>(find.byType(ErrorBanner));
    expect(banner.message, 'Serverpod could not be installed.');
    expect(banner.log, contains("Error: Can't have modifier 'final' here."));

    await tester.tap(
      find.descendant(
        of: find.byType(ErrorBanner),
        matching: find.byType(UnaIconButton),
      ),
    );
    await tester.pump();
    // The whole output, package list included, not just what is shown.
    expect(copied.single, contains('+ analyzer 9.0.0'));
    expect(copied.single, startsWith('Serverpod could not be installed.'));
  });

  testWidgets('lists every tool with its version and who installed it',
      (tester) async {
    await pumpPane(tester, FakeToolsView(inventory: completeInventory));

    expect(find.byType(SettingsTable), findsOneWidget);
    expect(find.text('Apple\'s command line tools'), findsOneWidget);
    expect(find.text('Flutter'), findsOneWidget);
    expect(find.text('3.47.5'), findsOneWidget);
    expect(find.text('4.0.3'), findsOneWidget);
    expect(find.text('App Studio'), findsNWidgets(2));
    expect(find.text('Native'), findsOneWidget);
  });

  testWidgets('a tool with nothing usable is Missing, with the version that '
      'would be installed', (tester) async {
    await pumpPane(
      tester,
      FakeToolsView(inventory: emptyInventory, plan: previewPlan),
    );

    expect(find.text('Missing'), findsNWidgets(3));
    expect(find.text('3.47.5'), findsOneWidget);
    expect(find.textContaining('3 tools are missing'), findsOneWidget);
  });

  testWidgets('an old copy shows what would replace it', (tester) async {
    await pumpPane(
      tester,
      FakeToolsView(inventory: mixedInventory, plan: previewPlan),
    );

    expect(find.text('3.4.1 → 4.0.3'), findsOneWidget);
    expect(find.text('Update needed'), findsOneWidget);
  });

  testWidgets('before the plan is known, an old copy shows its own version',
      (tester) async {
    await pumpPane(
      tester,
      FakeToolsView(inventory: mixedInventory, plan: InstallPlan.empty),
    );

    expect(find.text('3.4.1'), findsOneWidget);
  });

  testWidgets('a Flutter the user must update gets the command to run',
      (tester) async {
    await pumpPane(tester, FakeToolsView(inventory: manualUpdateInventory));

    expect(
      find.textContaining('App Studio needs >=3.47.0 on the stable channel'),
      findsOneWidget,
    );
    expect(find.byType(CommandBlock), findsOneWidget);
    expect(
      find.text('~/flutter/bin/flutter upgrade'),
      findsOneWidget,
    );
    // Not also the generic "missing" banner — the specific one says it all.
    expect(find.textContaining('is missing'), findsNothing);
  }, skip: macOSOnlyForNow); // Windows: Phase 3 (flutter.bat update command)

  testWidgets('a shell App Studio cannot edit gets the lines to add by hand',
      (tester) async {
    const line = r'export PATH="$HOME/develop/flutter/bin:$PATH"';
    await pumpPane(
      tester,
      FakeToolsView(
        inventory: completeInventory,
        manualPathLines: const [line],
      ),
    );

    expect(find.text('Add to your shell configuration'), findsOneWidget);
    expect(find.text(line), findsOneWidget);
  });

  testWidgets('says nothing about the shell in the ordinary case',
      (tester) async {
    await pumpPane(tester, FakeToolsView(inventory: completeInventory));

    expect(find.text('Add to your shell configuration'), findsNothing);
    expect(find.byType(CommandBlock), findsNothing);
  });

  testWidgets('renders with an inventory that could not be read',
      (tester) async {
    // `ToolchainController.create` falls back to an empty inventory when the
    // probe throws rather than refusing to launch — so this pane has to
    // survive it.
    await pumpPane(
      tester,
      FakeToolsView(
        inventory: ToolchainInventory(
          manifest: previewManifest,
          tools: const {},
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(SettingsTable), findsOneWidget);
  });

  testWidgets('offers no per-tool removal', (tester) async {
    // Removing a tool is part of uninstalling App Studio, where the user sees
    // what else it would break.
    await pumpPane(tester, FakeToolsView(inventory: completeInventory));

    expect(find.textContaining('Uninstall'), findsNothing);
    expect(find.text('Update All'), findsNothing);
  });
}
