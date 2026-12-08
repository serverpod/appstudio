import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../../uninstall/uninstall_result.dart';
import '../landing_scaffold.dart';

/// The last thing App Studio shows: everything is gone, you can delete the app.
///
/// Deliberately a dead end — no buttons, no way back. The session is torn down,
/// the toolchain is deleted and preferences are cleared, so every control the
/// app normally offers would either fail or silently recreate what was just
/// removed. A screen that only tells the truth is better than one that looks
/// operable and is not.
///
/// In the same plain window as the start page and the setup screen: with no
/// project, no toolchain and no session, this is the app back at its own front
/// door.
class UninstalledScreen extends StatelessWidget {
  const UninstalledScreen({super.key, required this.result});

  final UninstallResult result;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final clean = result.isClean;

    return LandingScaffold(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppTitle(),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                child: UnaEmpty(
                  icon: PhosphorIcon(
                    clean
                        ? PhosphorIconsRegular.checkCircle
                        : PhosphorIconsRegular.info,
                  ),
                  iconColor: clean ? scheme.success : scheme.warning,
                  title: Text(
                    clean
                        ? 'App Studio has been uninstalled'
                        : 'App Studio has been mostly uninstalled',
                  ),
                  description: UnaColumn(
                    gap: GapSize.sm,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        clean
                            ? 'All supporting files have been deleted. You can '
                                  'now safely $removeAppNow.'
                            : 'Most supporting files have been deleted. You '
                                  'can now safely $removeAppNow.',
                        textAlign: TextAlign.center,
                      ),
                      // Never claim a clean uninstall that did not happen —
                      // someone deleting an app for privacy reasons deserves
                      // to know what is still on their disk.
                      if (!clean)
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'These steps did not complete:',
                              style: theme.textTheme.small.copyWith(
                                color: scheme.foreground,
                              ),
                              textAlign: TextAlign.center,
                            ),
                            for (final failure in result.failures)
                              Text('• $failure', textAlign: TextAlign.center),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown while the uninstall runs. Brief, but the teardown can take a few
/// seconds and a frozen IDE would read as a hang.
///
/// In the same window as [UninstalledScreen], which it hands straight over
/// to: two treatments across one uninstall would read as the window being
/// replaced twice.
class UninstallingScreen extends StatelessWidget {
  const UninstallingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    return LandingScaffold(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppTitle(),
          Expanded(
            child: Center(
              child: Text('Uninstalling…', style: theme.textTheme.muted),
            ),
          ),
        ],
      ),
    );
  }
}
