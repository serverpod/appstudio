import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

/// Serverpod brand blue: the theme's accent over una's Slate palette. See
/// [_scheme], which derives `primary`, `ring` and `selection` from it.
const Color kBrandBlue = Color(0xFF1295F0);

/// The brand blue as *ink* on a light page. [kBrandBlue] holds about 3:1
/// against white, under the 4.5:1 `applyAccent` needs to move `tint`, so the
/// light scheme gets a deeper step of the same hue for links and selected
/// glyphs. On the dark page the brand blue itself reads.
const Color _kBrandInkLight = Color(0xFF0B6BB8);

bool get _windows => defaultTargetPlatform == TargetPlatform.windows;
bool get _linux => defaultTargetPlatform == TargetPlatform.linux;

/// Monospace for terminal output and code: Menlo on macOS, Cascadia Mono —
/// shipped with Windows 11 — on Windows. On Linux the generic `monospace`
/// family, which fontconfig resolves to the distro's own (DejaVu Sans Mono on
/// Ubuntu): no single monospace font is on every distro.
String get kMonoFont => _windows
    ? 'Cascadia Mono'
    : _linux
    ? 'monospace'
    : 'Menlo';

/// Emphasis copied from a theme role, so the face follows the role's family.
extension UiTextWeight on TextStyle {
  TextStyle get medium => copyWith(fontWeight: FontWeight.w500);

  TextStyle get semibold => copyWith(fontWeight: FontWeight.w600);
}

/// Standard 1px divider stroke for pane chrome.
const kDividerWidth = 1.0;

BorderSide paneBorderSide(Color color) =>
    BorderSide(color: color, width: kDividerWidth);

/// A soft green badge for installed or host-reused tools.
UnaBadge appSuccessBadge(UnaThemeData theme, {required Widget child}) =>
    _washBadge(theme, theme.colorScheme.success, child);

/// The amber counterpart, for a tool that is not there yet.
///
/// Warning rather than destructive: nothing is broken and nothing was lost —
/// there is a button on this very screen that fixes it.
UnaBadge appWarningBadge(UnaThemeData theme, {required Widget child}) =>
    _washBadge(theme, theme.colorScheme.warning, child);

UnaBadge _washBadge(UnaThemeData theme, Color color, Widget child) {
  final wash = color.withValues(
    alpha: theme.brightness == Brightness.dark ? 0.2 : 0.1,
  );
  return UnaBadge(foregroundColor: color, backgroundColor: wash, child: child);
}

UnaColorScheme _scheme(Brightness brightness) => switch (brightness) {
  Brightness.light => const SlateColorScheme.light()
      .applyAccent(kBrandBlue)
      .copyWith(tint: _kBrandInkLight),
  Brightness.dark => const SlateColorScheme.dark().applyAccent(kBrandBlue),
};

/// Built once: themes compare by value, and a fresh one per build would
/// rebuild and cross-fade the whole app.
final UnaThemeData _light = UnaThemeData(
  colorScheme: _scheme(Brightness.light),
  // Liquid Glass on macOS comes with the default `auto` mode; the panel and
  // the dialogs are the surfaces that pick it up.
);

final UnaThemeData _dark = UnaThemeData(
  brightness: Brightness.dark,
  colorScheme: _scheme(Brightness.dark),
);

UnaThemeData buildLightTheme() => _light;

UnaThemeData buildDarkTheme() => _dark;

/// App Studio is a desktop app at every window size. The project window in
/// phone view is narrower than una's phone breakpoint, and it must still get
/// desktop controls, not a phone's.
const kAppFormFactor = FormFactor.desktop;
