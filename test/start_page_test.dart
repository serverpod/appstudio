import 'package:appstudio/session/project_session.dart';
import 'package:appstudio/ui/landing_scaffold.dart';
import 'package:appstudio/ui/start_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:una/una.dart';

import 'support/una_test_app.dart';

/// The start page shows a shortcut, not a history, and follows the app's
/// theme now that it is a plain window rather than a branded backdrop.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<ProjectSession> sessionWith(List<String> recents) async {
    SharedPreferences.setMockInitialValues({'recent_projects': recents});
    final session = ProjectSession();
    await session.loadRecents();
    return session;
  }

  Future<void> pump(
    WidgetTester tester,
    ProjectSession session, {
    Brightness brightness = Brightness.light,
  }) async {
    // App Studio's start window.
    tester.view.physicalSize = const Size(720, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testApp(
        StartPage(session: session, onNewProject: () {}),
        brightness: brightness,
      ),
    );
    await tester.pump();
  }

  testWidgets('follows the app theme', (tester) async {
    for (final brightness in Brightness.values) {
      await pump(tester, await sessionWith([]), brightness: brightness);
      final context = tester.element(find.text('New Project'));
      expect(UnaTheme.of(context).brightness, brightness);
    }
  });

  testWidgets('shows at most five recent projects', (tester) async {
    // More than the cap: `ProjectSession` trims as it records, but a list
    // written by an older build is read back whole, and the page is the only
    // thing standing between that and a wall of rows.
    await pump(
      tester,
      await sessionWith([for (var i = 0; i < 8; i++) '/tmp/project_$i']),
    );

    expect(find.text('project_0'), findsOneWidget);
    expect(find.text('project_4'), findsOneWidget);
    expect(find.text('project_5'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('says so when there are no recent projects', (tester) async {
    await pump(tester, await sessionWith([]));

    expect(find.text('Clear Recent Projects'), findsNothing);
    expect(find.text('No recent projects'), findsOneWidget);
    expect(find.text('New Project'), findsOneWidget);
    expect(find.text('Open Project'), findsOneWidget);
  });

  for (final (name, recents) in [
    ('with recent projects', ['/tmp/alpha', '/tmp/beta']),
    ('with none', <String>[]),
  ]) {
    testWidgets('$name, the list fills the height, level with New Project', (
      tester,
    ) async {
      await pump(tester, await sessionWith(recents));

      final list = tester.getRect(
        find.byKey(const ValueKey('recent-projects')),
      );
      final button = tester.getRect(find.byKey(const ValueKey('new-project')));
      expect(list.top, button.top);
      // Down to the page's bottom margin: no more than a margin's worth of
      // room under it in the 480-point window.
      expect(480 - list.bottom, lessThanOrEqualTo(32));
      // Logo and headline above the list, with room between them.
      final headline = tester.getRect(
        find.byKey(const ValueKey('start-headline')),
      );
      expect(list.top - headline.bottom, greaterThanOrEqualTo(16));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('sits on the brand picture, with white on it', (tester) async {
    for (final brightness in Brightness.values) {
      await pump(tester, await sessionWith([]), brightness: brightness);
      expect(find.byType(LandingBackground), findsOneWidget);
      final headline = tester.widget<Text>(
        find.byKey(const ValueKey('start-headline')),
      );
      expect(headline.style?.color, kOnLandingBackground);
      final newProject = tester.widget<UnaButton>(
        find.byKey(const ValueKey('new-project')),
      );
      expect(newProject.style?.backgroundColor, kOnLandingBackground);
      final openProject = tester.widget<UnaButton>(
        find.byKey(const ValueKey('open-project')),
      );
      expect(openProject.style?.backgroundColor, kOnLandingBackground);
      // The recent projects card is opaque white in both themes.
      final card = tester.widget<UnaCard>(
        find.byKey(const ValueKey('recent-projects')),
      );
      expect(card.style?.backgroundColor, const Color(0xFFFFFFFF));
      expect(
        UnaTheme.of(tester.element(find.text('No recent projects'))).brightness,
        Brightness.light,
      );
    }
  });

  testWidgets('no ellipses on the two ways in', (tester) async {
    await pump(tester, await sessionWith([]));
    expect(find.textContaining('…'), findsNothing);
  });
}
