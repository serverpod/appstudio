import 'package:appstudio/theme/app_theme.dart';
import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

/// The app's own themes around [home], the way `main.dart` installs them:
/// App Studio's light and dark themes and the desktop form factor, which a
/// narrow test window would otherwise turn into a phone's.
Widget testApp(
  Widget home, {
  Brightness brightness = Brightness.light,
  GlobalKey<NavigatorState>? navigatorKey,
  List<NavigatorObserver> navigatorObservers = const [],
}) {
  return UnaApp(
    theme: buildLightTheme(),
    darkTheme: buildDarkTheme(),
    themeMode: brightness == Brightness.dark
        ? UnaThemeMode.dark
        : UnaThemeMode.light,
    formFactor: kAppFormFactor,
    navigatorKey: navigatorKey,
    navigatorObservers: navigatorObservers,
    home: home,
  );
}
