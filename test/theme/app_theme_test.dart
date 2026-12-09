import 'package:appstudio/theme/app_theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:una/una.dart';

void main() {
  for (final (name, theme) in [
    ('light', buildLightTheme()),
    ('dark', buildDarkTheme()),
  ]) {
    test('$name: white text on the brand blue', () {
      expect(theme.colorScheme.primaryForeground, const Color(0xFFFFFFFF));
    });

    test('$name: dialogs are opaque and blur nothing behind them', () {
      for (final dialog in [theme.primaryDialogTheme, theme.alertDialogTheme]) {
        expect(dialog.liquidGlass, LiquidGlassMode.never);
        expect(dialog.backgroundColor?.a, 1);
        expect(dialog.barrierBlurSigma, 0);
      }
    });
  }
}
