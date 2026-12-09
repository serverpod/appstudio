import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The blue behind the preview's loading screen, in the colours of the start
/// page's picture (`assets/start-background.webp`, sampled): night at the
/// top, indigo, a bright blue band, and a cyan glow rising from the floor,
/// with violet at the edges. While the app is on its way the glow swells and
/// sinks and the washes drift; once [animating] is false — or under reduced
/// motion — it holds still.
///
/// One `CustomPainter`: a vertical gradient that breathes, and four radial
/// washes over it — no shader of its own, no backdrop filter. Every motion is
/// a whole number of turns per [period], so the loop has no seam: the old
/// painter mixed in half turns, and each wash jumped back to its start every
/// cycle.
class PreviewLoadingBackdrop extends StatefulWidget {
  const PreviewLoadingBackdrop({super.key, this.animating = true, this.child});

  final bool animating;
  final Widget? child;

  /// Top to floor, from the picture's middle column. The top is lifted off
  /// black so the pane never reads as switched off.
  static const sky = [
    Color(0xFF03051F),
    Color(0xFF151E61),
    Color(0xFF273990),
    Color(0xFF3664C1),
    Color(0xFF3F9CEA),
    Color(0xFF44C8FE),
    Color(0xFF7BEAFD),
  ];

  /// The washes over it: the violet at the picture's edges, its cyan glow at
  /// the floor's left, and the pale haze at its right.
  static const violet = Color(0xFF5858AD);
  static const lilac = Color(0xFF8291D5);
  static const glow = Color(0xFF29DFFA);
  static const haze = Color(0xFFB5F3FE);

  /// One full cycle. Slow: it is a mood, not a progress indicator.
  static const period = Duration(seconds: 12);

  @override
  State<PreviewLoadingBackdrop> createState() => _PreviewLoadingBackdropState();
}

class _PreviewLoadingBackdropState extends State<PreviewLoadingBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drift = AnimationController(
    vsync: this,
    duration: PreviewLoadingBackdrop.period,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(PreviewLoadingBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (widget.animating && !still) {
      if (!_drift.isAnimating) _drift.repeat();
    } else {
      _drift.stop();
    }
  }

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _BackdropPainter(_drift), child: widget.child);
  }
}

/// One wash: where it sits (as fractions of the size), how far it wanders and
/// how often, how large it is against the longest side, and how strong.
class _Wash {
  const _Wash({
    required this.color,
    required this.anchor,
    required this.wander,
    required this.turns,
    required this.phase,
    required this.radius,
    required this.alpha,
  });

  final Color color;
  final Offset anchor;
  final Offset wander;

  /// Whole turns per period, which is what keeps the loop seamless.
  final int turns;
  final double phase;
  final double radius;
  final double alpha;
}

class _BackdropPainter extends CustomPainter {
  _BackdropPainter(this.drift) : super(repaint: drift);

  final Animation<double> drift;

  static const _washes = [
    _Wash(
      color: PreviewLoadingBackdrop.violet,
      anchor: Offset(1.0, 0.5),
      wander: Offset(0.04, 0.08),
      turns: 1,
      phase: 0,
      radius: 0.55,
      alpha: 0.8,
    ),
    _Wash(
      color: PreviewLoadingBackdrop.violet,
      anchor: Offset(0.0, 0.62),
      wander: Offset(0.04, 0.06),
      turns: 1,
      phase: 2.4,
      radius: 0.45,
      alpha: 0.55,
    ),
    _Wash(
      color: PreviewLoadingBackdrop.lilac,
      anchor: Offset(0.95, 0.75),
      wander: Offset(0.05, 0.05),
      turns: 2,
      phase: 1.1,
      radius: 0.35,
      alpha: 0.45,
    ),
    _Wash(
      color: PreviewLoadingBackdrop.glow,
      anchor: Offset(0.2, 1.02),
      wander: Offset(0.1, 0.04),
      turns: 1,
      phase: 4.2,
      radius: 0.5,
      alpha: 0.9,
    ),
    _Wash(
      color: PreviewLoadingBackdrop.haze,
      anchor: Offset(0.85, 1.05),
      wander: Offset(0.08, 0.04),
      turns: 1,
      phase: 0.9,
      radius: 0.45,
      alpha: 0.7,
    ),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final t = drift.value * 2 * math.pi;

    // The glow swells and sinks: the sky's stops ride up and down together.
    final rise = 0.07 * math.sin(t);
    const stops = [0.0, 0.22, 0.38, 0.5, 0.62, 0.78, 1.0];
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: PreviewLoadingBackdrop.sky,
          stops: [
            for (final (i, stop) in stops.indexed)
              i == 0 || i == stops.length - 1
                  ? stop
                  : (stop - rise * stop * (1 - stop) * 4).clamp(0.0, 1.0),
          ],
        ).createShader(rect),
    );

    final extent = size.longestSide;
    for (final wash in _washes) {
      final a = t * wash.turns + wash.phase;
      final center = Offset(
        size.width * (wash.anchor.dx + wash.wander.dx * math.cos(a)),
        size.height * (wash.anchor.dy + wash.wander.dy * math.sin(a)),
      );
      // Breathes once or twice a cycle, never to nothing.
      final strength = wash.alpha * (0.8 + 0.2 * math.sin(a * 2));
      final radius = extent * wash.radius * (0.92 + 0.08 * math.cos(a));
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              wash.color.withValues(alpha: strength),
              wash.color.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }
  }

  @override
  bool shouldRepaint(_BackdropPainter oldDelegate) =>
      oldDelegate.drift != drift;
}
