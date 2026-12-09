import 'dart:async';

import 'package:flutter/widgets.dart';

import '../agent/agent_controller.dart';
import '../preview/preview_mode_controller.dart';
import '../preview/project_window_controller.dart';
import '../process/serverpod_process.dart';
import '../session/external_editors_view.dart';
import '../session/project_session.dart';
import '../theme/theme_controller.dart';
import '../toolchain/toolchain_controller.dart';
import 'new_project_dialog.dart';
import 'preview_pane.dart';
import 'settings/settings_dialog.dart';
import '../cloud/cloud_publish.dart';
import 'start_page.dart';
import 'panel/log_panel.dart';
import 'panel/project_window_layout.dart';
import 'panel/side_panel.dart';
import 'server_log/log_view_controller.dart';

class StudioShell extends StatefulWidget {
  const StudioShell({
    super.key,
    required this.toolchains,
    required this.session,
    required this.process,
    required this.agent,
    required this.editors,
    required this.cloud,
    required this.themeController,
    required this.previewMode,
    required this.logView,
    required this.window,
  });

  final ToolchainController toolchains;
  final ProjectSession session;
  final ServerpodProcessController process;
  final AgentController agent;
  final ExternalEditorsView editors;
  final CloudPublisher cloud;
  final ThemeController themeController;
  final PreviewModeController previewMode;

  /// Whether the log panel is open, and what it shows — shared with the Logs
  /// menu, which is now the only way to toggle it.
  final LogViewController logView;

  /// Where the panel and the preview go, and the native window around them.
  final ProjectWindowController window;

  @override
  State<StudioShell> createState() => _StudioShellState();
}

class _StudioShellState extends State<StudioShell> {
  final _previewKey = GlobalKey<PreviewPaneState>();

  @override
  void initState() {
    super.initState();
    widget.agent.setOpenSettingsHandler(_openSettings);
  }

  @override
  void dispose() {
    widget.agent.setOpenSettingsHandler(null);
    super.dispose();
  }

  void _openSettings() => unawaited(_showSettings(SettingsTab.providers));

  void _openManageTools() => unawaited(_showSettings(SettingsTab.tools));

  /// Settings is the one place the agent is worth having up without a project:
  /// it is where keys and the default model are configured, and both are read
  /// from the running agent. With a project open this is a no-op — that agent
  /// is already the real one, and closing Settings leaves it alone.
  ///
  /// Does nothing while the toolchain still needs first-run setup. The App menu
  /// greys the item out on the same condition, and this shell is not even built
  /// in that state, so this is the belt to that pair of braces: every route in
  /// goes through here — the menu item, `AgentController`'s handler and the
  /// panel's missing-tools warning — and the one thing Settings could offer then is a
  /// Tools tab duplicating the setup screen already on top of it.
  Future<void> _showSettings(SettingsTab tab) async {
    if (widget.toolchains.needsSetup) return;
    unawaited(widget.agent.startForSettings());
    try {
      await showSettingsDialog(
        context,
        agent: widget.agent,
        toolchains: widget.toolchains,
        initialTab: tab,
      );
    } finally {
      await widget.agent.stopIfStartedForSettings();
    }
  }

  bool _closing = false;

  /// The panel's close-project button: what File → Close does, and guarded the same
  /// way against a second press while the server is still going down.
  Future<void> _closeProject() async {
    if (_closing || !widget.session.hasProject) return;
    _closing = true;
    try {
      if (widget.process.canStop) await widget.process.stop();
      widget.session.closeProject();
    } finally {
      _closing = false;
    }
  }

  void _newProject() {
    showNewProjectScreen(
      context,
      toolchains: widget.toolchains,
      session: widget.session,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.session,
        widget.window,
        widget.agent,
      ]),
      builder: (context, _) {
        final session = widget.session;
        if (!session.hasProject) {
          return StartPage(session: session, onNewProject: _newProject);
        }
        final geometry = widget.window.geometry;
        // The window controller hears about the project in the same frame;
        // nothing to lay out until it has.
        if (geometry == null) return const SizedBox.shrink();

        final borderless = widget.window.borderless;
        final panel = SidePanel(
          geometry: geometry,
          projectName: session.projectName ?? 'Project',
          onCloseProject: () => unawaited(_closeProject()),
          onWindowDrag: borderless ? widget.window.startDrag : null,
          onWindowButton: borderless ? widget.window.press : null,
          previewMode: widget.previewMode,
          status: widget.process.status,
          restart: widget.process,
          database: widget.process,
          actions: widget.process,
          editors: widget.editors,
          publisher: widget.cloud,
          logView: widget.logView,
          log: LogPanel(
            agent: widget.agent,
            process: widget.process,
            view: widget.logView,
          ),
          tools: widget.toolchains,
          onManageTools: _openManageTools,
        );
        // Keyed, so the webview survives every change of layout.
        final preview = PreviewPane(
          key: _previewKey,
          process: widget.process,
          mode: widget.previewMode,
          onWindowDrag: borderless ? widget.window.startDrag : null,
        );

        return ProjectWindowLayout(
          geometry: geometry,
          panel: panel,
          preview: preview,
        );
      },
    );
  }
}
