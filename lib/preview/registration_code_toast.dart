import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../theme/app_theme.dart';

/// Alert shown over the preview when the server logs a verification code.
///
/// Stays put until a new code arrives or the user dismisses it — signing up
/// means switching to the server log to read the code otherwise.
class RegistrationCodeToast extends StatefulWidget {
  const RegistrationCodeToast({
    super.key,
    required this.code,
    required this.onDismiss,
  });

  final String code;
  final VoidCallback onDismiss;

  @override
  State<RegistrationCodeToast> createState() => _RegistrationCodeToastState();
}

class _RegistrationCodeToastState extends State<RegistrationCodeToast> {
  static const _copiedFeedback = Duration(seconds: 2);

  bool _copied = false;
  Timer? _copiedTimer;

  @override
  void didUpdateWidget(covariant RegistrationCodeToast oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.code != widget.code) {
      _copiedTimer?.cancel();
      _copied = false;
    }
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    _copiedTimer?.cancel();
    _copiedTimer = Timer(_copiedFeedback, () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final textStyle = theme.textTheme.small.copyWith(color: scheme.foreground);

    // A surface that floats over the preview, so it takes the popover's skin:
    // its fill, hairline and shadow, which read over the page in both themes.
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: UnaSurface(
        child: UnaRow(
          gap: GapSize.xs,
          children: [
            PhosphorIcon(
              PhosphorIconsRegular.envelopeSimple,
              size: theme.style.buttonIconSize,
              color: scheme.foreground,
            ),
            Expanded(
              child: Text.rich(
                TextSpan(
                  text: 'Verification code ',
                  children: [
                    TextSpan(
                      text: widget.code,
                      style: textStyle.copyWith(
                        fontFamily: kMonoFont,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textStyle,
              ),
            ),
            UnaButton.ghost(
              size: UnaButtonSize.sm,
              onPressed: _copy,
              leading: PhosphorIcon(
                _copied
                    ? PhosphorIconsRegular.check
                    : PhosphorIconsRegular.copy,
              ),
              child: Text(_copied ? 'Copied' : 'Copy'),
            ),
            UnaIconButton.ghost(
              size: UnaButtonSize.sm,
              icon: const PhosphorIcon(PhosphorIconsRegular.x),
              semanticLabel: 'Dismiss',
              tooltip: 'Dismiss',
              onPressed: widget.onDismiss,
            ),
          ],
        ),
      ),
    );
  }
}
