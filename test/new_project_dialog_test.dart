import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:appstudio/toolchain/toolchain_controller.dart';
import 'support/toolchain_support.dart';
import 'support/una_test_app.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:una/una.dart';

import 'package:appstudio/process/project_creator.dart';
import 'package:appstudio/session/project_session.dart';
import 'package:appstudio/ui/new_project_dialog.dart';
import 'package:appstudio/util/pretty_path.dart';
import 'package:appstudio/widgets/error_banner.dart';

import '../widgetbook/fakes/project.dart';

/// Existing directory the dialog can offer as the default location.
final String _location = Directory.systemTemp
    .createTempSync('appstudio_new_project')
    .path;

Future<void> _pumpDialog(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({'new_project_directory': _location});
  late final ProjectSession session;
  late final ToolchainController toolchains;
  // File and process I/O does not complete under the fake async of pumpWidget.
  await tester.runAsync(() async {
    session = ProjectSession();
    await session.loadRecents();
    toolchains = await emptyToolchainController();
  });

  await tester.pumpWidget(
    testApp(
      UnaScaffold(
        body: NewProjectDialog(
          actions: SessionNewProjectView(
            toolchains: toolchains,
            session: session,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('cancel goes back to the screen that opened it', (tester) async {
    SharedPreferences.setMockInitialValues({
      'new_project_directory': _location,
    });
    late final ProjectSession session;
    late final ToolchainController toolchains;
    await tester.runAsync(() async {
      session = ProjectSession();
      await session.loadRecents();
      toolchains = await emptyToolchainController();
    });

    await tester.pumpWidget(
      testApp(
        Builder(
          builder: (context) => UnaScaffold(
            body: Center(
              child: UnaButton(
                onPressed: () => showNewProjectScreen(
                  context,
                  toolchains: toolchains,
                  session: session,
                ),
                child: const Text('Open it'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open it'));
    await tester.pumpAndSettle();
    expect(find.byType(NewProjectDialog), findsOneWidget);
    // A screen, not a dialog: there is no barrier to dismiss it with.
    expect(find.byType(ModalBarrier).hitTestable(), findsNothing);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(NewProjectDialog), findsNothing);
    expect(find.text('Open it'), findsOneWidget);
  });

  testWidgets('a route refusing to pop still yields to popUntil', (
    tester,
  ) async {
    // `_clearPushedRoutes` in main.dart leans on this. The New Project
    // screen refuses to pop while the CLI is running, and a swap of the root
    // screen — uninstalling, most of all — has to clear it regardless.
    await tester.pumpWidget(
      testApp(
        Builder(
          builder: (context) => UnaButton(
            onPressed: () => Navigator.of(context).push(
              UnaPageRoute<void>(
                builder: (_) => const PopScope(
                  canPop: false,
                  child: UnaScaffold(body: Text('pushed')),
                ),
              ),
            ),
            child: const Text('push'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('push'));
    await tester.pumpAndSettle();
    expect(find.text('pushed'), findsOneWidget);

    tester
        .state<NavigatorState>(find.byType(Navigator))
        .popUntil((route) => route.isFirst);
    await tester.pumpAndSettle();
    expect(find.text('pushed'), findsNothing);
  });

  testWidgets('fits the small pre-project window', (tester) async {
    // The New Project page shares the start page's small window, so the form,
    // its name error and the buttons have to fit there without overflowing.
    tester.view.physicalSize = const Size(720, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      testApp(
        NewProjectScreen(
          actions: FakeNewProject(),
          initialName: '2app',
          initialIde: IdeIntegration.cursor,
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('New project'), findsOneWidget);
    expect(find.text('Start the name with a letter.'), findsOneWidget);
    // Create is disabled here (the name is wrong), so it is checked by where
    // it is drawn rather than by hit testing.
    final window = Offset.zero & const Size(720, 480);
    for (final label in ['Create', 'Cancel']) {
      final rect = tester.getRect(find.widgetWithText(UnaButton, label));
      expect(window.contains(rect.bottomRight), isTrue, reason: label);
    }
  });

  testWidgets('rejects names that cannot be Dart packages', (tester) async {
    await _pumpDialog(tester);

    await tester.enterText(find.byType(UnaTextField).first, '2My-App');
    await tester.pump();

    // Uppercase and separators are folded away as the user types.
    expect(find.text('2myapp'), findsOneWidget);
    expect(find.text('Start the name with a letter.'), findsOneWidget);
  });

  testWidgets('shows the location in a read-only field', (tester) async {
    await _pumpDialog(tester);

    final location = tester.widget<UnaTextField>(
      find.byType(UnaTextField).last,
    );
    expect(location.readOnly, isTrue);
    expect(location.controller?.text, prettyPath(_location));
  });

  testWidgets('every editor is offered, none preselected', (tester) async {
    await _pumpDialog(tester);

    for (final ide in IdeIntegration.values) {
      expect(find.text(ide.label), findsOneWidget);
      final radio = tester.widget<UnaRadio<IdeIntegration>>(
        find.ancestor(
          of: find.text(ide.label),
          matching: find.byType(UnaRadio<IdeIntegration>),
        ),
      );
      expect(radio.value, ide, reason: ide.label);
      expect(radio.enabled, isTrue, reason: ide.label);
    }
    // Radios, so the empty answer cannot be expressed. That is what makes
    // picking one mandatory without a prompt raised after the fact.
    expect(find.byType(UnaCheckbox), findsNothing);
  });

  testWidgets('create waits for a name *and* an editor', (tester) async {
    // Picking an editor is mandatory. A disabled Create beside an unanswered
    // question replaced the "No external editor selected" prompt, which could
    // only be raised after the user had already committed.
    await _pumpDialog(tester);

    UnaButton createButton() => tester.widget<UnaButton>(
      find.ancestor(of: find.text('Create'), matching: find.byType(UnaButton)),
    );

    expect(createButton().onPressed, isNull);

    // A valid name is not enough on its own.
    await tester.enterText(find.byType(UnaTextField).first, 'my_app');
    await tester.pump();
    expect(createButton().onPressed, isNull);

    await tester.tap(find.text('Cursor'));
    await tester.pump();
    expect(createButton().onPressed, isNotNull);

    // And the name still has to hold up.
    await tester.enterText(find.byType(UnaTextField).first, '2app');
    await tester.pump();
    expect(createButton().onPressed, isNull);
  });

  testWidgets('a name and an editor creates, with nothing to confirm', (
    tester,
  ) async {
    await _pumpDialog(tester);

    await tester.enterText(find.byType(UnaTextField).first, 'my_app');
    await tester.tap(find.text('Cursor'));
    await tester.pump();
    await tester.tap(find.widgetWithText(UnaButton, 'Create'));
    // Fixed pumps, not pumpAndSettle: once creation starts `UnaProgressBar`
    // animates forever and settling never completes.
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Creating my_app'), findsOneWidget);
    // Nothing can reach the empty answer now, so there is nothing left to ask.
    expect(find.text('No external editor selected'), findsNothing);
  });

  testWidgets('a crashed CLI shows its exception, and copies all of it', (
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
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      testApp(
        UnaScaffold(
          body: NewProjectDialog(
            actions: FakeNewProject(outcome: CreateOutcome.crashes),
            initialName: 'bookshelf',
            initialIde: IdeIntegration.cursor,
            createOnOpen: true,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // The line that says what went wrong, not the first line of "Yikes".
    expect(
      find.text(
        'Exception: Error while parsing pubspec file: '
        '/Users/someone/lab/dart/pubspec.yaml: '
        "Instance of '_WrappedYamlException'",
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Yikes'), findsNothing);

    await tester.tap(
      find.descendant(
        of: find.byType(ErrorBanner),
        matching: find.byType(UnaIconButton),
      ),
    );
    await tester.pump();
    expect(copied.single, contains('Yikes!'));
    expect(copied.single, contains('#11     main'));

    // The form is still the form: the name field takes typing, and doing so
    // clears the failure.
    await tester.enterText(find.byType(UnaTextField).first, 'bookshelf2');
    await tester.pump();
    expect(find.byType(ErrorBanner), findsNothing);
  });
}
