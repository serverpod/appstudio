import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../theme/app_theme.dart';

/// Shell commands for the user to run themselves, with a copy button.
class CommandBlock extends StatefulWidget {
  const CommandBlock({super.key, required this.command});

  /// One command per line.
  final String command;

  @override
  State<CommandBlock> createState() => _CommandBlockState();
}

class _CommandBlockState extends State<CommandBlock> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.command));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final gap = theme.layoutTheme.gap;
    return UnaCard(
      style: UnaCardTheme(
        backgroundColor: theme.colorScheme.muted,
        padding: EdgeInsetsDirectional.fromSTEB(
          gap(GapSize.md),
          gap(GapSize.xs),
          gap(GapSize.xs),
          gap(GapSize.xs),
        ),
      ),
      // The card's trailing sits at the top, so with several lines the copy
      // button stays in the corner rather than drifting to the middle.
      trailing: UnaIconButton.ghost(
        size: UnaButtonSize.sm,
        icon: PhosphorIcon(
          _copied ? PhosphorIconsRegular.check : PhosphorIconsRegular.copy,
        ),
        semanticLabel: 'Copy',
        tooltip: _copied ? 'Copied' : 'Copy',
        onPressed: _copy,
      ),
      child: Padding(
        // Centres a single line on the button beside it.
        padding: EdgeInsets.symmetric(vertical: gap(GapSize.xs)),
        child: UnaSelectionArea(
          child: Text(
            widget.command,
            style: theme.textTheme.small.copyWith(
              fontFamily: kMonoFont,
              color: theme.colorScheme.foreground,
              // Commands wrap onto several lines, so give them room.
              height: 1.6,
            ),
          ),
        ),
      ),
    );
  }
}
