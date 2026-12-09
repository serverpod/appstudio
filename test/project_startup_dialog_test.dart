import 'package:appstudio/process/project_ready_view.dart';
import 'package:appstudio/ui/project_startup_dialog.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:una/una.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/una_test_app.dart';

/// A project that is still compiling until the test says otherwise.
class _FakeProcess extends ChangeNotifier implements ProjectReadyView {
  bool _ready = false;

  @override
  bool get projectIsReady => _ready;

  void markReady() {
    _ready = true;
    notifyListeners();
  }
}

/// The notice is the only warning that a first start takes minutes, and its
/// "don't show again" is a one-way door: if the preference is written when the
/// box was never ticked, the explanation is gone for good and the wait looks
/// like a hang. Both directions are covered here.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Pumps a host that opens the notice as soon as it is mounted, the way
  /// opening a project does.
  Future<void> pumpAndOpen(WidgetTester tester, [_FakeProcess? process]) async {
    await tester.pumpWidget(
      testApp(
        Builder(
          builder: (context) => UnaButton(
            onPressed: () => maybeShowProjectStartupNotice(
              context,
              process: process ?? _FakeProcess(),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows on a fresh install and explains the wait', (tester) async {
    await pumpAndOpen(tester);

    expect(find.byType(ProjectStartupDialog), findsOneWidget);
    expect(find.textContaining('minute or two'), findsOneWidget);
    expect(find.text('Prompt Generator'), findsOneWidget);
  });

  testWidgets('dismissing alone does not silence it', (tester) async {
    await pumpAndOpen(tester);
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();

    expect(find.byType(ProjectStartupDialog), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('project.startup_notice_dismissed'), isNull);
  });

  testWidgets('ticking the box then dismissing silences it', (tester) async {
    await pumpAndOpen(tester);
    await tester.tap(find.text("Don't show this again"));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('project.startup_notice_dismissed'), isTrue);
  });

  testWidgets('closes itself once the project is up', (tester) async {
    final process = _FakeProcess();
    await pumpAndOpen(tester, process);
    expect(find.byType(ProjectStartupDialog), findsOneWidget);

    process.markReady();
    await tester.pumpAndSettle();

    // The wait it describes is over, and the "has started" notice follows it.
    expect(find.byType(ProjectStartupDialog), findsNothing);
  });

  testWidgets('a self-close carries the ticked box with it', (tester) async {
    final process = _FakeProcess();
    await pumpAndOpen(tester, process);
    await tester.tap(find.text("Don't show this again"));
    await tester.pumpAndSettle();

    process.markReady();
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('project.startup_notice_dismissed'), isTrue);
  });

  testWidgets('the Prompt Generator opens in the browser and leaves the notice '
      'up', (tester) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      testApp(
        ProjectStartupDialog(
          process: _FakeProcess(),
          openLink: (url) async => opened.add(url),
        ),
      ),
    );
    await tester.tap(find.text('Prompt Generator'));
    await tester.pumpAndSettle();

    expect(opened, [Uri.parse('https://serverpod.dev/start-prompt')]);
    // The wait is not over, so the notice stays until the project is up.
    expect(find.byType(ProjectStartupDialog), findsOneWidget);
  });

  testWidgets('stays silent once dismissed', (tester) async {
    SharedPreferences.setMockInitialValues({
      'project.startup_notice_dismissed': true,
    });
    await pumpAndOpen(tester);

    expect(find.byType(ProjectStartupDialog), findsNothing);
  });
}
