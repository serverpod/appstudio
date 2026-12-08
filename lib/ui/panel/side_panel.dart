import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../../cloud/cloud_publish.dart';
import '../../platform/app_window.dart';
import '../../preview/preview_device.dart';
import '../../preview/preview_mode_controller.dart';
import '../../preview/project_window_geometry.dart';
import '../../process/database_repair_view.dart';
import '../../process/full_restart_view.dart';
import '../../runner/runner_actions_view.dart';
import '../../runner/server_status.dart';
import '../../session/external_editors_view.dart';
import '../full_restart_button.dart';
import '../hot_restart_button.dart';
import '../open_in_editor_buttons.dart';
import '../publish_to_cloud_button.dart';
import '../server_log/log_view_controller.dart';
import '../toolchain/tools_view.dart';
import 'stack_status_card.dart';
import 'window_buttons.dart';

/// Everything the project window offers besides the preview itself: the
/// project's name and a way back to the start page, the full stack's status,
/// the preview's device, orientation and theme, the restarts, "Open in …",
/// Publish to Cloud, and the logs.
///
/// Three arrangements, which [geometry] picks:
/// - **Beside a phone or a tablet**, floating: a rounded panel the height of
///   the device. Opening the logs widens it with the log in a column on its
///   left, so the device beside it stays where it is.
/// - **Under a landscape phone**, floating: its top part (title and status)
///   on the left half, its bottom part (controls) on the right. The log
///   takes the whole panel instead of widening it.
/// - **Docked** beside a desktop preview, in an ordinary window whose title
///   bar carries the project's name.
///
/// Floating, the window has no title bar: the panel's title row is where it
/// is dragged from, and it carries the window's own buttons.
class SidePanel extends StatelessWidget {
  const SidePanel({
    super.key,
    required this.geometry,
    required this.projectName,
    required this.onCloseProject,
    required this.onWindowDrag,
    required this.onWindowButton,
    required this.previewMode,
    required this.status,
    required this.restart,
    required this.database,
    required this.actions,
    required this.editors,
    required this.publisher,
    required this.logView,
    required this.log,
    required this.tools,
    required this.onManageTools,
  });

  final ProjectWindowGeometry geometry;
  final String projectName;
  final VoidCallback onCloseProject;

  /// Null when the window has a title bar of its own.
  final VoidCallback? onWindowDrag;
  final ValueChanged<WindowButton>? onWindowButton;

  final PreviewModeController previewMode;

  /// What the full stack is doing, for the status card.
  final ServerStatusView status;
  final FullRestartView restart;
  final DatabaseRepairView database;

  /// Hot Restart.
  final RunnerActionsView actions;

  final ExternalEditorsView editors;
  final CloudPublisher publisher;

  /// Whether the logs are open; Show/Hide Logs and View Logs set it.
  final LogViewController logView;

  /// The logs, shown while [logView] is visible: `LogPanel` in the app.
  final Widget log;

  /// For the one warning the panel may carry: a required tool App Studio
  /// cannot supply. It never reaches first-run setup, so this is the only
  /// place it surfaces.
  final ToolsView tools;
  final VoidCallback onManageTools;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final pad = theme.layoutTheme.gap(GapSize.md);
    final logsOpen = geometry.logsOpen;

    final header = _PanelHeader(
      // Docked, the window's own title bar names the project.
      title: geometry.floating ? projectName : null,
      onCloseProject: onCloseProject,
      onWindowDrag: onWindowDrag,
      onWindowButton: onWindowButton,
    );
    final warning = _MissingToolsWarning(tools: tools, onOpen: onManageTools);
    final statusCard = StackStatusCard(
      status: status,
      process: restart,
      database: database,
      onViewLogs: logsOpen ? null : () => logView.visible = true,
    );
    final preview = _PreviewControls(mode: previewMode);
    final actionButtons = _Actions(
      actions: actions,
      restart: restart,
      editors: editors,
      publisher: publisher,
    );
    final logsButton = _LogsButton(view: logView, open: logsOpen);

    Widget padded(Widget child, {bool scroll = false}) {
      final inner = Padding(padding: EdgeInsets.all(pad), child: child);
      return scroll ? SingleChildScrollView(child: inner) : inner;
    }

    final Widget body;
    if (geometry.placement == PanelPlacement.below) {
      body = logsOpen
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                const UnaDivider(margin: EdgeInsets.zero),
                Expanded(child: log),
                const UnaDivider(margin: EdgeInsets.zero),
                padded(logsButton),
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      header,
                      Expanded(
                        child: padded(
                          UnaColumn(
                            gap: GapSize.md,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [warning, statusCard],
                          ),
                          scroll: true,
                        ),
                      ),
                    ],
                  ),
                ),
                _verticalRule(scheme),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: padded(
                          UnaColumn(
                            gap: GapSize.lg,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [preview, actionButtons],
                          ),
                          scroll: true,
                        ),
                      ),
                      padded(logsButton),
                    ],
                  ),
                ),
              ],
            );
    } else {
      final controls = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: padded(
              UnaColumn(
                gap: GapSize.lg,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [warning, statusCard, preview, actionButtons],
              ),
              scroll: true,
            ),
          ),
          const UnaDivider(margin: EdgeInsets.zero),
          padded(logsButton),
        ],
      );
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const UnaDivider(margin: EdgeInsets.zero),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // The rule is inside the log's width, so the controls keep
                // theirs exactly.
                if (logsOpen)
                  SizedBox(
                    width: kPanelLogWidth,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [Expanded(child: log), _verticalRule(scheme)],
                    ),
                  ),
                Expanded(child: controls),
              ],
            ),
          ),
        ],
      );
    }

    if (!geometry.floating) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.sidebar,
          border: BorderDirectional(end: BorderSide(color: scheme.border)),
        ),
        child: body,
      );
    }
    return FloatingSurface(child: body);
  }

  static Widget _verticalRule(UnaColorScheme scheme) =>
      SizedBox(width: 1, child: ColoredBox(color: scheme.border));
}

/// The look of something floating on the desktop in the see-through window:
/// a rounded, opaque panel with a hairline and a drop shadow, as a window of
/// its own would have.
class FloatingSurface extends StatelessWidget {
  const FloatingSurface({super.key, required this.child});

  final Widget child;

  /// The panel's corners. The dialog scrim follows them.
  static BorderRadius radiusOf(UnaThemeData theme) => theme.radii.xl2;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final radius = radiusOf(theme);
    return DecoratedBox(
      decoration: ShadowDecoration.box(
        color: scheme.background,
        borderRadius: radius,
        border: Border.all(color: scheme.border),
        shadows: dark
            ? theme.style.floatingShadowDark ?? theme.style.floatingShadow
            : theme.style.floatingShadow,
      ),
      child: ClipRRect(borderRadius: radius, child: child),
    );
  }
}

class _PanelHeader extends StatelessWidget {
  const _PanelHeader({
    required this.title,
    required this.onCloseProject,
    required this.onWindowDrag,
    required this.onWindowButton,
  });

  final String? title;
  final VoidCallback onCloseProject;
  final VoidCallback? onWindowDrag;
  final ValueChanged<WindowButton>? onWindowButton;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final buttons = onWindowButton;
    final drag = onWindowDrag;
    final row = Padding(
      padding: EdgeInsetsDirectional.symmetric(
        horizontal: theme.layoutTheme.gap(GapSize.md),
        vertical: theme.layoutTheme.gap(GapSize.sm),
      ),
      child: UnaRow(
        gap: GapSize.sm,
        children: [
          if (buttons != null) ...[
            WindowButtons(onPressed: buttons, leading: true),
          ],
          UnaIconButton.ghost(
            icon: const PhosphorIcon(PhosphorIconsRegular.caretLeft),
            semanticLabel: 'Close project',
            tooltip: 'Close project',
            onPressed: onCloseProject,
          ),
          Expanded(
            child: title == null
                ? const SizedBox.shrink()
                : Semantics(
                    header: true,
                    child: Text(
                      title!,
                      key: const ValueKey('panel-title'),
                      style: theme.textTheme.large,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
          ),
          if (buttons != null)
            WindowButtons(onPressed: buttons, leading: false),
        ],
      ),
    );
    if (drag == null) return row;
    // The title row is the window's title bar: pressing on anything in it
    // that is not a button moves the window.
    return GestureDetector(
      key: const ValueKey('panel-drag-area'),
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => drag(),
      child: row,
    );
  }
}

class _PreviewControls extends StatelessWidget {
  const _PreviewControls({required this.mode});

  final PreviewModeController mode;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: mode,
      builder: (context, _) {
        final isDevice = mode.view.isDevice;
        final theme = UnaSegmentedControl<Brightness>(
          expands: true,
          value: mode.previewBrightness,
          onChanged: mode.setPreviewBrightness,
          segments: const [
            UnaSegment(
              value: Brightness.light,
              icon: PhosphorIcon(PhosphorIconsRegular.sun),
              label: Text('Light'),
              tooltip: 'Preview in light mode',
            ),
            UnaSegment(
              value: Brightness.dark,
              icon: PhosphorIcon(PhosphorIconsRegular.moon),
              label: Text('Dark'),
              tooltip: 'Preview in dark mode',
            ),
          ],
        );
        return UnaColumn(
          gap: GapSize.sm,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SectionLabel('Preview'),
            UnaSegmentedControl<PreviewDevice>(
              expands: true,
              value: mode.device,
              onChanged: mode.setDevice,
              segments: const [
                UnaSegment(
                  value: PreviewDevice.phone,
                  icon: PhosphorIcon(PhosphorIconsRegular.deviceMobile),
                  label: Text('Phone'),
                ),
                UnaSegment(
                  value: PreviewDevice.tablet,
                  icon: PhosphorIcon(PhosphorIconsRegular.deviceTablet),
                  label: Text('Tablet'),
                ),
                UnaSegment(
                  value: PreviewDevice.desktop,
                  icon: PhosphorIcon(PhosphorIconsRegular.desktop),
                  label: Text('Desktop'),
                ),
              ],
            ),
            if (isDevice)
              UnaRow(
                gap: GapSize.sm,
                children: [
                  Expanded(
                    child: UnaSegmentedControl<PreviewOrientation>(
                      expands: true,
                      value: mode.orientation,
                      onChanged: mode.setOrientation,
                      segments: const [
                        UnaSegment(
                          value: PreviewOrientation.portrait,
                          label: Text('Portrait'),
                        ),
                        UnaSegment(
                          value: PreviewOrientation.landscape,
                          label: Text('Landscape'),
                        ),
                      ],
                    ),
                  ),
                  Expanded(child: theme),
                ],
              )
            else
              theme,
          ],
        );
      },
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({
    required this.actions,
    required this.restart,
    required this.editors,
    required this.publisher,
  });

  final RunnerActionsView actions;
  final FullRestartView restart;
  final ExternalEditorsView editors;
  final CloudPublisher publisher;

  @override
  Widget build(BuildContext context) {
    return UnaColumn(
      gap: GapSize.sm,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionLabel('Actions'),
        UnaRow(
          gap: GapSize.sm,
          children: [
            Expanded(child: HotRestartButton(actions: actions)),
            Expanded(child: FullRestartButton(process: restart)),
          ],
        ),
        OpenInEditorButtons(editors: editors),
        PublishToCloudButton(publisher: publisher, expands: true),
      ],
    );
  }
}

class _LogsButton extends StatelessWidget {
  const _LogsButton({required this.view, required this.open});

  final LogViewController view;
  final bool open;

  @override
  Widget build(BuildContext context) {
    return UnaButton.ghost(
      expands: true,
      onPressed: view.toggleVisible,
      leading: PhosphorIcon(
        open ? PhosphorIconsFill.scroll : PhosphorIconsRegular.scroll,
      ),
      child: Text(open ? 'Hide Logs' : 'Show Logs'),
    );
  }
}

/// "2 tools missing", with a way to Settings → Tools. Nothing while the
/// toolchain is complete.
class _MissingToolsWarning extends StatelessWidget {
  const _MissingToolsWarning({required this.tools, required this.onOpen});

  final ToolsView tools;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) {
        final missing = tools.inventory.missingRequired.length;
        if (missing == 0) return const SizedBox.shrink();
        return UnaAlert.destructive(
          icon: const PhosphorIcon(PhosphorIconsRegular.warningCircle),
          title: Text(
            missing == 1 ? 'A tool is missing' : '$missing tools are missing',
          ),
          trailing: UnaButton.outline(
            size: UnaButtonSize.sm,
            onPressed: onOpen,
            child: const Text('Settings'),
          ),
        );
      },
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    return Text(
      text,
      style: theme.textTheme.small.copyWith(
        color: theme.colorScheme.mutedForeground,
        fontWeight: FontWeight.w500,
      ),
    );
  }
}
