import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:una/una.dart';

import '../session/recent_projects_view.dart';
import 'landing_scaffold.dart';

/// Most recent projects offered on the start page.
///
/// `ProjectSession` already keeps no more than this, so the take below is a
/// guard rather than the rule — the list is a shortcut, not a history.
const _kMaxRecentsShown = 5;

/// Width of the start page's left column: the name and the two ways in.
const _kActionsColumnWidth = 220.0;

/// The window shown once the toolchain is in place and no project is open: a
/// small one, like a welcome window, with the two ways in on the left and the
/// recent projects on the right.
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
    final recents = session.recents.take(_kMaxRecentsShown).toList();
    return LandingScaffold(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _kActionsColumnWidth,
            child: _Actions(
              error: session.error,
              onNewProject: onNewProject,
              onOpenProject: session.openProjectPicker,
            ),
          ),
          const Gap.xl(),
          Expanded(
            child: _RecentProjects(
              recents: recents,
              onOpen: session.openPath,
              onClear: session.clearRecents,
            ),
          ),
        ],
      ),
    );
  }
}

/// The name, then the two things that can be done from here.
class _Actions extends StatelessWidget {
  const _Actions({
    required this.error,
    required this.onNewProject,
    required this.onOpenProject,
  });

  final String? error;
  final VoidCallback onNewProject;
  final VoidCallback onOpenProject;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    return UnaColumn(
      gap: GapSize.lg,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AppTitle(subtitle: 'Full-stack Flutter apps'),
        UnaColumn(
          gap: GapSize.sm,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            UnaButton(
              onPressed: onNewProject,
              leading: const PhosphorIcon(PhosphorIconsRegular.plus),
              child: const Text('New Project…'),
            ),
            UnaButton.outline(
              onPressed: onOpenProject,
              leading: const PhosphorIcon(PhosphorIconsRegular.folderOpen),
              child: const Text('Open Project…'),
            ),
          ],
        ),
        if (error case final error?)
          Text(
            error,
            style: theme.textTheme.muted.copyWith(
              color: theme.colorScheme.destructive,
            ),
          ),
      ],
    );
  }
}

class _RecentProjects extends StatelessWidget {
  const _RecentProjects({
    required this.recents,
    required this.onOpen,
    required this.onClear,
  });

  final List<String> recents;
  final ValueChanged<String> onOpen;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    if (recents.isEmpty) {
      return const UnaCard(
        child: UnaEmpty(
          icon: PhosphorIcon(PhosphorIconsRegular.clockCounterClockwise),
          title: Text('No recent projects'),
          description: Text('Projects you create or open show up here.'),
        ),
      );
    }
    return SingleChildScrollView(
      child: UnaListSection(
        header: const Text('Recent projects'),
        headerTrailing: UnaButton.link(
          size: UnaButtonSize.sm,
          onPressed: onClear,
          child: const Text('Clear'),
        ),
        children: [
          for (final path in recents)
            UnaListTile(
              leading: const UnaIconTile(
                icon: PhosphorIcon(PhosphorIconsRegular.folder),
              ),
              title: Text(p.basename(path)),
              subtitle: Text(path),
              onTap: () => onOpen(path),
            ),
        ],
      ),
    );
  }
}
