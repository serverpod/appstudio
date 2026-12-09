import 'package:appstudio/platform/system_requirements.dart';
import 'package:appstudio/ui/system_requirements_screen.dart';
import 'package:appstudio/widgets/app_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:una/una.dart';

import '../../widgetbook/fakes/project.dart';
import '../support/una_test_app.dart';

void main() {
  const title = 'App Studio is unlikely to run on this computer';
  const both = [
    RequirementShortfall.memory(foundGb: 8),
    RequirementShortfall.processor(foundCores: 4),
  ];

  Future<void> pump(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(testApp(home));
    await tester.pumpAndSettle();
  }

  group('the dialog', () {
    Future<List<Object?>> pumpDialog(
      WidgetTester tester, {
      List<RequirementShortfall> shortfalls = both,
      VoidCallback? onQuit,
    }) async {
      final results = <Object?>[];
      await pump(
        tester,
        Builder(
          builder: (context) => Center(
            child: UnaButton(
              onPressed: () async => results.add(
                await showAppDialog<bool>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => SystemRequirementsDialog(
                    shortfalls: shortfalls,
                    onQuit: onQuit ?? () {},
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return results;
    }

    testWidgets('says what the computer has against what is needed',
        (tester) async {
      await pumpDialog(tester);

      expect(find.text(title), findsOneWidget);
      for (final text in const [
        'Memory',
        '8 GB',
        '16 GB needed',
        'Processor',
        '4 cores',
        '8 cores needed',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('lists only what falls short', (tester) async {
      await pumpDialog(
        tester,
        shortfalls: const [RequirementShortfall.memory(foundGb: 12)],
      );

      expect(find.text('12 GB'), findsOneWidget);
      expect(find.text('Processor'), findsNothing);
    });

    testWidgets('Quit is on the right of Try Anyway', (tester) async {
      await pumpDialog(tester);

      expect(
        tester.getCenter(find.text('Quit')).dx,
        greaterThan(tester.getCenter(find.text('Try Anyway')).dx),
      );
    });

    testWidgets('Try Anyway answers yes', (tester) async {
      final results = await pumpDialog(tester);

      await tester.tap(find.text('Try Anyway'));
      await tester.pumpAndSettle();

      expect(results, [true]);
      expect(find.text(title), findsNothing);
    });

    testWidgets('Quit quits, and nothing else', (tester) async {
      var quits = 0;
      final results = await pumpDialog(tester, onQuit: () => quits++);

      await tester.tap(find.text('Quit'));
      await tester.pumpAndSettle();

      expect(quits, 1);
      expect(results, isEmpty);
    });

    testWidgets('Escape does not answer for the user', (tester) async {
      final results = await pumpDialog(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text(title), findsOneWidget);
      expect(results, isEmpty);
    });
  });

  group('the screen', () {
    testWidgets('asks as soon as it is up', (tester) async {
      await pump(
        tester,
        SystemRequirementsScreen(
          requirements: FakeSystemRequirements(shortfalls: both),
        ),
      );

      expect(find.text(title), findsOneWidget);
    });

    testWidgets('Try Anyway is passed on, and the question goes',
        (tester) async {
      final requirements = FakeSystemRequirements(shortfalls: both);
      await pump(tester, SystemRequirementsScreen(requirements: requirements));

      await tester.tap(find.text('Try Anyway'));
      await tester.pumpAndSettle();

      expect(requirements.triedAnyway, 1);
      expect(requirements.blocksLaunch, isFalse);
      expect(find.text(title), findsNothing);
    });

    testWidgets('a question the app cleared away is asked again',
        (tester) async {
      final requirements = FakeSystemRequirements(shortfalls: both);
      await pump(tester, SystemRequirementsScreen(requirements: requirements));

      // What `_clearPushedRoutes` does when the app swaps its screen.
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();

      expect(find.text(title), findsOneWidget);
      expect(requirements.triedAnyway, 0);
    });
  });
}
