import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../../process/database_repair_view.dart';
import '../../process/full_restart_view.dart';
import '../../runner/server_status.dart';
import '../reset_database_dialog.dart';

/// The project's full stack — server, database, app — as three rows, each
/// with a light: green while it is up, red while it is down, a spinner while
/// it is on its way.
///
/// Under the rows, what the runner is doing right now, or — once the stack is
/// down — why, with a way back: **Try Again** (a Full Restart), or **Reset
/// Database** when the local database is damaged and another go would fail
/// the same way. **View Logs** sits beside it.
class StackStatusCard extends StatefulWidget {
  const StackStatusCard({
    super.key,
    required this.status,
    required this.process,
    required this.database,
    required this.onViewLogs,
  });

  final ServerStatusView status;
  final FullRestartView process;
  final DatabaseRepairView database;

  /// Null while the logs are already showing.
  final VoidCallback? onViewLogs;

  @override
  State<StackStatusCard> createState() => _StackStatusCardState();
}

class _StackStatusCardState extends State<StackStatusCard> {
  Timer? _recheck;

  @override
  void dispose() {
    _recheck?.cancel();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.status,
        widget.process,
        widget.database,
      ]),
      builder: (context, _) {
        final line = widget.status.serverStatus;
        final stack = widget.status.stackStatus;

        // An operation too young to name yet becomes old enough without
        // anything notifying: look again then.
        _recheck?.cancel();
        if (line.settlesIn case final wait?) {
          _recheck = Timer(wait + const Duration(milliseconds: 20), _changed);
        }

        final stopped =
            line.kind == ServerStatusKind.stopped &&
            !widget.process.isTransitioning;
        return UnaListSection(
          header: const Text('Full stack'),
          // Running, the three green rows already say so.
          footer: line.kind == ServerStatusKind.running
              ? null
              : _Footer(
                  line: line,
                  stopped: stopped,
                  process: widget.process,
                  database: widget.database,
                  onViewLogs: widget.onViewLogs,
                ),
          children: [
            _StackRow(
              key: const ValueKey('stack-server'),
              icon: PhosphorIconsRegular.hardDrives,
              name: 'Server',
              part: stack.server,
            ),
            _StackRow(
              key: const ValueKey('stack-database'),
              icon: PhosphorIconsRegular.database,
              name: 'Database',
              part: stack.database,
            ),
            _StackRow(
              key: const ValueKey('stack-app'),
              icon: PhosphorIconsRegular.deviceMobile,
              name: 'App',
              part: stack.app,
            ),
          ],
        );
      },
    );
  }
}

class _StackRow extends StatelessWidget {
  const _StackRow({
    super.key,
    required this.icon,
    required this.name,
    required this.part,
  });

  final IconData icon;
  final String name;
  final StackPart part;

  @override
  Widget build(BuildContext context) {
    final state = switch (part.state) {
      StackPartState.up => 'up',
      StackPartState.down => 'down',
      StackPartState.busy => 'starting',
    };
    return Semantics(
      label: '$name $state: ${part.caption}',
      excludeSemantics: true,
      child: UnaListTile(
        leading: UnaIconTile(icon: PhosphorIcon(icon)),
        title: Text(name),
        subtitle: Text(part.caption),
        trailing: StackLight(state: part.state),
      ),
    );
  }
}

/// A part's light: a green dot, a red dot, or a spinner.
class StackLight extends StatelessWidget {
  const StackLight({super.key, required this.state});

  final StackPartState state;

  static const _size = 10.0;

  @override
  Widget build(BuildContext context) {
    final scheme = UnaTheme.of(context).colorScheme;
    final Widget mark = switch (state) {
      StackPartState.busy => const UnaSpinner(size: 14),
      StackPartState.up || StackPartState.down => DecoratedBox(
        decoration: ShadowDecoration.box(
          color: state == StackPartState.up
              ? scheme.success
              : scheme.destructive,
          shape: BoxShape.circle,
          // A soft glow in the light's own colour: it reads as lit.
          shadows: [
            BoxShadow(
              color:
                  (state == StackPartState.up
                          ? scheme.success
                          : scheme.destructive)
                      .withValues(alpha: 0.45),
              blurRadius: 6,
            ),
          ],
        ),
        child: const SizedBox.square(dimension: _size),
      ),
    };
    return SizedBox.square(dimension: 16, child: Center(child: mark));
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.line,
    required this.stopped,
    required this.process,
    required this.database,
    required this.onViewLogs,
  });

  final ServerStatus line;
  final bool stopped;
  final FullRestartView process;
  final DatabaseRepairView database;
  final VoidCallback? onViewLogs;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final message = Text(
      line.detail ?? line.message,
      key: const ValueKey('server-status-message'),
      style: theme.textTheme.caption,
      maxLines: stopped ? 3 : 1,
      overflow: TextOverflow.ellipsis,
    );
    if (!stopped) return message;

    final damaged = database.databaseIsDamaged;
    final onRetry = !process.canRestart
        ? null
        : damaged
        ? () => unawaited(confirmDatabaseReset(context, database))
        : () => unawaited(process.restart());

    return UnaColumn(
      gap: GapSize.sm,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        message,
        UnaRow(
          gap: GapSize.sm,
          children: [
            if (onViewLogs != null)
              Expanded(
                child: UnaButton.outline(
                  size: UnaButtonSize.sm,
                  expands: true,
                  onPressed: onViewLogs,
                  leading: const PhosphorIcon(PhosphorIconsRegular.scroll),
                  child: const Text('View Logs'),
                ),
              ),
            Expanded(
              child: UnaButton(
                size: UnaButtonSize.sm,
                expands: true,
                onPressed: onRetry,
                leading: PhosphorIcon(
                  damaged
                      ? PhosphorIconsRegular.database
                      : PhosphorIconsRegular.arrowCounterClockwise,
                ),
                child: Text(damaged ? 'Reset Database' : 'Try Again'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
