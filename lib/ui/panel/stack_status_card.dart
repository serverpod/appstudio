import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../../process/database_repair_view.dart';
import '../../process/full_restart_view.dart';
import '../../runner/server_status.dart';
import '../../util/open_url.dart';
import '../../widgets/list_row_icon.dart';
import '../reset_database_dialog.dart';

/// The project's full stack — server, database, app — as three rows, each
/// with a light: green while it is up, red while it is down, a spinner while
/// it is on its way.
///
/// The app's row goes by the app's own name, with its address as a link that
/// opens it in the browser.
///
/// Under the rows, only once the stack is down: why, with a way back — **Try
/// Again** (a Full Restart), or **Reset Database** when the local database is
/// damaged and another go would fail the same way — and **View Logs** beside
/// it. Nothing while it runs or is on its way: the rows' lights and the
/// preview's loading screen already say that.
class StackStatusCard extends StatefulWidget {
  const StackStatusCard({
    super.key,
    required this.status,
    required this.process,
    required this.database,
    required this.onViewLogs,
    this.onOpenLink = openUrl,
  });

  final ServerStatusView status;
  final FullRestartView process;
  final DatabaseRepairView database;

  /// Null while the logs are already showing.
  final VoidCallback? onViewLogs;

  /// Opens the app's address; the system browser in the app.
  final ValueChanged<Uri> onOpenLink;

  @override
  State<StackStatusCard> createState() => _StackStatusCardState();
}

class _StackStatusCardState extends State<StackStatusCard> {
  @override
  Widget build(BuildContext context) {
    final StackStatusCard(:status, :process, :database, :onViewLogs) = widget;
    return ListenableBuilder(
      listenable: Listenable.merge([status, process, database]),
      builder: (context, _) {
        final line = status.serverStatus;
        final stack = status.stackStatus;
        final stopped =
            line.kind == ServerStatusKind.stopped && !process.isTransitioning;
        // No heading: three rows named Server, Database and the app say what
        // they are.
        return UnaListSection(
          // A panel whose rules run edge to edge.
          dividerIndent: 0,
          footer: stopped
              ? _Footer(
                  line: line,
                  process: process,
                  database: database,
                  onViewLogs: onViewLogs,
                )
              : null,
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
              onOpenLink: widget.onOpenLink,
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
    this.onOpenLink,
  });

  final IconData icon;
  final String name;
  final StackPart part;
  final ValueChanged<Uri>? onOpenLink;

  @override
  Widget build(BuildContext context) {
    final state = switch (part.state) {
      StackPartState.up => 'up',
      StackPartState.down => 'down',
      StackPartState.busy => 'starting',
    };
    final title = part.title ?? name;
    final link = part.link;
    final open = onOpenLink;
    return Semantics(
      label: '$title $state: ${part.caption}',
      // The link stays reachable on its own.
      excludeSemantics: link == null || open == null,
      child: UnaListTile(
        leading: ListRowIcon(icon),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: link != null && open != null
            ? _Link(
                key: const ValueKey('stack-app-link'),
                text: part.caption,
                onTap: () => open(link),
              )
            : Text(part.caption),
        trailing: StackLight(state: part.state),
      ),
    );
  }
}

/// The app's address: underlined under the pointer, with an arrow out to the
/// top right — it opens in the browser, not here.
class _Link extends StatefulWidget {
  const _Link({super.key, required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  State<_Link> createState() => _LinkState();
}

class _LinkState extends State<_Link> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final color = theme.colorScheme.tint;
    final style = DefaultTextStyle.of(context).style.copyWith(
      color: color,
      decoration: _hovered ? TextDecoration.underline : TextDecoration.none,
      decorationColor: color,
    );
    return Semantics(
      link: true,
      label: 'Open ${widget.text} in the browser',
      excludeSemantics: true,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  widget.text,
                  style: style,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 2),
              PhosphorIcon(
                PhosphorIconsBold.arrowUpRight,
                size: (style.fontSize ?? 12) * 0.85,
                color: color,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A part's light: a green dot, a red dot, or a spinner.
class StackLight extends StatelessWidget {
  const StackLight({super.key, required this.state});

  final StackPartState state;

  static const _size = 10.0;

  /// A vivid green that reads as lit. The theme's `success` is tuned for
  /// text on the page, which in light mode makes it a dull, dark green as a
  /// light; these are the system greens.
  static const _greenLight = Color(0xFF28CD41);
  static const _greenDark = Color(0xFF30D158);

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final Widget mark = switch (state) {
      StackPartState.busy => UnaSpinner(size: 14, color: scheme.primary),
      StackPartState.up || StackPartState.down => _lit(
        state == StackPartState.up
            ? (dark ? _greenDark : _greenLight)
            : scheme.destructive,
      ),
    };
    return SizedBox.square(dimension: 16, child: Center(child: mark));
  }

  /// A dot with a glow in its own colour: a tight halo and a wider bloom.
  static Widget _lit(Color color) => DecoratedBox(
    decoration: ShadowDecoration.box(
      color: color,
      shape: BoxShape.circle,
      shadows: [
        BoxShadow(color: color.withValues(alpha: 0.7), blurRadius: 4),
        BoxShadow(
          color: color.withValues(alpha: 0.45),
          blurRadius: 10,
          spreadRadius: 1,
        ),
      ],
    ),
    child: const SizedBox.square(dimension: _size),
  );
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.line,
    required this.process,
    required this.database,
    required this.onViewLogs,
  });

  final ServerStatus line;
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
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );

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
                      : PhosphorIconsRegular.arrowsCounterClockwise,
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

/// The stack in the minimized panel: each part a small card along [axis], its
/// icon over its light — in a row of them, under a landscape phone, the light
/// beside the icon, in a pill, since the strip is too short for both stacked.
/// The name and state are in a tooltip. The app's card opens its address
/// once it has one, as the full card's link does.
class StackStatusIcons extends StatelessWidget {
  const StackStatusIcons({
    super.key,
    required this.status,
    this.axis = Axis.vertical,
    this.onOpenLink = openUrl,
  });

  final ServerStatusView status;
  final Axis axis;
  final ValueChanged<Uri> onOpenLink;

  @override
  Widget build(BuildContext context) {
    final gap = UnaTheme.of(context).layoutTheme.gap(GapSize.sm);
    return ListenableBuilder(
      listenable: status,
      builder: (context, _) {
        final stack = status.stackStatus;
        return Flex(
          direction: axis,
          mainAxisSize: MainAxisSize.min,
          spacing: gap,
          children: [
            _StackIcon(
              axis: axis,
              key: const ValueKey('stack-icon-server'),
              icon: PhosphorIconsRegular.hardDrives,
              name: 'Server',
              part: stack.server,
            ),
            _StackIcon(
              axis: axis,
              key: const ValueKey('stack-icon-database'),
              icon: PhosphorIconsRegular.database,
              name: 'Database',
              part: stack.database,
            ),
            _StackIcon(
              axis: axis,
              key: const ValueKey('stack-icon-app'),
              icon: PhosphorIconsRegular.deviceMobile,
              name: 'App',
              part: stack.app,
              onOpenLink: onOpenLink,
            ),
          ],
        );
      },
    );
  }
}

class _StackIcon extends StatelessWidget {
  const _StackIcon({
    super.key,
    required this.axis,
    required this.icon,
    required this.name,
    required this.part,
    this.onOpenLink,
  });

  final Axis axis;
  final IconData icon;
  final String name;
  final StackPart part;
  final ValueChanged<Uri>? onOpenLink;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final vertical = axis == Axis.vertical;
    final title = part.title ?? name;
    final link = part.link;
    final open = onOpenLink;
    final tap = link != null && open != null ? () => open(link) : null;
    // The light goes under the icon in a column, beside it in a row.
    Widget item = UnaCard(
      style: UnaCardTheme(
        padding: vertical
            ? const EdgeInsets.symmetric(vertical: 6)
            : const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        borderRadius: vertical ? theme.radii.lg : theme.radii.full,
      ),
      child: Center(
        widthFactor: vertical ? null : 1,
        heightFactor: 1,
        child: Flex(
          direction: vertical ? Axis.vertical : Axis.horizontal,
          mainAxisSize: MainAxisSize.min,
          spacing: vertical ? 2 : 4,
          children: [
            ListRowIcon(icon),
            StackLight(state: part.state),
          ],
        ),
      ),
    );
    // A column's cards are as wide as the strip.
    if (vertical) item = SizedBox(width: double.infinity, child: item);
    if (tap != null) {
      item = MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: tap,
          child: item,
        ),
      );
    }
    return UnaTooltip(
      builder: (context) => Text('$title — ${part.caption}'),
      child: Semantics(
        label: '$title: ${part.caption}',
        button: tap != null,
        onTap: tap,
        excludeSemantics: true,
        child: item,
      ),
    );
  }
}
