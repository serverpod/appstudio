/// How every use case is put on screen: inside the app's own `UnaApp`, one
/// screen or one dialog at a time, all of it inside Widgetbook's canvas.
library;

import 'package:appstudio/preview/project_window_geometry.dart';
import 'package:appstudio/theme/app_theme.dart';
import 'package:appstudio/ui/landing_scaffold.dart';
import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

final _lightTheme = buildLightTheme();
final _darkTheme = buildDarkTheme();

/// The app's theme and navigator around one use case.
///
/// A real `UnaApp` rather than a theme wrapper, so text styles, overlays and
/// `Navigator.of(context)` behave exactly as they do in App Studio. Widgetbook
/// keys this by the use case's URL, so switching use case or theme always
/// starts fresh.
///
/// The use case sits on a page of its own above a "closed" page. Cancel, Done
/// or Quit pop that page — as they would pop the dialog in the app — and leave
/// a **Show again** button behind, rather than an empty navigator.
class UseCaseHost extends StatelessWidget {
  const UseCaseHost({super.key, required this.brightness, required this.child});

  final Brightness brightness;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return UnaApp(
      debugShowCheckedModeBanner: false,
      theme: _lightTheme,
      darkTheme: _darkTheme,
      formFactor: kAppFormFactor,
      themeMode:
          brightness == Brightness.dark ? UnaThemeMode.dark : UnaThemeMode.light,
      home: _PopGuard(child: child),
    );
  }
}

class _PopGuard extends StatefulWidget {
  const _PopGuard({required this.child});

  final Widget child;

  @override
  State<_PopGuard> createState() => _PopGuardState();
}

class _PopGuardState extends State<_PopGuard> {
  static const _useCaseKey = ValueKey('use-case');

  bool _open = true;

  @override
  Widget build(BuildContext context) {
    return Navigator(
      pages: [
        _InstantPage(
          key: const ValueKey('closed'),
          child: _Closed(onShowAgain: () => setState(() => _open = true)),
        ),
        if (_open)
          _InstantPage(
            key: _useCaseKey,
            child: SizedBox.expand(child: widget.child),
          ),
      ],
      onDidRemovePage: (page) {
        if (page.key == _useCaseKey) setState(() => _open = false);
      },
    );
  }
}

class _Closed extends StatelessWidget {
  const _Closed({required this.onShowAgain});

  final VoidCallback onShowAgain;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    return ColoredBox(
      color: theme.colorScheme.background,
      child: Center(
        child: UnaColumn(
          gap: GapSize.md,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Closed.', style: theme.textTheme.muted),
            UnaButton.secondary(
              onPressed: onShowAgain,
              child: const Text('Show again'),
            ),
          ],
        ),
      ),
    );
  }
}

/// A page with no transition: switching to a use case should show it, not
/// animate it in.
class _InstantPage extends Page<void> {
  const _InstantPage({required super.key, required this.child});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => _InstantRoute(this);
}

class _InstantRoute extends PageRoute<void> {
  _InstantRoute(_InstantPage page) : super(settings: page);

  _InstantPage get _page => settings as _InstantPage;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) =>
      _page.child;
}

/// The window the start page, first-run setup and uninstall are drawn in:
/// App Studio's small plain window, as it opens.
const kAppWindowSize = kStartWindowSize;

/// The smallest that window goes.
const kMinAppWindowSize = kStartWindowMinSize;

/// Draws every resizable [AppWindow] below it at its minimum instead — how
/// the catalog test lays every screen out at the smallest window a user can
/// make.
class AppWindowMinimum extends InheritedWidget {
  const AppWindowMinimum({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppWindowMinimum>() != null;

  @override
  bool updateShouldNotify(AppWindowMinimum oldWidget) => false;
}

/// A window, drawn at its real size and scaled down to fit the canvas.
///
/// Widgetbook's canvas is smaller than most of App Studio's windows; laid out
/// at canvas size, screens would wrap and truncate where the app never does.
/// Laid out at [size] instead, the screen is the real layout, only smaller —
/// hover, tooltips and clicks still work through the scaling.
///
/// What is around the window stands in for the desktop, which a floating
/// project window shows through.
class AppWindow extends StatelessWidget {
  const AppWindow({
    super.key,
    required this.child,
    this.size = kAppWindowSize,
    this.minSize = kMinAppWindowSize,
  });

  final Widget child;
  final Size size;

  /// Where [AppWindowMinimum] draws it; null for a window of fixed size.
  final Size? minSize;

  @override
  Widget build(BuildContext context) {
    final size = AppWindowMinimum.of(context) ? (minSize ?? this.size) : this.size;
    // Expanded first: Widgetbook hands a use case loose constraints, and a
    // FittedBox under those shrinks to its child and sits at the top-left.
    return SizedBox.expand(
      child: ColoredBox(
        color: UnaTheme.of(context).colorScheme.muted,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox.fromSize(
            size: size,
            // The size matters to more than layout: dialogs size themselves
            // against the screen MediaQuery reports.
            child: MediaQuery(
              data: MediaQuery.of(context).copyWith(size: size),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// A full-window screen.
Widget screen(Widget child) => AppWindow(child: child);

/// One dialog, drawn in place over [backdrop] behind the app's own dialog
/// barrier colour.
///
/// Drawn rather than pushed: nothing is opened on top of Widgetbook, the
/// dialog stays put while Widgetbook's controls are used, and each use case is
/// exactly one dialog in one state. Its buttons behave as in the app — Cancel
/// pops, and the host's "closed" page takes over.
class DialogUseCase extends StatelessWidget {
  const DialogUseCase({
    super.key,
    required this.backdrop,
    required this.dialog,
    this.size = kAppWindowSize,
    this.minSize = kMinAppWindowSize,
    this.barrier = true,
  });

  final Widget backdrop;
  final Widget dialog;

  /// The window's, as [AppWindow] takes them.
  final Size size;
  final Size? minSize;

  /// Whether to draw the dialog barrier over the whole window. A floating
  /// project window draws its own, on its shapes only.
  final bool barrier;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    // Dialog and backdrop together, at window size, so the dialog fits the
    // window it opens in or the test says it does not.
    return AppWindow(
      size: size,
      minSize: minSize,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // The backdrop is scenery: a click on it would open things the use
          // case is not about.
          IgnorePointer(child: backdrop),
          if (barrier)
            ColoredBox(
              color: theme.alertDialogTheme.barrierColor ??
                  const Color(0x1A000000),
            ),
          Center(child: SingleChildScrollView(child: dialog)),
        ],
      ),
    );
  }
}

/// The branded backdrop first-run setup and the start page sit on.
const landingBackdrop = LandingScaffold(child: SizedBox.shrink());

/// A standalone widget on the app's background, with room around it.
class ComponentCanvas extends StatelessWidget {
  const ComponentCanvas({
    super.key,
    required this.child,
    this.width = 520,
    this.height,
  });

  final Widget child;

  /// Wide components (panes, tables) need a width to lay out against.
  final double? width;

  /// Panes that fill their parent — the server log — need a height too.
  final double? height;

  @override
  Widget build(BuildContext context) {
    final scheme = UnaTheme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.background,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: SizedBox(width: width, height: height, child: child),
        ),
      ),
    );
  }
}
