/// An open project's window, assembled from the real side panel, device frame
/// and preview overlay, laid out by the app's own `ProjectWindowLayout` — the
/// context most dialogs and all the project's controls appear in.
///
/// The logs are the real log view, fed a sample runner log rather than a live
/// runner. The preview is a placeholder where CEF would draw the app. The
/// panel's device, orientation and Show Logs controls work, and rearrange the
/// window as they do in the app.
library;

import 'package:appstudio/preview/preview_device.dart';
import 'package:appstudio/preview/preview_mode_controller.dart';
import 'package:appstudio/preview/preview_phase.dart';
import 'package:appstudio/preview/preview_status_overlay.dart';
import 'package:appstudio/preview/preview_theme.dart';
import 'package:appstudio/preview/project_window_geometry.dart';
import 'package:appstudio/preview/registration_code_toast.dart';
import 'package:appstudio/process/database_repair_view.dart';
import 'package:appstudio/process/full_restart_view.dart';
import 'package:appstudio/runner/runner_actions_view.dart';
import 'package:appstudio/runner/runner_log.dart';
import 'package:appstudio/runner/server_status.dart';
import 'package:appstudio/session/external_editors_view.dart';
import 'package:appstudio/ui/panel/log_panel.dart';
import 'package:appstudio/ui/panel/project_window_layout.dart';
import 'package:appstudio/ui/panel/side_panel.dart';
import 'package:appstudio/ui/preview_pane.dart';
import 'package:appstudio/ui/server_log/log_view_controller.dart';
import 'package:appstudio/ui/toolchain/tools_view.dart';
import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import 'fakes/cloud.dart';
import 'fakes/project.dart';
import 'fakes/runner.dart';
import 'fakes/tools.dart';
import 'host.dart';

class StudioWindowMock extends StatefulWidget {
  const StudioWindowMock({
    super.key,
    this.phase = PreviewPhase.ready,
    this.errorMessage,
    this.tools,
    this.editors,
    this.process,
    this.database,
    this.registrationCode,
    this.view = PreviewView.phonePortrait,
    this.log,
    this.actions,
    this.logTab = LeftPaneTab.server,
    this.status,
    this.stack,
    this.logsOpen = false,
    this.panelCollapsed = false,
    this.dialogOpen = false,
    this.framed = false,
  });

  final PreviewPhase phase;
  final String? errorMessage;
  final ToolsView? tools;
  final ExternalEditorsView? editors;
  final FullRestartView? process;
  final DatabaseRepairView? database;
  final String? registrationCode;

  /// What the window opens on; the panel can change it from there.
  final PreviewView view;

  /// Defaults to a sample log matching [phase].
  final RunnerLog? log;
  final RunnerActionsView? actions;
  final LeftPaneTab logTab;

  /// Defaults to what a runner would say at [phase].
  final ServerStatus? status;

  /// Defaults to the stack agreeing with [status].
  final StackStatus? stack;

  /// A project opens with the logs closed.
  final bool logsOpen;

  /// The panel starts minimized; its own button brings it back.
  final bool panelCollapsed;

  /// Draws the dialog barrier on the window's shapes, as the app does under a
  /// dialog — for a use case that draws the dialog over this.
  final bool dialogOpen;

  /// Wraps the window in an [AppWindow] of its own size, which follows the
  /// panel's controls. A backdrop for [DialogUseCase] is not framed: the use
  /// case is.
  final bool framed;

  /// The window as it opens, on a 1080p screen.
  ProjectWindowGeometry get geometry => computeProjectWindowGeometry(
    view: view,
    logsOpen: logsOpen,
    collapsed: panelCollapsed,
    transparent: true,
  );

  /// How small the window goes: a floating window is the size it is.
  Size? get minWindowSize =>
      geometry.floating ? null : geometry.windowLayout.minSize;

  ServerStatus get _status =>
      status ??
      switch (phase) {
        PreviewPhase.ready => const ServerStatus.running(),
        PreviewPhase.idle => const ServerStatus.stopped('Stopped'),
        PreviewPhase.failed => ServerStatus.stopped(
          'Build failed',
          detail: errorMessage,
        ),
        PreviewPhase.fetchingDependencies => const ServerStatus.busy(
          'Fetching packages',
        ),
        PreviewPhase.startingServerpod => const ServerStatus.busy(
          'Starting Serverpod',
        ),
        PreviewPhase.waitingForServer => const ServerStatus.busy(
          'Compiling server',
        ),
        PreviewPhase.loadingApp => const ServerStatus.busy(
          'Launching Demo app',
        ),
        PreviewPhase.connecting => const ServerStatus.busy('Loading the app'),
        PreviewPhase.stopping => const ServerStatus.busy('Stopping the server'),
      };

  StackStatus get _stack {
    if (stack case final stack?) return stack;
    final status = _status;
    return switch (phase) {
      PreviewPhase.loadingApp || PreviewPhase.connecting => const StackStatus(
        server: StackPart(StackPartState.up, 'Running'),
        database: StackPart(StackPartState.up, 'Running'),
        app: StackPart(StackPartState.busy, 'Launching', title: 'Demo app'),
      ),
      _ => FakeServerStatus.stackFor(status),
    };
  }

  @override
  State<StudioWindowMock> createState() => _StudioWindowMockState();
}

class _StudioWindowMockState extends State<StudioWindowMock> {
  late final _mode = PreviewModeController()
    ..setDevice(widget.view.device)
    ..setOrientation(widget.view.orientation)
    ..setPanelCollapsed(widget.panelCollapsed && !widget.logsOpen);
  late final LogViewController _logView = LogViewController()
    ..visible = widget.logsOpen
    ..tab = widget.logTab
    // As `ProjectWindowController` does: the log brings the panel back.
    ..addListener(() {
      if (_logView.visible) _mode.setPanelCollapsed(false);
    });
  late final _log =
      widget.log ??
      sampleRunnerLog(
        failure: widget.phase.isError,
        launching: widget.phase != PreviewPhase.ready && !widget.phase.isError,
      );
  late final _status = FakeServerStatus(widget._status, stack: widget._stack);
  late final _actions =
      widget.actions ??
      FakeRunnerActions(
        canHotRestart: widget.phase == PreviewPhase.ready,
        canMigrate: widget.phase == PreviewPhase.ready || widget.phase.isError,
      );
  late final _restart = widget.process ?? FakeFullRestart();
  late final _database = widget.database ?? FakeDatabaseRepair();
  late final _editors =
      widget.editors ??
      FakeExternalEditors(
        editors: const [cursorEditor, claudeEditor],
        canOpen: widget.phase == PreviewPhase.ready,
      );
  late final _tools =
      widget.tools ?? FakeToolsView(inventory: completeInventory);
  late final _publisher = FakeCloudPublisher();

  @override
  void dispose() {
    _mode.dispose();
    _logView.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_mode, _logView]),
      builder: (context, _) {
        final geometry = computeProjectWindowGeometry(
          view: _mode.view,
          logsOpen: _logView.visible,
          collapsed: _mode.panelCollapsed,
          transparent: true,
        );
        final layout = ProjectWindowLayout(
          geometry: geometry,
          panel: _panel(geometry),
          preview: _preview(_mode.view),
          dialogOpen: widget.dialogOpen,
        );
        if (!widget.framed) return layout;
        return AppWindow(
          size: geometry.window,
          minSize: geometry.floating ? null : geometry.windowLayout.minSize,
          child: layout,
        );
      },
    );
  }

  Widget _panel(ProjectWindowGeometry geometry) {
    return SidePanel(
      geometry: geometry,
      projectName: 'demo',
      onCloseProject: () {},
      onWindowDrag: geometry.floating ? () {} : null,
      onWindowButton: geometry.floating ? (_) {} : null,
      previewMode: _mode,
      status: _status,
      restart: _restart,
      database: _database,
      actions: _actions,
      editors: _editors,
      publisher: _publisher,
      logView: _logView,
      log: LogPanelView(
        log: _log,
        view: _logView,
        emptyMessage: 'Waiting for the server to start…',
      ),
      tools: _tools,
      onManageTools: () {},
    );
  }

  Widget _preview(PreviewView view) {
    final phase = widget.phase;
    final surface = Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: previewBackdropColor(_mode.previewBrightness)),
        if (phase == PreviewPhase.ready) const _AppPlaceholder(),
        PreviewStatusOverlay(phase: phase, errorMessage: widget.errorMessage),
      ],
    );
    final toast = switch (widget.registrationCode) {
      final code? => Positioned(
        top: 32,
        left: 12,
        right: 12,
        child: Align(
          alignment: Alignment.topCenter,
          child: RegistrationCodeToast(code: code, onDismiss: () {}),
        ),
      ),
      null => null,
    };
    if (!view.isDevice) {
      return Stack(fit: StackFit.expand, children: [surface, ?toast]);
    }
    return DeviceViewport(
      view: view,
      onWindowDrag: () {},
      overlay: toast,
      child: surface,
    );
  }
}

/// Where CEF would draw the user's app.
class _AppPlaceholder extends StatelessWidget {
  const _AppPlaceholder();

  @override
  Widget build(BuildContext context) {
    final theme = UnaTheme.of(context);
    return Center(
      child: Text(
        'The app renders here',
        style: theme.textTheme.muted.copyWith(color: const Color(0x8A000000)),
      ),
    );
  }
}

/// An open project as its own use case: the window at its own size, live.
Widget studio(StudioWindowMock window) => StudioWindowMock(
  key: window.key,
  phase: window.phase,
  errorMessage: window.errorMessage,
  tools: window.tools,
  editors: window.editors,
  process: window.process,
  database: window.database,
  registrationCode: window.registrationCode,
  view: window.view,
  log: window.log,
  actions: window.actions,
  logTab: window.logTab,
  status: window.status,
  stack: window.stack,
  logsOpen: window.logsOpen,
  panelCollapsed: window.panelCollapsed,
  framed: true,
);

/// [dialog] over an open project, at that window's size.
Widget overStudio(
  Widget dialog, {
  StudioWindowMock window = const StudioWindowMock(),
}) {
  final geometry = window.geometry;
  return DialogUseCase(
    size: geometry.window,
    minSize: window.minWindowSize,
    barrier: !geometry.transparent,
    backdrop: StudioWindowMock(
      phase: window.phase,
      errorMessage: window.errorMessage,
      view: window.view,
      logsOpen: window.logsOpen,
      panelCollapsed: window.panelCollapsed,
      dialogOpen: true,
    ),
    dialog: dialog,
  );
}
