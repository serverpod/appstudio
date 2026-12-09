import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../cloud/cloud_publish.dart';
import '../theme/app_theme.dart';
import '../util/open_url.dart';
import '../widgets/app_dialog.dart';
import '../widgets/list_row_icon.dart';
import 'terminal/interactive_terminal_view.dart';

/// The row that publishes the open project to Serverpod Cloud.
///
/// Runs `serverpod cloud launch` in [PublishToCloudDialog]. A clickable list
/// row in its own section, drawn like the stack card's rows (`ListRowIcon`) — a blue icon,
/// a title and a line under it — so the panel reads as one list.
class PublishToCloudButton extends StatelessWidget {
  const PublishToCloudButton({super.key, required this.publisher});

  final CloudPublisher publisher;

  @override
  Widget build(BuildContext context) {
    final scheme = UnaTheme.of(context).colorScheme;
    return UnaListSection(
      dividerIndent: 0,
      children: [
        UnaListTile(
          onTap: () => unawaited(showPublishToCloudDialog(context, publisher)),
          leading: ListRowIcon(PhosphorIconsRegular.cloudArrowUp),
          title: const Text('Publish to Cloud'),
          subtitle: const Text('Deploy to Serverpod Cloud'),
          trailing: PhosphorIcon(
            PhosphorIconsRegular.caretRight,
            color: scheme.mutedForeground,
          ),
        ),
      ],
    );
  }
}

/// Starts a publish and raises [PublishToCloudDialog] over it.
///
/// Not dismissible from the barrier: a stray click must not throw away a
/// deploy half done, and once it is done the dialog has its own buttons.
Future<void> showPublishToCloudDialog(
  BuildContext context,
  CloudPublisher publisher,
) {
  final run = publisher.start();
  return showAppDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PublishToCloudDialog(run: run),
  );
}

/// The dialog's width. Wide enough that the terminal fits 80 columns of the
/// mono font with room to spare — the CLI lays its prompts out for that — and
/// narrow enough to leave a margin in an 800-point window.
const _kDialogConstraints = BoxConstraints(maxWidth: 720);

/// The terminal's height when there is room for it — about 24 lines. In a
/// shorter window it takes what the dialog has left, so the dialog always fits
/// the window instead of running off it.
const _kTerminalHeight = 380.0;

/// `serverpod cloud launch`, running in a terminal the user answers, then a
/// "Done" panel or the error.
///
/// - **Running:** the live terminal and a Cancel button, which asks first.
///   Escape goes to the CLI while the terminal has focus; anything that would
///   pop the dialog instead asks to cancel ([PopScope]). Once the user says
///   Stop, the dialog closes: the run winds down on its own, and there is
///   nothing left to show them.
/// - **Succeeded:** the terminal is hidden for the project's addresses.
/// - **Failed:** the terminal stays, under a banner — the CLI's own error is
///   in it, and nothing here tries to pick it out of the text. Try again
///   starts a fresh run.
/// - **Cancelled** only shows in a dialog reopened while a cancel was still
///   winding down: a banner and Close, no Try again.
class PublishToCloudDialog extends StatefulWidget {
  const PublishToCloudDialog({super.key, required this.run});

  final CloudPublishView run;

  @override
  State<PublishToCloudDialog> createState() => _PublishToCloudDialogState();
}

class _PublishToCloudDialogState extends State<PublishToCloudDialog> {
  final _terminalFocus = FocusNode(debugLabel: 'Publish to Cloud terminal');
  bool _confirming = false;

  CloudPublishView get run => widget.run;

  @override
  void dispose() {
    _terminalFocus.dispose();
    super.dispose();
  }

  Future<void> _confirmCancel() async {
    if (_confirming || run.phase != CloudPublishPhase.running) return;
    _confirming = true;
    final stop = await showAppDialog<bool>(
      context: context,
      builder: (context) => const CancelPublishDialog(),
    );
    _confirming = false;
    if (!mounted) return;
    if (stop ?? false) {
      // It may have finished while the question was up; cancel() then does
      // nothing. Either way the dialog goes — Navigator.pop, not maybePop,
      // which the PopScope would refuse while the run is still stopping.
      unawaited(run.cancel());
      Navigator.of(context).pop();
    } else {
      _terminalFocus.requestFocus();
    }
  }

  void _retry() {
    run.retry();
    _terminalFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final margin = UnaTheme.of(context).layoutTheme.gap(GapSize.xl);
    return ListenableBuilder(
      listenable: run,
      builder: (context, _) {
        final phase = run.phase;
        final succeeded = phase == CloudPublishPhase.succeeded;
        return PopScope(
          canPop: !phase.isActive,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) unawaited(_confirmCancel());
          },
          // A margin to the window's edges: the dialog keeps none of its own.
          child: Padding(
            padding: EdgeInsets.all(margin),
            child: UnaDialog.alert(
              style: const UnaDialogTheme(constraints: _kDialogConstraints),
              // The terminal scrolls itself and is sized to what the dialog
              // has left, so the dialog does not scroll around it. The Done
              // panel is ordinary content and may.
              scrollable: succeeded,
              title: Text(
                succeeded
                    ? 'Published to Serverpod Cloud'
                    : 'Publish to Serverpod Cloud',
              ),
              description: _description(phase),
              actions: _actions(context, phase),
              child: succeeded
                  ? PublishDonePanel(links: run.links)
                  : _terminalWithBanner(phase),
            ),
          ),
        );
      },
    );
  }

  Widget _description(CloudPublishPhase phase) => switch (phase) {
    CloudPublishPhase.running || CloudPublishPhase.cancelling => _withCommand(
      'This runs ',
      ' for your project. The first time, it sets up a Serverpod Cloud '
          'project; after that, it deploys your latest code. Answer its '
          'questions in the terminal below.',
    ),
    CloudPublishPhase.succeeded => const Text(
      'Your project is deployed and running on Serverpod Cloud.',
    ),
    CloudPublishPhase.failed => const Text('Publishing did not finish.'),
    CloudPublishPhase.cancelled => const Text('Publishing was cancelled.'),
  };

  /// [before], the command in the mono font, then [after] — the way the
  /// command reads in the user's own terminal.
  Widget _withCommand(String before, String after) => Text.rich(
    TextSpan(
      children: [
        TextSpan(text: before),
        TextSpan(
          text: kCloudLaunchDisplayCommand,
          style: TextStyle(fontFamily: kMonoFont),
        ),
        TextSpan(text: after),
      ],
    ),
  );

  Widget _terminalWithBanner(CloudPublishPhase phase) {
    final theme = UnaTheme.of(context);
    final banner = switch (phase) {
      CloudPublishPhase.failed => UnaAlert.destructive(
        icon: const PhosphorIcon(PhosphorIconsRegular.warningCircle),
        title: const Text('Publishing failed'),
        description: switch (run.failureMessage) {
          final message? => Text(message),
          null => _withCommand(
            '',
            ' stopped with exit code ${run.exitCode}. The output below '
                'says why.',
          ),
        },
      ),
      CloudPublishPhase.cancelled => const UnaAlert(
        icon: PhosphorIcon(PhosphorIconsRegular.prohibit),
        title: Text('Publishing cancelled'),
        description: Text(
          'Anything already set up on Serverpod Cloud stays there. Try '
          'again to pick up where it stopped.',
        ),
      ),
      _ => null,
    };

    return UnaColumn(
      gap: GapSize.md,
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ?banner,
        // Its full height when the dialog has room, less when it does not.
        Flexible(
          child: SizedBox(
            height: _kTerminalHeight,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: Border.all(color: theme.colorScheme.border),
                borderRadius: theme.radii.md,
              ),
              child: ClipRRect(
                borderRadius: theme.radii.md,
                child: InteractiveTerminalView(
                  // Keyed on the terminal: Try again brings a new one, and
                  // the view must not keep the old one's scroll and
                  // selection.
                  key: ObjectKey(run.terminal),
                  terminal: run.terminal,
                  focusNode: _terminalFocus,
                  readOnly: !phase.isActive,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<Widget> _actions(BuildContext context, CloudPublishPhase phase) {
    void close() => Navigator.of(context).pop();
    return switch (phase) {
      CloudPublishPhase.running => [
        UnaButton.outline(
          onPressed: () => unawaited(_confirmCancel()),
          child: const Text('Cancel'),
        ),
      ],
      CloudPublishPhase.cancelling => [
        // Busy, not disabled: it keeps its focus and is announced as such.
        const UnaButton.outline(loading: true, child: Text('Stopping…')),
      ],
      CloudPublishPhase.succeeded => [
        UnaButton(onPressed: close, child: const Text('Done')),
      ],
      CloudPublishPhase.failed => [
        UnaButton.outline(onPressed: close, child: const Text('Close')),
        UnaButton(onPressed: _retry, child: const Text('Try again')),
      ],
      CloudPublishPhase.cancelled => [
        UnaButton(onPressed: close, child: const Text('Close')),
      ],
    };
  }
}

/// Where the project is now, after a publish that succeeded.
///
/// [links] is null when no `scloud.yaml` with a project id was found after
/// the run. The CLI writes one on every launch, so that is a CLI that changed
/// how it records the project — the deploy still worked, so this still says
/// so, just without addresses.
class PublishDonePanel extends StatelessWidget {
  const PublishDonePanel({super.key, required this.links});

  final CloudProjectLinks? links;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final links = this.links;

    return UnaCard(
      child: UnaRow(
        gap: GapSize.md,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PhosphorIcon(
            PhosphorIconsRegular.checkCircle,
            size: 20,
            color: theme.colorScheme.success,
          ),
          Expanded(
            child: UnaColumn(
              gap: GapSize.sm,
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  links == null ? 'Done' : 'Done — ${links.projectId}',
                  style: theme.textTheme.large.copyWith(
                    color: theme.colorScheme.foreground,
                  ),
                ),
                if (links != null)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _LinkRow(label: 'Web', url: links.web),
                      _LinkRow(label: 'API', url: links.api),
                      _LinkRow(label: 'Insights', url: links.insights),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.label, required this.url});

  final String label;
  final Uri url;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    return Row(
      children: [
        SizedBox(width: 72, child: Text(label, style: theme.textTheme.muted)),
        Flexible(
          child: UnaButton.link(
            size: UnaButtonSize.sm,
            onPressed: () => unawaited(openUrl(url)),
            trailing: const PhosphorIcon(PhosphorIconsRegular.arrowUpRight),
            child: Text(url.toString()),
          ),
        ),
      ],
    );
  }
}

/// Asks before stopping a publish half done.
class CancelPublishDialog extends StatelessWidget {
  const CancelPublishDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return UnaDialog.alert(
      title: const Text('Stop publishing?'),
      description: const Text(
        'The command is stopped where it is. Anything it has already set up '
        'on Serverpod Cloud stays there, and running it again picks up from '
        'that.',
      ),
      actions: [
        UnaButton.outline(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Keep going'),
        ),
        UnaButton.destructive(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Stop'),
        ),
      ],
    );
  }
}
