import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../session/external_editors_view.dart';

/// "Open in …" for the external editors the project was configured for and
/// that are installed: the first of them as a button, the rest in a menu
/// beside it.
///
/// The first is the one the user picked when creating the project (the list
/// is in preference order), so a project set up for one editor shows one
/// plain button. Ghost buttons, the arrow saying the project opens in
/// another app. Draws nothing when there are none.
class OpenInEditorButtons extends StatelessWidget {
  const OpenInEditorButtons({super.key, required this.editors});

  final ExternalEditorsView editors;

  static const _waiting = 'Waiting for your project to start';

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: editors,
      builder: (context, _) {
        final available = editors.editors;
        if (available.isEmpty) return const SizedBox.shrink();
        final canOpen = editors.canOpen;
        final featured = available.first;
        final others = available.skip(1).toList();

        final button = UnaButton.ghost(
          size: UnaButtonSize.sm,
          onPressed: canOpen ? () => unawaited(editors.open(featured)) : null,
          trailing: const PhosphorIcon(PhosphorIconsRegular.arrowUpRight),
          child: Text('Open in ${featured.label}'),
        );
        final main = canOpen
            ? button
            : UnaTooltip(
                builder: (context) => const Text(_waiting),
                child: button,
              );
        if (others.isEmpty) return main;

        return UnaRow(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: main),
            UnaDropdownMenu(
              items: [
                for (final editor in others)
                  UnaMenuItem(
                    leading: const PhosphorIcon(
                      PhosphorIconsRegular.arrowSquareOut,
                    ),
                    onPressed: () => unawaited(editors.open(editor)),
                    child: Text('Open in ${editor.label}'),
                  ),
              ],
              builder: (context, controller, _) => UnaIconButton.ghost(
                size: UnaButtonSize.sm,
                icon: const PhosphorIcon(PhosphorIconsRegular.caretDown),
                semanticLabel: 'Other editors',
                tooltip: canOpen ? 'Open in another editor' : _waiting,
                onPressed: canOpen ? controller.toggle : null,
              ),
            ),
          ],
        );
      },
    );
  }
}
