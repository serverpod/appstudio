import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:una/una.dart';

import '../session/recent_projects_view.dart';
import '../theme/app_theme.dart';
import '../widgets/list_row_icon.dart';
import 'landing_scaffold.dart';

/// Most recent projects offered on the start page.
///
/// `ProjectSession` already keeps no more than this, so the take below is a
/// guard rather than the rule — the list is a shortcut, not a history.
const _kMaxRecentsShown = 5;

/// Width of the start page's left column: the two ways in.
const _kActionsColumnWidth = 200.0;

/// The window shown once the toolchain is in place and no project is open: a
/// small one, like a welcome window, on the brand picture. The logo and what
/// App Studio is for across the top in white, then the two ways in — white
/// buttons — on the left and the recent projects on the right: an opaque
/// white card in the light theme whatever the app's, filling the window's
/// height and level with the first button.
class StartPage extends StatelessWidget {
  const StartPage({
    super.key,
    required this.session,
    required this.onNewProject,
  });

  final RecentProjectsView session;
  final VoidCallback onNewProject;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final layout = theme.layoutTheme;
    final recents = session.recents.take(_kMaxRecentsShown).toList();
    final margin = layout.gap(GapSize.xl);
    return LandingScaffold(
      brand: true,
      // Less room over the logo than the page's usual margin: the window's
      // title bar is right above it.
      padding: EdgeInsets.fromLTRB(
        margin,
        layout.gap(GapSize.lg),
        margin,
        margin,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const ServerpodLogo(onDark: true),
              const Gap.md(),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    'Build a full-stack app',
                    key: const ValueKey('start-headline'),
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.h4.copyWith(
                      color: kOnLandingBackground,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const Gap.xl(),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: _kActionsColumnWidth,
                  child: _Actions(
                    error: session.error,
                    onNewProject: onNewProject,
                    onOpenProject: session.openProjectPicker,
                  ),
                ),
                const Gap.lg(),
                Expanded(
                  // The light theme in dark mode too: a white card on the
                  // picture, like the buttons beside it.
                  child: UnaTheme(
                    data: buildLightTheme(),
                    child: _RecentProjects(
                      recents: recents,
                      onOpen: session.openPath,
                      onClear: session.clearRecents,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The two things that can be done from here, from the top of their column.
class _Actions extends StatelessWidget {
  const _Actions({
    required this.error,
    required this.onNewProject,
    required this.onOpenProject,
  });

  final String? error;
  final VoidCallback onNewProject;
  final VoidCallback onOpenProject;

  /// Both filled white on the picture, in its deep indigo.
  static const _white = UnaButtonTheme(
    backgroundColor: kOnLandingBackground,
    hoverBackgroundColor: Color(0xFFE6EAF5),
    pressedBackgroundColor: Color(0xFFD5DBEE),
    foregroundColor: kLandingBackgroundInk,
    hoverForegroundColor: kLandingBackgroundInk,
    pressedForegroundColor: kLandingBackgroundInk,
  );

  @override
  Widget build(BuildContext context) {
    return UnaColumn(
      gap: GapSize.sm,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        UnaButton(
          key: const ValueKey('new-project'),
          style: _white,
          onPressed: onNewProject,
          leading: const PhosphorIcon(PhosphorIconsRegular.plus),
          child: const Text('New Project'),
        ),
        UnaButton(
          key: const ValueKey('open-project'),
          style: _white,
          onPressed: onOpenProject,
          leading: const PhosphorIcon(PhosphorIconsRegular.folderOpen),
          child: const Text('Open Project'),
        ),
        if (error case final error?)
          Text(
            error,
            // On the picture, where the theme's red would be too dark.
            style: UnaTheme.of(
              context,
            ).textTheme.muted.copyWith(color: const Color(0xFFFFB4AB)),
          ),
      ],
    );
  }
}

/// The recent projects in a card that fills the height it is given, with a
/// way to clear them at its foot — or, with none, an empty state in the same
/// card.
class _RecentProjects extends StatelessWidget {
  const _RecentProjects({
    required this.recents,
    required this.onOpen,
    required this.onClear,
  });

  final List<String> recents;
  final ValueChanged<String> onOpen;
  final VoidCallback onClear;

  /// Opaque white and unblurred: the light theme's card is see-through, and
  /// the picture showing through it read as grey.
  static const _card = UnaCardTheme(
    backgroundColor: Color(0xFFFFFFFF),
    blur: 0,
  );

  @override
  Widget build(BuildContext context) {
    if (recents.isEmpty) {
      return const UnaCard(
        key: ValueKey('recent-projects'),
        style: _card,
        child: UnaEmpty(
          icon: PhosphorIcon(PhosphorIconsRegular.clockCounterClockwise),
          title: Text('No recent projects'),
          description: Text('Projects you create or open show up here.'),
        ),
      );
    }
    return UnaCard(
      key: const ValueKey('recent-projects'),
      style: _card.copyWith(padding: EdgeInsets.zero),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView.separated(
              itemCount: recents.length,
              separatorBuilder: (_, _) =>
                  const UnaDivider(margin: EdgeInsets.zero),
              itemBuilder: (context, index) {
                final path = recents[index];
                return UnaListTile(
                  leading: const ListRowIcon(PhosphorIconsRegular.folder),
                  title: Text(p.basename(path)),
                  subtitle: Text(path),
                  onTap: () => onOpen(path),
                );
              },
            ),
          ),
          const UnaDivider(margin: EdgeInsets.zero),
          UnaPadding.symmetric(
            horizontal: 3,
            vertical: 1,
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: UnaButton.link(
                size: UnaButtonSize.sm,
                onPressed: onClear,
                child: const Text('Clear Recent Projects'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
