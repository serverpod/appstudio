import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../platform/shortcut_hint.dart';
import '../process/full_restart_view.dart';
import '../widgets/panel_action_button.dart';

/// Side-panel button that stops the server and starts it again.
///
/// Replaces the separate Start and Stop icons. They were two controls for one
/// question — "give me a fresh server" — and the pair invited the state that
/// actually breaks things: stopped on purpose, with a preview pane and an agent
/// still sitting there waiting for a server that is never coming back.
///
/// Also the recovery path: with the server stopped after a crash or a failed
/// compile there is nothing to stop, so it is a plain start.
class FullRestartButton extends StatelessWidget {
  const FullRestartButton({super.key, required this.process});

  final FullRestartView process;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: process,
      builder: (context, _) {
        // Disabled, not spinning, while the server comes up or goes down:
        // the stack card shows that.
        final busy = process.isTransitioning;

        return PanelActionButton(
          label: 'Full Restart',
          icon: PhosphorIconsRegular.arrowsCounterClockwise,
          tooltip: busy
              ? 'Full restart — waiting for the server to finish starting or '
                    'stopping'
              : 'Full restart (${shortcutHint('R', shift: true)})',
          onPressed: process.canRestart
              ? () => unawaited(process.restart())
              : null,
        );
      },
    );
  }
}
