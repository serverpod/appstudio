import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

const _kLogoAsset = 'assets/logo-horizontal.webp';

/// What of the horizontal logo is the mark: the rocket at its left, before the
/// wordmark. The wordmark is white, which would vanish on a light window, so
/// only the mark is shown and the name is set as text in the theme's ink.
const _kMarkWidthFactor = 0.185;

/// The window every pre-project screen sits in: the start page, first run,
/// New Project, the requirements question and the uninstall screens.
///
/// A plain page in the app's own theme, unless [brand] is set: then the page
/// is the brand picture ([LandingBackground]) — the start page's look, where
/// whatever sits on the picture itself is drawn in white.
class LandingScaffold extends StatelessWidget {
  const LandingScaffold({
    super.key,
    required this.child,
    this.brand = false,
    this.padding,
  });

  final Widget child;

  /// Lay the page on [LandingBackground] rather than the theme's background.
  final bool brand;

  /// The page's margins, in place of the theme's.
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final page = UnaPageContainer(padding: padding, child: child);
    if (!brand) return UnaScaffold(body: page);
    return Stack(
      fit: StackFit.expand,
      children: [
        const LandingBackground(),
        UnaScaffold(backgroundColor: const Color(0x00000000), body: page),
      ],
    );
  }
}

/// The ink drawn straight on [LandingBackground]: the wordmark, the
/// headline.
const kOnLandingBackground = Color(0xFFFFFFFF);

/// A deep indigo of [LandingBackground], for ink on a white button over it.
const kLandingBackgroundInk = Color(0xFF1A236C);

const _kBackgroundAsset = 'assets/start-background.webp';

/// The start page's backdrop: the brand picture, near black at the top
/// through indigo into a cyan glow at the floor, covering the window. Its
/// colours are the picture's, the same in light and dark; the top, where the
/// white logo and headline sit, is the darkest part of it.
class LandingBackground extends StatelessWidget {
  const LandingBackground({super.key});

  @override
  Widget build(BuildContext context) => const Image(
    image: AssetImage(_kBackgroundAsset),
    fit: BoxFit.cover,
    alignment: Alignment.topCenter,
    filterQuality: FilterQuality.medium,
    excludeFromSemantics: true,
  );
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

/// The whole Serverpod logo — the rocket and the wordmark — at [height].
///
/// The asset's wordmark is white, made for a dark page, and [onDark] draws it
/// so. Otherwise the rocket is drawn as it is and the wordmark is recoloured
/// to the theme's ink, so the logo reads on a light window too.
class ServerpodLogo extends StatelessWidget {
  const ServerpodLogo({super.key, this.height = 28, this.onDark = false});

  final double height;

  /// The logo is on a dark backdrop of its own: the wordmark stays white.
  final bool onDark;

  /// The asset's own proportions, 2660 × 720.
  static const _aspect = 2660 / 720;

  @override
  Widget build(BuildContext context) {
    final ink = UnaTheme.of(context).colorScheme.foreground;
    final width = height * _aspect;
    if (onDark) {
      return SizedBox(
        width: width,
        height: height,
        child: Image.asset(
          _kLogoAsset,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.medium,
          semanticLabel: 'Serverpod',
        ),
      );
    }
    Widget image() => Image.asset(
      _kLogoAsset,
      width: width,
      height: height,
      fit: BoxFit.fill,
      filterQuality: FilterQuality.medium,
    );
    return Semantics(
      label: 'Serverpod',
      image: true,
      child: ExcludeSemantics(
        child: SizedBox(
          width: width,
          height: height,
          child: Stack(
            children: [
              ClipRect(
                clipper: const _Span(0, _kMarkWidthFactor),
                child: image(),
              ),
              ClipRect(
                clipper: const _Span(_kMarkWidthFactor, 1),
                child: ColorFiltered(
                  colorFilter: ColorFilter.mode(ink, BlendMode.srcIn),
                  child: image(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The part of the width from [start] to [end], as fractions of it.
class _Span extends CustomClipper<Rect> {
  const _Span(this.start, this.end);

  final double start;
  final double end;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(size.width * start, 0, size.width * end, size.height);

  @override
  bool shouldReclip(_Span oldClipper) =>
      oldClipper.start != start || oldClipper.end != end;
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
