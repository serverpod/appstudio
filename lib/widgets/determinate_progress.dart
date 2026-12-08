import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../util/byte_format.dart';

/// Progress bar with an optional caption underneath.
///
/// Falls back to the indeterminate bar when [fraction] is null, so a caller
/// that cannot compute a ratio yet (verifying, extracting) needs no branch.
class DeterminateProgress extends StatelessWidget {
  const DeterminateProgress({
    super.key,
    required this.fraction,
    this.caption,
    this.reserveCaptionLine = false,
  });

  /// 0..1, or null while the total is unknown.
  final double? fraction;
  final String? caption;

  /// Keeps the caption's line even while there is no caption, so a run whose
  /// steps come and go with and without one does not make the dialog around
  /// it jump.
  final bool reserveCaptionLine;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final value = fraction?.clamp(0.0, 1.0);

    return UnaColumn(
      gap: GapSize.xs,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        UnaProgressBar(
          // A fresh State whenever the bar switches between determinate and
          // indeterminate. An install switches back and forth — Apple's
          // installer (indeterminate), the download (determinate), verifying
          // (indeterminate) — and a determinate bar gliding from its last value
          // into an indeterminate one would read as progress going backwards.
          key: ValueKey(value == null),
          value: value,
        ),
        if ((caption?.isNotEmpty ?? false) || reserveCaptionLine)
          Align(
            alignment: Alignment.centerRight,
            // An empty Text still lays out one line, which is the reservation.
            child: Text(caption ?? '', style: theme.textTheme.caption),
          ),
      ],
    );
  }
}

/// `"412 MB of 980 MB · 2 min left"`, dropping any part that is unknown.
String formatTransferCaption({
  required int received,
  required int total,
  Duration? eta,
}) {
  final parts = <String>[
    if (total > 0)
      '${formatBytes(received)} of ${formatBytes(total)}'
    else
      formatBytes(received),
    if (eta != null) '${formatDuration(eta)} left',
  ];
  return parts.join(' · ');
}

/// Coarse remaining-time label — seconds below a minute, then whole minutes.
String formatDuration(Duration duration) {
  final seconds = duration.inSeconds;
  if (seconds < 60) return '${seconds < 1 ? 1 : seconds} sec';
  final minutes = (seconds / 60).round();
  if (minutes < 60) return '$minutes min';
  final hours = duration.inHours;
  final remainder = minutes - hours * 60;
  return remainder == 0 ? '$hours hr' : '$hours hr $remainder min';
}
