import 'package:appstudio/runner/runner_log.dart';
import 'package:appstudio/runner/runner_protocol.dart';
import 'package:appstudio/ui/server_log/log_view_controller.dart';
import 'package:appstudio/ui/server_log/server_log_view.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:una/una.dart';

import '../widgetbook/fakes/runner.dart';
import 'support/una_test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> copied;

  setUp(() {
    copied = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  // Run as macOS, the only platform the app has. Left on the test default
  // (Android), Flutter's own text-editing shortcuts bind Ctrl-C to copy and
  // would answer for a key the log is supposed to let through.
  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  Future<RunnerLog> pumpLog(
    WidgetTester tester, {
    RunnerLog? log,
    LogSource source = const ServerLogSource(),
  }) async {
    final runnerLog = log ?? sampleRunnerLog(failure: true);
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testApp(
        UnaScaffold(
          body: ServerLogView(
            log: runnerLog,
            view: LogViewController(),
            source: source,
          ),
        ),
      ),
    );
    await tester.pump();
    return runnerLog;
  }

  /// Lets an overlay open or close. Its entrance starts a frame or two after
  /// it is asked for, so `pumpAndSettle` can return before its rows take taps.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Finder text(String fragment) =>
      find.textContaining(fragment, findRichText: true);

  testWidgets('shows records, operations and their durations', (tester) async {
    await pumpLog(tester);

    expect(text('Compiling server'), findsOneWidget);
    expect(text('4.9s'), findsWidgets);
    expect(text('Webserver listening'), findsOneWidget);
    // App Studio's own records interleave with the runner's.
    expect(text('serverpod runner start'), findsOneWidget);
  });

  testWidgets('an operation’s rule runs to the right edge', (tester) async {
    await pumpLog(tester);

    // The rule is the 1px-high box on the row; it must end at the row's right
    // padding, not halfway across.
    final rule = find.byWidgetPredicate(
      (w) => w is Container && w.constraints?.maxHeight == 1,
    );
    final right = tester.getTopRight(rule.first).dx;
    expect(right, closeTo(1200 - 12, 1));
  });

  testWidgets('the level filter keeps errors and drops the rest', (
    tester,
  ) async {
    await pumpLog(tester);
    expect(text('Webserver listening'), findsOneWidget);

    await tester.tap(find.text('Debug'));
    await settle(tester);
    await tester.tap(
      find.widgetWithText(UnaSelectOption<LogLevelFilter>, 'Error'),
    );
    await settle(tester);

    expect(text('Webserver listening'), findsNothing);
    expect(text('Slow query'), findsNothing);
    expect(text('Failed to call endpoint'), findsOneWidget);
  });

  testWidgets('search narrows the log to matching lines', (tester) async {
    await pumpLog(tester);

    await tester.enterText(find.byType(EditableText), 'webserver');
    await tester.pump();

    expect(text('Webserver listening'), findsOneWidget);
    expect(text('Compiling server'), findsNothing);

    await tester.enterText(find.byType(EditableText), 'no such thing');
    await tester.pump();
    expect(text('Nothing matches'), findsOneWidget);
  });

  testWidgets('fits the side panel at its minimum width', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testApp(
        UnaScaffold(
          body: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: serverLogMinWidth(),
              child: ServerLogView(
                log: sampleRunnerLog(failure: true),
                view: LogViewController(),
                source: const ServerLogSource(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Debug'), findsOneWidget);
  });

  testWidgets('a record shows its level, as the TUI does', (tester) async {
    await pumpLog(tester);

    expect(find.text('info'), findsWidgets);
    expect(find.text('warn'), findsOneWidget);
    expect(find.text('error'), findsOneWidget);
  });

  testWidgets('an error shows inline, its stack trace behind a disclosure', (
    tester,
  ) async {
    await pumpLog(tester);
    expect(text('Null check operator'), findsOneWidget);
    expect(text('GreetingEndpoint.hello'), findsNothing);

    await tester.tap(text('3-line stack trace'));
    await tester.pump();

    expect(text('GreetingEndpoint.hello'), findsOneWidget);
  });

  testWidgets('an app source shows that app’s output', (tester) async {
    await pumpLog(tester, source: const AppLogSource(sampleAppId));

    expect(text('is being served at http://localhost:49301'), findsOneWidget);
    expect(text('Compiling server'), findsNothing);
    // An app's output has no levels to filter.
    expect(find.text('Debug'), findsNothing);
  });

  testWidgets('operations in flight stay out of the log', (tester) async {
    await pumpLog(tester, log: sampleRunnerLog(launching: true));

    // The toolbar's status names what is in flight; the log only records
    // what finished.
    expect(text('Launching Demo app'), findsNothing);
    expect(find.byType(UnaSpinner), findsNothing);
  });

  testWidgets('new lines arrive while the view follows the bottom', (
    tester,
  ) async {
    final log = await pumpLog(tester);

    log.applyEvent(
      ServerLogEvent(
        RunnerLogRecord(
          time: DateTime.now(),
          level: RunnerLogLevel.info,
          message: 'A brand new line',
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(text('A brand new line'), findsOneWidget);
  });

  group('keyboard', () {
    /// Presses [key] with ⌘ held, as macOS delivers it. Answers whether
    /// Flutter reported it handled — which decides whether the menu bar ever
    /// sees it.
    Future<bool> pressWithCommand(
      WidgetTester tester,
      LogicalKeyboardKey key,
      String character,
    ) async {
      await tester.sendKeyDownEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      final handled = await tester.sendKeyDownEvent(
        key,
        platform: 'macos',
        character: character,
      );
      await tester.sendKeyUpEvent(key, platform: 'macos');
      await tester.sendKeyUpEvent(
        LogicalKeyboardKey.metaLeft,
        platform: 'macos',
      );
      await tester.pump();
      return handled;
    }

    Future<void> focusLog(WidgetTester tester) async {
      await tester.tap(text('Webserver listening'));
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(
        focused?.findAncestorWidgetOfExactType<UnaSelectionArea>(),
        isNotNull,
        reason: 'the log should hold focus',
      );
    }

    testWidgets('a menu shortcut passes through the focused log', (
      tester,
    ) async {
      await pumpLog(tester);
      await focusLog(tester);

      final handled = await pressWithCommand(
        tester,
        LogicalKeyboardKey.keyW,
        'w',
      );

      expect(handled, isFalse, reason: '⌘W belongs to the menu bar');
    }, variant: macOS);

    testWidgets('typing is not swallowed by the log', (tester) async {
      await pumpLog(tester);
      await focusLog(tester);

      final handled = await tester.sendKeyEvent(
        LogicalKeyboardKey.keyX,
        platform: 'macos',
      );

      expect(handled, isFalse);
    }, variant: macOS);

    testWidgets('select all and copy work', (tester) async {
      await pumpLog(tester);
      await focusLog(tester);

      expect(
        await pressWithCommand(tester, LogicalKeyboardKey.keyA, 'a'),
        isTrue,
      );
      expect(
        await pressWithCommand(tester, LogicalKeyboardKey.keyC, 'c'),
        isTrue,
      );
      expect(copied.single, contains('Webserver listening'));
    }, variant: macOS);
  });
}
