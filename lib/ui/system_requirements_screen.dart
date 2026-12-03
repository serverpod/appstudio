import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shad/shad.dart';

import '../platform/system_requirements.dart';
import '../theme/app_theme.dart';
import '../util/quit_app.dart';
import '../widgets/app_dialog.dart';
import '../widgets/dialog_body.dart';
import 'landing_scaffold.dart';

/// The whole screen at launch on a computer below App Studio's requirements,
/// until the user chooses to go on.
///
/// Before first-run setup, not after it: setup downloads a few GB of tools,
/// and someone whose computer cannot run a project should hear that first.
/// Like the setup screen it owns the window — the start page's New Project
/// and Open Project have no business being reachable behind the question —
/// and its body is the landing backdrop alone, with the question a dialog
/// over it.
class SystemRequirementsScreen extends StatefulWidget {
  const SystemRequirementsScreen({super.key, required this.requirements});

  final SystemRequirementsView requirements;

  @override
  State<SystemRequirementsScreen> createState() =>
      _SystemRequirementsScreenState();
}

class _SystemRequirementsScreenState extends State<SystemRequirementsScreen> {
  @override
  void initState() {
    super.initState();
    // Pushing a route from inside a build is illegal.
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_ask()));
  }

  /// Asks until it is answered. The dialog cannot be dismissed, but the app
  /// clears pushed routes when it swaps screens, and a question lost that way
  /// would leave an empty backdrop with no way on.
  Future<void> _ask() async {
    final requirements = widget.requirements;
    while (true) {
      if (!mounted || !requirements.blocksLaunch) return;
      final tryAnyway = await showAppDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) =>
            SystemRequirementsDialog(shortfalls: requirements.shortfalls),
      );
      if (tryAnyway ?? false) {
        await requirements.tryAnyway();
      } else {
        // Cleared, not answered. Whatever cleared it is replacing this screen
        // (an uninstall, say) and that lands with the next frame: look again
        // only after it, or the question goes up over the new screen.
        await WidgetsBinding.instance.endOfFrame;
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      const LandingScaffold(child: SizedBox.expand());
}

/// Says the computer is below the requirements, by how much, and offers Try
/// Anyway or Quit.
///
/// Pops with true for Try Anyway. Quit ends the app there and then: nothing
/// has been started yet that would need stopping.
class SystemRequirementsDialog extends StatelessWidget {
  const SystemRequirementsDialog({
    super.key,
    required this.shortfalls,
    this.onQuit = quitApp,
  });

  final List<RequirementShortfall> shortfalls;
  final VoidCallback onQuit;

  @override
  Widget build(BuildContext context) {
    final theme = ShadTheme.of(context);
    final muted = theme.textTheme.muted;
    const cell = EdgeInsets.only(right: 24, bottom: 6);

    return PopScope(
      canPop: false,
      child: ShadDialog.alert(
        title: const Text('App Studio is unlikely to run on this computer'),
        description: const Text(
          'App Studio runs a server, a database and your app side by side, '
          'and needs more than this computer has:',
        ),
        actions: [
          ShadButton.outline(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Try Anyway'),
          ),
          // On the right, where the default answer goes: on a computer this
          // far short, leaving is the one more likely to be right.
          ShadButton(onPressed: onQuit, child: const Text('Quit')),
        ],
        child: DialogBody(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Table(
                defaultColumnWidth: const IntrinsicColumnWidth(),
                // The figure is set heavier than its labels, with its own
                // line height: on a shared baseline it does not sit high.
                defaultVerticalAlignment: TableCellVerticalAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  for (final shortfall in shortfalls)
                    TableRow(
                      children: [
                        Padding(
                          padding: cell,
                          child: Text(shortfall.label, style: muted),
                        ),
                        Padding(
                          padding: cell,
                          child: Text(
                            shortfall.foundText,
                            style: theme.textTheme.small.medium,
                          ),
                        ),
                        Padding(
                          padding: cell.copyWith(right: 0),
                          child: Text(shortfall.neededText, style: muted),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'You can try anyway, but projects may be very slow to start, '
                'or may not start at all.',
                style: muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
