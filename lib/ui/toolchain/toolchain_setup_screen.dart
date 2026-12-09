import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../landing_scaffold.dart';
import 'toolchain_notices.dart';
import 'toolchain_setup_dialog.dart';
import 'tools_view.dart';

/// First-run gate: the whole screen until the tools are in place.
///
/// It used to be the setup dialog floating over the start page, which offered a
/// New Project button that could not work — nothing can be created or opened
/// without a Flutter SDK and the Serverpod CLI. Owning the screen means there is
/// only ever one thing to do.
///
/// The body is the app's name and a spinner; every step is a dialog over it.
class ToolchainSetupScreen extends StatefulWidget {
  const ToolchainSetupScreen({super.key, required this.toolchains});

  final ToolsView toolchains;

  @override
  State<ToolchainSetupScreen> createState() => _ToolchainSetupScreenState();
}

class _ToolchainSetupScreenState extends State<ToolchainSetupScreen> {
  @override
  void initState() {
    super.initState();
    // Pushing a route from inside a build is illegal, and the first step may
    // be ready fast enough to try.
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_drive()));
  }

  /// Every step setup can take, in order, until nothing is left or the user
  /// quits:
  ///
  ///  1. Tools an earlier build installed into Application Support: say that
  ///     this is changing — unless a Flutter is already on the Mac, in which
  ///     case nothing changes for the user — then remove them.
  ///  2. A Flutter the user installed that is too old: ask them to update it.
  ///     It comes before the install, because the Serverpod CLI is installed
  ///     with that Flutter's `dart`.
  ///  3. Everything App Studio can install itself: look up the versions, then
  ///     show the plan.
  ///
  /// Every dialog blocks on the user, so the loop cannot spin: it turns over
  /// only when someone presses a button, or an install left something to do.
  Future<void> _drive() async {
    final toolchains = widget.toolchains;
    while (true) {
      if (!mounted || !toolchains.needsSetup) return;
      if (toolchains.needsFlutterNotice) {
        // Closes on Continue, or once Check again finds a shim — which needs
        // nothing recorded: the next probe finds it again.
        final continued = await showFlutterShimNotice(
          context,
          toolchains: toolchains,
        );
        if (!mounted) return;
        if (continued) await toolchains.acknowledgeFlutterNotice();
        continue;
      }
      if (toolchains.inventory.legacyInstallFound) {
        // The notice is about App Studio no longer using its own Flutter. With
        // one already on the Mac, App Studio simply uses that and there is
        // nothing to announce — the old copies go quietly. A Flutter that is
        // too old gets the update prompt next, which says what it needs.
        if (!toolchains.inventory.flutterFound) {
          await showLegacyInstallNotice(context);
          if (!mounted) return;
        }
        final error = await toolchains.removeLegacyInstall();
        if (!mounted) return;
        if (error != null) {
          await showToolchainSetupErrorDialog(
            context,
            title: 'Could not remove the old tools',
            message: error,
          );
        }
        continue;
      }

      if (toolchains.inventory.needsManualUpdate.isNotEmpty) {
        await showManualUpdateDialog(context, toolchains: toolchains);
        continue;
      }

      final error = await toolchains.preflight();
      if (!mounted) return;
      if (error != null) {
        await showToolchainSetupErrorDialog(context, message: error);
        continue;
      }
      // The plan dialog only closes itself once an install has run, so raising
      // an empty one would strand a modal over the shell that main.dart has
      // already switched to.
      if (toolchains.inventory.installable.isEmpty) return;
      await showToolchainSetupDialog(context, toolchains: toolchains);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LandingScaffold(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AppTitle(subtitle: 'Setting up'),
          Expanded(
            child: Center(
              child: UnaSpinner(
                color: UnaTheme.of(context).colorScheme.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
