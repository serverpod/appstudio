import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:una/una.dart';

import 'package:appstudio/theme/app_theme.dart';
import 'package:appstudio/ui/uninstall/uninstalled_screen.dart';
import 'package:appstudio/uninstall/uninstall_result.dart';

import '../support/una_test_app.dart';

/// Colour actually painted for [text], after the styles around it.
Color? _paintedColorOf(WidgetTester tester, String text) => tester
    .widget<RichText>(
      find.descendant(of: find.text(text), matching: find.byType(RichText)),
    )
    .text
    .style
    ?.color;

void main() {
  testWidgets('takes its colours from the app theme, in either brightness', (
    tester,
  ) async {
    // The screen used to sit on a fixed dark backdrop and set every colour by
    // hand. It is in the app's own window now, so its text has to follow the
    // app's light and dark themes like everything else.
    for (final (brightness, theme) in [
      (Brightness.light, buildLightTheme()),
      (Brightness.dark, buildDarkTheme()),
    ]) {
      await tester.pumpWidget(
        testApp(
          const UninstalledScreen(result: UninstallResult(failures: [])),
          brightness: brightness,
        ),
      );
      await tester.pump();

      expect(
        _paintedColorOf(tester, 'App Studio has been uninstalled'),
        theme.colorScheme.foreground,
        reason: '$brightness',
      );
      expect(
        _paintedColorOf(
          tester,
          'All supporting files have been deleted. You can now safely move '
          'App Studio to the Trash.',
        ),
        theme.colorScheme.mutedForeground,
        reason: '$brightness',
      );
    }
  });

  testWidgets('names the steps that failed', (tester) async {
    await tester.pumpWidget(
      testApp(
        const UninstalledScreen(
          result: UninstallResult(failures: ['Could not clear preferences']),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('App Studio has been mostly uninstalled'), findsOneWidget);
    expect(find.text('• Could not clear preferences'), findsOneWidget);
  });

  testWidgets('is a dead end: nothing to press', (tester) async {
    await tester.pumpWidget(
      testApp(const UninstalledScreen(result: UninstallResult(failures: []))),
    );
    await tester.pump();

    expect(find.byType(UnaButton), findsNothing);
    expect(find.byType(UnaIconButton), findsNothing);
  });
}
