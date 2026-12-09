import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

/// How dialogs dim what is behind them.
///
/// Normally the dialog route draws its own barrier over the whole window. The
/// floating project window (a phone or a tablet beside its panel) is
/// transparent between and around those two shapes, and a barrier there would
/// tint the user's desktop. While [shaped] is true the route's barrier is
/// clear, and the shapes dim themselves instead, from [openDialogs] — so the
/// dimming stays on the panel and the device while the dialog's own shadow
/// still falls across the gaps.
class DialogScrim {
  DialogScrim._();

  /// Set by the project window while its layout is floating.
  static bool shaped = false;

  /// How many dialogs are open through [showAppDialog].
  static final ValueNotifier<int> openDialogs = ValueNotifier<int>(0);
}

/// `showUnaDialog` on the nearest navigator — the one every dialog in App
/// Studio goes through.
///
/// una defaults to the *root* navigator. In the app the two are the same,
/// since there is only the one `UnaApp` navigator. In Widgetbook they are not:
/// each screen is hosted under its own navigator inside Widgetbook's, so a
/// root push lands on Widgetbook itself — covering its controls, and outliving
/// the screen that opened it when the use case changes.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  double? barrierBlurSigma,
}) async {
  final shaped = DialogScrim.shaped;
  DialogScrim.openDialogs.value++;
  try {
    return await showUnaDialog<T>(
      context: context,
      builder: builder,
      barrierDismissible: barrierDismissible,
      barrierColor: shaped ? const Color(0x00000000) : null,
      barrierBlurSigma: shaped ? 0 : barrierBlurSigma,
      useRootNavigator: false,
    );
  } finally {
    DialogScrim.openDialogs.value--;
  }
}
