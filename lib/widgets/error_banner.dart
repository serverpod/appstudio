import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../theme/app_theme.dart';

/// A destructive alert for a failure, with an optional scrollable log.
///
/// The text is selectable — message and log together, as one selection — and
/// a banner with a log carries a copy button that puts the whole failure on
/// the clipboard, so it can be pasted into an issue.
///
/// Selection is a [UnaSelectionArea], as in the server log: it answers ⌘C and
/// ⌘A while it holds focus and lets every other key through, so the form
/// around it keeps Tab, Enter and the menu bar's shortcuts.
class ErrorBanner extends StatefulWidget {
  const ErrorBanner({super.key, required this.message, this.log, this.fullLog});

  final String message;

  /// Command output shown in a capped, scrollable monospace pane.
  final String? log;

  /// Everything the command printed, when [log] is only the part of it that
  /// explains the failure. The copy button takes this over [log].
  final String? fullLog;

  /// The tallest the log pane gets before it scrolls: about ten lines, which
  /// is an exception and the top of its stack, and keeps the banner from
  /// pushing the form below it out of the window.
  static const logMaxHeight = 150.0;

  @override
  State<ErrorBanner> createState() => _ErrorBannerState();
}

class _ErrorBannerState extends State<ErrorBanner> {
  bool _copied = false;

  String? get _copyLog {
    final full = widget.fullLog;
    if (full != null && full.isNotEmpty) return full;
    final log = widget.log;
    return log != null && log.isNotEmpty ? log : null;
  }

  /// The message, then the output in a fence. Markdown, because it is going
  /// into an issue: unfenced, GitHub turns every `#12` frame of a stack trace
  /// into a link to issue 12.
  String get _copyText {
    final log = _copyLog;
    if (log == null) return widget.message;
    return '${widget.message}\n\n```\n$log\n```';
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _copyText));
    if (mounted) setState(() => _copied = true);
  }

  @override
  void didUpdateWidget(ErrorBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message != widget.message ||
        oldWidget.fullLog != widget.fullLog ||
        oldWidget.log != widget.log) {
      _copied = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final log = widget.log;
    final hasLog = log != null && log.isNotEmpty;

    return UnaSelectionArea(
      child: UnaAlert.destructive(
        icon: const PhosphorIcon(PhosphorIconsRegular.warningCircle),
        // The description role, not the title: failure messages wrap, and a
        // paragraph set at the title's weight reads as shouting.
        description: Text(widget.message),
        trailing: hasLog
            // Out of the selection: a drag across the banner should not pick
            // up the button, and ⌘A should not paint it.
            ? SelectionContainer.disabled(
                child: UnaIconButton.ghost(
                  size: UnaButtonSize.sm,
                  semanticLabel: 'Copy error and output',
                  tooltip: _copied ? 'Copied' : 'Copy error and output',
                  icon: PhosphorIcon(
                    _copied
                        ? PhosphorIconsRegular.check
                        : PhosphorIconsRegular.copy,
                  ),
                  onPressed: _copy,
                ),
              )
            : null,
        bottom: hasLog
            ? Padding(
                padding: EdgeInsets.only(
                  top: theme.layoutTheme.gap(GapSize.sm),
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxHeight: ErrorBanner.logMaxHeight,
                  ),
                  child: SingleChildScrollView(
                    child: SizedBox(
                      width: double.infinity,
                      child: Text(
                        log,
                        style: theme.textTheme.caption.copyWith(
                          fontFamily: kMonoFont,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ),
                ),
              )
            : null,
      ),
    );
  }
}
