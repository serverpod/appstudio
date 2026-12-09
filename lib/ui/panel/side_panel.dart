import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import '../../cloud/cloud_publish.dart';
import '../../platform/app_window.dart';
import '../../preview/preview_device.dart';
import '../../preview/preview_mode_controller.dart';
import '../../platform/shortcut_hint.dart';
import '../../preview/project_window_geometry.dart';
import '../../process/database_repair_view.dart';
import '../../process/full_restart_view.dart';
import '../../runner/runner_actions_view.dart';
import '../../runner/server_status.dart';
import '../../session/external_editors_view.dart';
import '../../theme/app_theme.dart';
import '../full_restart_button.dart';
import '../hot_restart_button.dart';
import '../open_in_editor_buttons.dart';
import '../publish_to_cloud_button.dart';
import '../server_log/log_view_controller.dart';
import '../toolchain/tools_view.dart';
import '../../widgets/panel_action_button.dart';
import '../../widgets/panel_button_group.dart';
import 'stack_status_card.dart';
import 'window_buttons.dart';

/// Everything the project window offers besides the preview itself.
///
/// The title row carries the window's buttons, a way back to the start page
/// and the project's name. Under it, a row of actions: Hot Restart and Full
/// Restart as one group, the logs on their own, and "Open in …" at the end.
/// Then the full stack's status and Publish to Cloud; and at the foot, a card
/// with the preview's device, orientation and theme. While the logs are open
/// they take everything under the actions, until they are toggled off.
///
/// Three arrangements, which [geometry] picks:
/// - **Beside a phone or a tablet**, floating: a rounded panel the height of
///   the device.
/// - **Under a landscape phone**, floating: the title row and the actions
///   across the top, then the status on the left half and the rest on the
///   right.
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

  /// The panel is dark whatever the app's theme: it sits beside the previewed
  /// app like a tool palette, and its lights and the device read the same
  /// whichever way the preview is set.
  @override
  Widget build(BuildContext context) => UnaThemeScope(
    data: buildPanelTheme(),
    child: Builder(builder: _build),
  );

  Widget _build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final pad = theme.layoutTheme.gap(GapSize.md);
    final logsOpen = geometry.logsOpen;

    if (geometry.collapsed) {
      return _surface(
        scheme,
        _SlimPanel(
          axis: geometry.placement == PanelPlacement.below
              ? Axis.horizontal
              : Axis.vertical,
          projectName: projectName,
          onCloseProject: onCloseProject,
          onWindowDrag: onWindowDrag,
          mode: previewMode,
          status: status,
          restart: restart,
          actions: actions,
          logView: logView,
        ),
      );
    }

    final header = _PanelHeader(
      // Docked, the window's own title bar names the project.
      title: geometry.floating ? projectName : null,
      onCloseProject: onCloseProject,
      onWindowDrag: onWindowDrag,
      onWindowButton: onWindowButton,
      mode: previewMode,
    );
    final below = geometry.placement == PanelPlacement.below;
    final actionRow = Padding(
      // A rule follows the row.
      padding: EdgeInsets.symmetric(
        horizontal: pad,
        vertical: theme.layoutTheme.gap(GapSize.sm),
      ),
      child: UnaRow(
        gap: GapSize.sm,
        children: [
          PanelButtonGroup(
            children: [
              HotRestartButton(actions: actions),
              FullRestartButton(process: restart),
            ],
          ),
          PanelButtonGroup(
            children: [_LogsToggle(view: logView, open: logsOpen)],
          ),
          // The rest of the row, so the label has all of it and ends flush
          // with the panel's edge.
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: OpenInEditorButtons(editors: editors),
            ),
          ),
        ],
      ),
    );

    const rule = UnaDivider(margin: EdgeInsets.zero);

    final Widget content;
    if (logsOpen) {
      content = log;
    } else {
      final warning = _MissingToolsWarning(tools: tools, onOpen: onManageTools);
      final statusCard = StackStatusCard(
        status: status,
        process: restart,
        database: database,
        onViewLogs: () => logView.visible = true,
      );
      final publish = PublishToCloudButton(publisher: publisher);
      final preview = _PreviewCard(mode: previewMode);

      // The warning is outside the gapped column: absent, it is an empty box,
      // and a gap after it would push the stack below the top of the half
      // beside it. Shown, it brings its own gap.
      Widget column(List<Widget> children, {bool warn = false}) =>
          SingleChildScrollView(
            padding: EdgeInsets.all(pad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (warn) warning,
                UnaColumn(
                  gap: GapSize.md,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ],
            ),
          );
      // The preview card sits at the foot, outside the scrolling part.
      Widget withPreviewAtFoot(Widget top) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: top),
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, pad),
            child: preview,
          ),
        ],
      );

      // Under a landscape phone the two halves start level, and the panel
      // is only as tall as they need: nothing is pinned to its foot.
      content = below
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: column([statusCard], warn: true)),
                _verticalRule(scheme),
                Expanded(child: column([publish, preview])),
              ],
            )
          : withPreviewAtFoot(column([statusCard, publish], warn: true));
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        rule,
        actionRow,
        rule,
        Expanded(child: content),
      ],
    );

    return _surface(scheme, body);
  }

  /// Docked, a strip of the window with a rule at its edge; floating, a
  /// surface of its own.
  Widget _surface(UnaColorScheme scheme, Widget body) {
    if (!geometry.floating) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.sidebar,
          border: BorderDirectional(end: BorderSide(color: scheme.border)),
        ),
        child: body,
      );
    }
    return FloatingSurface(pill: geometry.collapsed, child: body);
  }

  static Widget _verticalRule(UnaColorScheme scheme) =>
      SizedBox(width: 1, child: ColoredBox(color: scheme.border));
}

/// The look of something floating on the desktop in the see-through window:
/// a rounded, opaque panel with a hairline and a drop shadow, as a window of
/// its own would have.
class FloatingSurface extends StatelessWidget {
  const FloatingSurface({super.key, required this.child, this.pill = false});

  final Widget child;

  /// Fully rounded ends: the minimized panel.
  final bool pill;

  /// The panel's corners. The dialog scrim follows them.
  static BorderRadius radiusOf(UnaThemeData theme, {bool pill = false}) =>
      pill ? theme.radii.full : theme.radii.xl2;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final radius = radiusOf(theme, pill: pill);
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
    required this.mode,
  });

  final String? title;
  final VoidCallback onCloseProject;
  final VoidCallback? onWindowDrag;
  final ValueChanged<WindowButton>? onWindowButton;
  final PreviewModeController mode;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final buttons = onWindowButton;
    final drag = onWindowDrag;
    // On Windows the window's own buttons hold the end of the row, so
    // minimizing the panel sits at the start, beside the way back.
    final toggleLeads = defaultTargetPlatform == TargetPlatform.windows;
    final row = Padding(
      // The same inset at both ends: the back button sits as far from the
      // panel's start as the last button does from its end.
      padding: EdgeInsetsDirectional.symmetric(
        horizontal: theme.layoutTheme.gap(GapSize.sm),
        vertical: theme.layoutTheme.gap(GapSize.xs),
      ),
      child: UnaRow(
        gap: GapSize.xs,
        children: [
          // Only the traffic lights lead the row; elsewhere the window's
          // buttons end it, and no spacers are left behind for them here.
          if (buttons != null && WindowButtons.leadingOnThisPlatform) ...[
            const SizedBox(width: 4),
            WindowButtons(onPressed: buttons, leading: true),
            const SizedBox(width: 4),
          ],
          UnaIconButton.ghost(
            size: UnaButtonSize.sm,
            icon: const PhosphorIcon(PhosphorIconsRegular.caretLeft),
            semanticLabel: 'Close project',
            tooltip: 'Close project',
            onPressed: onCloseProject,
          ),
          if (toggleLeads) _PanelToggle(mode: mode),
          Expanded(
            child: title == null
                ? const SizedBox.shrink()
                : Semantics(
                    header: true,
                    child: Text(
                      title!,
                      key: const ValueKey('panel-title'),
                      style: theme.textTheme.p.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
          ),
          if (!toggleLeads) _PanelToggle(mode: mode),
          if (buttons != null && !WindowButtons.leadingOnThisPlatform)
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

/// The preview's device, orientation and theme, in a card. No label: the
/// device names and the sun and moon say what it is for, and no tooltips —
/// every control says what it is.
///
/// On Windows there is no card: the controls stand on the panel, which gives
/// the device names the card's padding. Segoe UI sets "Desktop" wider than
/// the Mac's font, and in a card it was cut short.
class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.mode});

  final PreviewModeController mode;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: mode,
      builder: (context, _) {
        final isDevice = mode.view.isDevice;
        // Icons alone: the sun and the moon say it.
        final theme = UnaSegmentedControl<Brightness>(
          size: ControlSize.sm,
          key: const ValueKey('preview-theme'),
          value: mode.previewBrightness,
          onChanged: mode.setPreviewBrightness,
          segments: const [
            UnaSegment(
              value: Brightness.light,
              icon: PhosphorIcon(PhosphorIconsRegular.sun),
              semanticLabel: 'Light',
            ),
            UnaSegment(
              value: Brightness.dark,
              icon: PhosphorIcon(PhosphorIconsRegular.moon),
              semanticLabel: 'Dark',
            ),
          ],
        );
        final controls = UnaColumn(
          gap: GapSize.sm,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            UnaSegmentedControl<PreviewDevice>(
              size: ControlSize.sm,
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
            UnaRow(
              gap: GapSize.sm,
              children: [
                // The desktop has no orientation: Rotate Device stays,
                // disabled, so the card keeps its shape.
                Expanded(
                  child: _RotateDevice(mode: mode, enabled: isDevice),
                ),
                theme,
              ],
            ),
          ],
        );
        if (defaultTargetPlatform == TargetPlatform.windows) return controls;
        return UnaCard(child: controls);
      },
    );
  }
}

/// Rotate Device: a pill as tall as the segmented controls around it, its
/// label in the ink of their chosen segment. On Liquid Glass it is glass, as
/// they are; elsewhere an outlined pill. Disabled on the desktop, which has
/// no orientation.
class _RotateDevice extends StatelessWidget {
  const _RotateDevice({required this.mode, required this.enabled});

  final PreviewModeController mode;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final glass = LiquidGlass.isActive(context);
    // The height of the card's segmented controls, which are the small size
    // — a small button's, glass or not.
    final height = theme.buttonSizesTheme.sm?.height ?? 32;
    final style = UnaButtonTheme(
      height: height,
      foregroundColor: theme.colorScheme.foreground,
      decoration: UnaDecoration(
        border: UnaBorder(borderRadius: theme.radii.full),
      ),
    );
    final VoidCallback? rotate = !enabled
        ? null
        : () => mode.setOrientation(
            mode.orientation == PreviewOrientation.portrait
                ? PreviewOrientation.landscape
                : PreviewOrientation.portrait,
          );
    const icon = PhosphorIcon(PhosphorIconsRegular.deviceRotate);
    const label = Text('Rotate Device');
    return glass
        ? UnaButton.glass(
            key: const ValueKey('rotate-device'),
            expands: true,
            style: style,
            leading: icon,
            onPressed: rotate,
            child: label,
          )
        : UnaButton.outline(
            key: const ValueKey('rotate-device'),
            expands: true,
            style: style,
            leading: icon,
            onPressed: rotate,
            child: label,
          );
  }
}

/// Minimizes the panel to a strip of icons, or brings it back.
class _PanelToggle extends StatelessWidget {
  const _PanelToggle({required this.mode});

  final PreviewModeController mode;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: mode,
      builder: (context, _) {
        final collapsed = mode.panelCollapsed;
        final label = collapsed ? 'Expand panel' : 'Minimize panel';
        return UnaIconButton.ghost(
          key: const ValueKey('panel-toggle'),
          size: UnaButtonSize.sm,
          icon: const PhosphorIcon(PhosphorIconsRegular.sidebarSimple),
          semanticLabel: label,
          tooltip: label,
          onPressed: mode.togglePanel,
        );
      },
    );
  }
}

/// The minimized panel: everything as an icon, in one column beside the
/// preview — or one row under a landscape phone, [axis] says which.
///
/// From the start: the way back to the full panel, Close project, the
/// restarts and the logs, and the stack's parts as small cards with their
/// lights. At the other end, the preview's device, rotation and theme as icon
/// groups. No window buttons, no rules, no Open in … and no Publish to Cloud:
/// the full panel has those. Every icon names itself in a tooltip, which in a
/// column opens to its right, pointing back at it. Between the two ends,
/// empty room that moves the window, as the title row does in the full
/// panel.
class _SlimPanel extends StatelessWidget {
  const _SlimPanel({
    required this.axis,
    required this.projectName,
    required this.onCloseProject,
    required this.onWindowDrag,
    required this.mode,
    required this.status,
    required this.restart,
    required this.actions,
    required this.logView,
  });

  final Axis axis;
  final String projectName;
  final VoidCallback onCloseProject;
  final VoidCallback? onWindowDrag;
  final PreviewModeController mode;
  final ServerStatusView status;
  final FullRestartView restart;
  final RunnerActionsView actions;
  final LogViewController logView;

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    final gap = theme.layoutTheme.gap(GapSize.sm);
    final vertical = axis == Axis.vertical;
    final drag = onWindowDrag;

    final start = [
      _PanelToggle(mode: mode),
      UnaIconButton.ghost(
        size: UnaButtonSize.sm,
        icon: const PhosphorIcon(PhosphorIconsRegular.caretLeft),
        semanticLabel: 'Close project',
        tooltip: 'Close $projectName',
        onPressed: onCloseProject,
      ),
      PanelButtonGroup(
        axis: axis,
        children: [
          HotRestartButton(actions: actions),
          FullRestartButton(process: restart),
        ],
      ),
      PanelButtonGroup(
        axis: axis,
        children: [_LogsToggle(view: logView, open: false)],
      ),
      StackStatusIcons(status: status, axis: axis),
    ];

    // The room between the two ends moves the window, as the title row does.
    Widget room = const SizedBox.expand();
    if (drag != null) {
      room = GestureDetector(
        key: const ValueKey('panel-drag-area'),
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => drag(),
        child: room,
      );
    }

    final strip = LayoutBuilder(
      builder: (context, constraints) {
        final extent = vertical ? constraints.maxHeight : constraints.maxWidth;
        final ends = Flex(
          direction: axis,
          mainAxisSize: MainAxisSize.max,
          children: [
            Flex(
              direction: axis,
              mainAxisSize: MainAxisSize.min,
              spacing: gap,
              children: start,
            ),
            Expanded(
              child: ConstrainedBox(
                constraints: vertical
                    ? BoxConstraints(minHeight: gap)
                    : BoxConstraints(minWidth: gap),
                child: room,
              ),
            ),
            _SlimPreviewControls(mode: mode, axis: axis),
          ],
        );
        // Scrolls only when the window is too small for the whole strip.
        return SingleChildScrollView(
          scrollDirection: axis,
          padding: EdgeInsets.all(gap),
          child: ConstrainedBox(
            constraints: vertical
                ? BoxConstraints(minHeight: extent - 2 * gap)
                : BoxConstraints(minWidth: extent - 2 * gap),
            child: vertical
                ? IntrinsicHeight(child: Center(child: ends))
                : IntrinsicWidth(child: Center(child: ends)),
          ),
        );
      },
    );
    if (!vertical) return strip;
    // In a column, every tooltip opens to the right of its control with its
    // pointer on its left edge, rather than over the controls above it.
    return UnaTheme(
      data: theme.copyWith(
        tooltipTheme: theme.tooltipTheme.copyWith(anchor: _besideAnchor),
      ),
      child: strip,
    );
  }

  /// The bubble's right-hand anchor point on the control's right edge, in
  /// una's terms: that puts the bubble's left edge there, and its arrow on
  /// the left edge, pointing back.
  static const _besideAnchor = AnchorAuto(
    offset: Offset(4, 0),
    followerAnchor: Alignment.centerRight,
    targetAnchor: Alignment.centerRight,
  );
}

/// The preview card, minimized: the device, Rotate Device and the theme as
/// groups of icons, the chosen device and theme marked.
class _SlimPreviewControls extends StatelessWidget {
  const _SlimPreviewControls({required this.mode, required this.axis});

  final PreviewModeController mode;
  final Axis axis;

  @override
  Widget build(BuildContext context) {
    final gap = UnaTheme.of(context).layoutTheme.gap(GapSize.sm);
    return ListenableBuilder(
      listenable: mode,
      builder: (context, _) {
        final isDevice = mode.view.isDevice;
        PanelActionButton device(
          PreviewDevice value,
          IconData icon,
          String name,
        ) => PanelActionButton(
          key: ValueKey('slim-device-${value.name}'),
          label: name,
          icon: icon,
          tooltip: name,
          selected: mode.device == value,
          onPressed: () => mode.setDevice(value),
        );
        PanelActionButton brightness(
          Brightness value,
          IconData icon,
          String tooltip,
        ) => PanelActionButton(
          key: ValueKey('slim-theme-${value.name}'),
          label: value == Brightness.light ? 'Light' : 'Dark',
          icon: icon,
          tooltip: tooltip,
          selected: mode.previewBrightness == value,
          onPressed: () => mode.setPreviewBrightness(value),
        );
        return Flex(
          direction: axis,
          mainAxisSize: MainAxisSize.min,
          spacing: gap,
          children: [
            PanelButtonGroup(
              axis: axis,
              children: [
                device(
                  PreviewDevice.phone,
                  PhosphorIconsRegular.deviceMobile,
                  'Phone',
                ),
                device(
                  PreviewDevice.tablet,
                  PhosphorIconsRegular.deviceTablet,
                  'Tablet',
                ),
                device(
                  PreviewDevice.desktop,
                  PhosphorIconsRegular.desktop,
                  'Desktop',
                ),
              ],
            ),
            PanelButtonGroup(
              axis: axis,
              children: [
                PanelActionButton(
                  key: const ValueKey('slim-rotate-device'),
                  label: 'Rotate Device',
                  icon: PhosphorIconsRegular.deviceRotate,
                  tooltip: 'Rotate Device',
                  showTooltipWhenDisabled: false,
                  onPressed: isDevice
                      ? () => mode.setOrientation(
                          mode.orientation == PreviewOrientation.portrait
                              ? PreviewOrientation.landscape
                              : PreviewOrientation.portrait,
                        )
                      : null,
                ),
              ],
            ),
            PanelButtonGroup(
              axis: axis,
              children: [
                brightness(
                  Brightness.light,
                  PhosphorIconsRegular.sun,
                  'Preview in light mode',
                ),
                brightness(
                  Brightness.dark,
                  PhosphorIconsRegular.moon,
                  'Preview in dark mode',
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// Show or hide the logs, which take the panel's whole body while shown.
class _LogsToggle extends StatelessWidget {
  const _LogsToggle({required this.view, required this.open});

  final LogViewController view;
  final bool open;

  @override
  Widget build(BuildContext context) {
    return PanelActionButton(
      key: const ValueKey('logs-toggle'),
      label: open ? 'Hide Logs' : 'Show Logs',
      icon: open ? PhosphorIconsFill.scroll : PhosphorIconsRegular.scroll,
      tooltip: '${open ? 'Hide' : 'Show'} logs (${shortcutHint('L')})',
      onPressed: view.toggleVisible,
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
        final alert = UnaAlert.destructive(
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
        return Padding(
          padding: EdgeInsets.only(
            bottom: UnaTheme.of(context).layoutTheme.gap(GapSize.md),
          ),
          child: alert,
        );
      },
    );
  }
}
