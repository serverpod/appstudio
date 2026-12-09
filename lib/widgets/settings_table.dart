import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

/// One line of a [SettingsTable].
class SettingsTableRow {
  const SettingsTableRow({
    required this.name,
    this.badge,
    required this.trailing,
  });

  final String name;

  /// Sits immediately after the name — a version, a status.
  final Widget? badge;

  /// At the end of the row: a status badge, a size, an action.
  final Widget trailing;
}

/// A section of compact rows: what the thing is, and where it stands.
///
/// Shared by the toolchain setup dialog, Settings → Tools and Settings →
/// Providers. They ask the same question of different subjects, and drawing it
/// three times is what let the setup dialog offer a plain download where the
/// Tools tab said "Update needed".
class SettingsTable extends StatelessWidget {
  const SettingsTable({super.key, required this.rows});

  final List<SettingsTableRow> rows;

  @override
  Widget build(BuildContext context) {
    // Empty is reachable — `ToolchainController.create` falls back to an empty
    // inventory when the probe throws, rather than refusing to launch. Draw
    // nothing instead of a bare card; the surrounding pane is what explains an
    // empty list.
    if (rows.isEmpty) return const SizedBox.shrink();

    return UnaListSection(
      children: [
        for (final row in rows)
          UnaListTile(
            title: Row(
              children: [
                Flexible(
                  child: Text(
                    row.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (row.badge case final badge?) ...[const Gap.sm(), badge],
              ],
            ),
            trailing: row.trailing,
          ),
      ],
    );
  }
}

/// The version badge used by every tool row.
///
/// [replacing] is the version already on this computer when one was found and
/// rejected, rendered as `1.15.13 → 1.18.4`. Without it a too-old copy is
/// indistinguishable from nothing installed, and "OpenCode 1.18.4 — 45 MB"
/// beside a working `opencode` command reads as a failed detection.
Widget versionBadge(Object version, {Object? replacing}) => UnaBadge.secondary(
  child: Text(replacing == null ? '$version' : '$replacing → $version'),
);
