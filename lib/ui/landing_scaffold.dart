import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

const _kLogoAsset = 'assets/logo-horizontal.webp';

/// What of the horizontal logo is the mark: the rocket at its left, before the
/// wordmark. The wordmark is white, which would vanish on a light window, so
/// only the mark is shown and the name is set as text in the theme's ink.
const _kMarkWidthFactor = 0.185;

/// The plain window every pre-project screen sits in: the start page, first
/// run, New Project, the requirements question and the uninstall screens.
///
/// It used to be a brand gradient under a black logo banner, in a fixed dark
/// theme. These screens are now a small window in the app's own theme, with
/// ordinary controls in the standard type, so this only supplies the page and
/// its margins.
class LandingScaffold extends StatelessWidget {
  const LandingScaffold({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return UnaScaffold(body: UnaPageContainer(child: child));
  }
}

/// The Serverpod rocket at [height], without the white wordmark beside it.
class AppMark extends StatelessWidget {
  const AppMark({super.key, this.height = 32});

  final double height;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: Align(
        alignment: Alignment.centerLeft,
        widthFactor: _kMarkWidthFactor,
        child: Image.asset(
          _kLogoAsset,
          height: height,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          semanticLabel: 'Serverpod',
        ),
      ),
    );
  }
}

/// The mark and the app's name, for the top of a pre-project screen.
class AppTitle extends StatelessWidget {
  const AppTitle({super.key, this.subtitle});

  /// A muted line under the name, such as what the screen is for.
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    return UnaRow(
      gap: GapSize.md,
      mainAxisSize: MainAxisSize.min,
      children: [
        const AppMark(height: 36),
        // Flexible, so a narrow column wraps the subtitle rather than
        // overflowing.
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  'App Studio',
                  style: theme.textTheme.large.copyWith(
                    color: theme.colorScheme.foreground,
                  ),
                ),
              ),
              if (subtitle case final subtitle?)
                Text(subtitle, style: theme.textTheme.muted),
            ],
          ),
        ),
      ],
    );
  }
}
