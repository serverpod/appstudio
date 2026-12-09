import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';
import 'package:una/una.dart';

import 'agent/agent_controller.dart';
import 'analytics/app_analytics.dart';
import 'cloud/cloud_publish.dart';
import 'platform/afunix_settle.dart';
import 'platform/app_window.dart';
import 'platform/host.dart';
import 'platform/linux/desktop_integration.dart';
import 'platform/system_requirements.dart';
import 'platform/window_close.dart';
import 'platform/windows/win32_system.dart';
import 'platform/windows/windows_roots.dart';
import 'platform/windows_app_menu.dart';
import 'preview/preview_mode_controller.dart';
import 'preview/project_window_controller.dart';
import 'preview/preview_screenshot_server.dart';
import 'process/dev_session_cleanup.dart';
import 'process/serverpod_process.dart';
import 'session/external_editors.dart';
import 'session/project_session.dart';
import 'theme/app_theme.dart';
import 'theme/theme_controller.dart';
import 'toolchain/toolchain_controller.dart';
import 'update/linux/linux_update_commands.dart';
import 'update/linux/linux_updater.dart';
import 'update/session_teardown.dart';
import 'update/update_controller.dart';
import 'platform/macos_app_menu.dart';
import 'ui/about_dialog.dart';
import 'ui/desktop_integration_commands.dart';
import 'ui/migration_commands.dart';
import 'ui/server_log/log_view_controller.dart';
import 'ui/new_project_dialog.dart';
import 'ui/project_started_dialog.dart';
import 'ui/project_startup_dialog.dart';
import 'ui/uninstall/uninstall_confirm_dialog.dart';
import 'ui/uninstall/uninstalled_screen.dart';
import 'uninstall/uninstaller.dart';
import 'ui/toolchain/toolchain_setup_screen.dart';
import 'ui/studio_shell.dart';
import 'ui/system_requirements_screen.dart';
import 'widgets/nothing_pushed.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Loads the Liquid Glass shaders before the first frame; elsewhere than
  // Apple's platforms una draws its own frosted glass and this does nothing.
  await LiquidGlass.initialize();
  if (currentHost.isWindows) {
    installWindowCloseHandler();
    // A fresh Windows has not downloaded GitHub's root yet, which Dart needs
    // and so do the Dart tools started later (windows_roots.dart). A few
    // handshakes; fire and forget.
    unawaited(fetchWindowsRoots(Win32System()));
  }

  await cleanupOrphanedDevSession();

  final themeController = ThemeController();
  await themeController.load();

  // Whether this computer is up to running a project. Read before anything
  // is shown, because a computer that falls short hears so first — ahead of
  // first-run setup and its downloads.
  final requirements = await SystemRequirementsController.create();

  final toolchains = await ToolchainController.create();
  final session = ProjectSession();
  await session.loadRecents();
  final process = ServerpodProcessController(
    toolchains: toolchains,
    session: session,
  );
  final agent = AgentController(
    toolchains: toolchains,
    session: session,
    process: process,
  );
  final editors = ExternalEditorsController(session: session, process: process);
  final cloud = CloudPublishController(toolchains: toolchains, session: session);
  final previewMode = PreviewModeController();
  final logView = LogViewController();
  // The native window follows what is on screen: small with no project, the
  // floating panel and device with one.
  final window = ProjectWindowController(
    window: const AppWindowChannel(),
    previewMode: previewMode,
    logs: logView,
    logsOpen: () => logView.visible,
  )..setProject(session.projectName);
  // Serves the open project's preview screenshots to the user's AI agent.
  final previewScreenshots = PreviewScreenshotServer();
  session.addListener(
    () => unawaited(previewScreenshots.follow(session.projectPath)),
  );
  // Linux: whether the AppImage is in the app menu. Read from disk in the
  // background; the menu item appears when it lands.
  final desktopIntegration = DesktopIntegrationController();
  if (currentHost.isLinux) unawaited(desktopIntegration.refresh());
  // Linux has no Sparkle: updates are App Studio's own (lib/update/linux/).
  final linuxUpdater = currentHost.isLinux ? LinuxUpdater() : null;

  // Never blocks launch: create() swallows its own failures and reports the
  // updater as unavailable.
  final updates = await UpdateController.create(
    process: process,
    agent: agent,
    cloud: cloud,
    linux: linuxUpdater,
  );

  // Installed before the first event so nothing fires into the no-op default.
  // Debug builds send nothing unless APPSTUDIO_ANALYTICS=1 is set; see
  // AppAnalytics.create.
  installAppAnalytics(
    AppAnalytics.create(
      appVersion: updates.state.currentVersion,
      appBuild: updates.state.currentBuild,
    ),
  );
  appAnalytics.appOpened(
    toolchainSetupRequired: toolchains.needsSetup,
    toolSources: {
      for (final tool in toolchains.inventory.tools.values)
        tool.id.manifestId: tool.resolved?.source.name ?? 'missing',
    },
    recentProjectCount: session.recents.length,
  );

  runApp(
    AppStudioApp(
      themeController: themeController,
      requirements: requirements,
      toolchains: toolchains,
      session: session,
        process: process,
      agent: agent,
      editors: editors,
      cloud: cloud,
      updates: updates,
      previewMode: previewMode,
      previewScreenshots: previewScreenshots,
      logView: logView,
      window: window,
      desktopIntegration: desktopIntegration,
      linuxUpdater: linuxUpdater,
    ),
  );
}

class AppStudioApp extends StatefulWidget {
  const AppStudioApp({
    super.key,
    required this.themeController,
    required this.requirements,
    required this.toolchains,
    required this.session,
    required this.process,
    required this.agent,
    required this.editors,
    required this.cloud,
    required this.updates,
    required this.previewMode,
    required this.previewScreenshots,
    required this.logView,
    required this.window,
    required this.desktopIntegration,
    this.linuxUpdater,
  });

  final ThemeController themeController;

  /// Whether the computer meets App Studio's requirements, and the launch
  /// gate for one that does not.
  final SystemRequirementsController requirements;
  final ToolchainController toolchains;
  final ProjectSession session;
  final ServerpodProcessController process;
  final AgentController agent;
  final ExternalEditorsController editors;
  final CloudPublishController cloud;
  final UpdateController updates;
  final PreviewModeController previewMode;
  final PreviewScreenshotServer previewScreenshots;
  final LogViewController logView;

  /// The native window's shape, and where the project window's parts go.
  final ProjectWindowController window;
  final DesktopIntegrationController desktopIntegration;

  /// The updater on Linux; null on macOS and Windows, where Sparkle and
  /// WinSparkle update.
  final LinuxUpdater? linuxUpdater;

  @override
  State<AppStudioApp> createState() => _AppStudioAppState();
}

/// How long a second exit request on Linux waits for the running teardown.
const _kLinuxExitWait = Duration(seconds: 15);

class _AppStudioAppState extends State<AppStudioApp> {
  /// The menu bar lives above [UnaApp], so dialogs it opens need the app's
  /// own navigator context.
  final _navigatorKey = GlobalKey<NavigatorState>();
  MacAppMenu? _macMenu;

  /// Non-null once the uninstall has run; the UI never comes back.
  UninstallResult? _uninstalled;
  bool _uninstalling = false;

  /// Lets the teardown run *before* macOS terminates us.
  ///
  /// This is the only place a quit can be awaited. `dispose()` is synchronous,
  /// and on ⌘Q the isolate is killed at the OS's convenience. `opencode serve`
  /// is an ordinary child process and survived every single quit, reparented
  /// to launchd — and the Serverpod runner is detached by design, so nothing
  /// at all takes it down with us. The reclaim in `main()` is the backstop;
  /// this is the fix.
  AppLifecycleListener? _lifecycle;
  bool _exiting = false;

  /// The exit teardown in progress, for a second exit request on Linux.
  Future<AppExitResponse>? _exitTeardown;

  /// The project the startup notice last fired for.
  ///
  /// Tracked as a path rather than a bool: switching straight from one project
  /// to another restarts the server and recompiles just as much as opening the
  /// first one, but `hasProject` never changes across that.
  String? _noticedProjectPath;

  /// Last value the File menu was synced against.
  ///
  /// `ToolchainController` notifies on every download progress tick, and
  /// `_sync` tears down and rebuilds the Open Recent items each time — two of
  /// those overlapping would duplicate entries. Only the transition matters.
  bool? _menuCanOpenProjects;

  /// Linux: offers to add the AppImage to the app menu, once per run.
  late final _addToApplications = AddToApplicationsOffer(
    widget.desktopIntegration,
  );

  /// Linux: the automatic update check, and the timer that runs it hourly
  /// (it looks only once the last check is a day old).
  late final _linuxUpdates = switch (widget.linuxUpdater) {
    final updater? => LinuxUpdateSchedule(updater),
    null => null,
  };
  Timer? _linuxUpdateTimer;

  @override
  void initState() {
    super.initState();
    _macMenu = MacAppMenu(
      session: widget.session,
      process: widget.process,
      agent: widget.agent,
      themeController: widget.themeController,
      onNewProject: _showNewProjectScreen,
      onCheckForUpdates: () => unawaited(widget.updates.checkForUpdates()),
      onUninstall: _confirmUninstall,
      canCheckForUpdates: () => widget.updates.state.canCheck,
      updatesUnavailableReason: () => widget.updates.state.unavailableReason,
      onSetAutomaticUpdates: (enabled) =>
          unawaited(widget.updates.setAutomaticallyChecks(enabled)),
      automaticUpdatesEnabled: () => widget.updates.state.automaticallyChecks,
      canOpenProjects: () => _canOpenProjects,
      onCreateAndApplyMigrations: () => _withNavigatorContext(
        (context) => createAndApplyMigrations(context, widget.process),
      ),
      onCreateRepairMigration: () => _withNavigatorContext(
        (context) => createRepairMigration(context, widget.process),
      ),
      logView: widget.logView,
    );
    // The menu item starts disabled if the updater is not ready yet; re-sync
    // when it settles.
    widget.updates.addListener(_syncMenu);
    // File → Open and Open Recent follow the toolchain, so the menu has to
    // re-sync when the last install lands.
    _menuCanOpenProjects = !_needsToolchainSetup;
    widget.toolchains.addListener(_onToolchainsChanged);
    widget.requirements.addListener(_onRequirementsChanged);
    _noticedProjectPath = widget.session.projectPath;
    widget.session.addListener(_onSessionChanged);
    _lifecycle = AppLifecycleListener(onExitRequested: _onExitRequested);
    // Windows signing out or shutting down: the same teardown, without the
    // close that would normally ask for it.
    onWindowsEndSession = () async {
      await _onExitRequested();
    };
    unawaited(_macMenu!.install());
    // With setup done, the start page is the first screen: offer once it is
    // up. Otherwise the end of setup offers (`_onToolchainsChanged`).
    if (!_needsToolchainSetup && !_belowRequirements) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _offerAddToApplications(),
      );
    }
    if (_linuxUpdates != null) {
      _linuxUpdateTimer = Timer.periodic(
        const Duration(hours: 1),
        (_) => _withNavigatorContext(_checkForUpdatesIfDue),
      );
    }
    // Clear anything a crashed install left behind. Fire and forget, so it
    // never delays launch; ToolchainSetupScreen drives the install itself.
    unawaited(widget.toolchains.collectGarbage());
  }

  /// Always answers [AppExitResponse.exit] — refusing would make the app
  /// unquittable, which is a far worse bug than a stray child process. The
  /// timeout is shorter than the one `dispose()` uses because the user is
  /// watching a quit here, not a relaunch.
  ///
  /// A second request while the teardown runs is answered at once on macOS
  /// and Windows (Windows drops a second close before it gets here, in
  /// `window_close.dart`). On Linux every route ends here — the close button,
  /// the window manager's close, File → Quit and Ctrl+Q — and answering "exit"
  /// at once quit the app mid-teardown, before the server was stopped. There
  /// it waits for the teardown instead, but at most [_kLinuxExitWait]: the CEF
  /// quit inside it has no timeout of its own, and a teardown that hangs must
  /// not make the app impossible to close.
  Future<AppExitResponse> _onExitRequested() {
    final running = _exitTeardown;
    if (running != null) {
      if (!currentHost.isLinux) return Future.value(AppExitResponse.exit);
      return running.timeout(
        _kLinuxExitWait,
        onTimeout: () => AppExitResponse.exit,
      );
    }
    return _exitTeardown = _runExitTeardown();
  }

  Future<AppExitResponse> _runExitTeardown() async {
    if (_exiting) return AppExitResponse.exit;
    _exiting = true;
    try {
      // Takes preview.json with it, so the agent is not left an address that
      // nothing answers.
      await widget.previewScreenshots.stop().timeout(
        const Duration(seconds: 1),
        onTimeout: () {},
      );
      await teardownSession(
        process: widget.process,
        agent: widget.agent,
        cloud: widget.cloud,
        timeout: const Duration(seconds: 6),
      );
    } catch (e) {
      debugPrint('exit teardown failed: $e');
    }
    // The teardown closed the runner connection; on Windows, let the kernel
    // finish closing it before the process goes (afunix.sys).
    await settleAfUnixSockets();
    return AppExitResponse.exit;
  }

  void _syncMenu() => _macMenu?.refresh();

  /// The Windows menu strip, with the same handlers [MacAppMenu] is given.
  Widget _withWindowsMenu(BuildContext context, Widget? child) =>
      WindowsAppMenuBar(
        host: currentHost,
        session: widget.session,
        process: widget.process,
        agent: widget.agent,
        themeController: widget.themeController,
        logView: widget.logView,
        onNewProject: _showNewProjectScreen,
        onCheckForUpdates: switch (widget.linuxUpdater) {
          final updater? => () => _withNavigatorContext(
            (context) => checkForUpdatesOnLinux(
              context,
              updater,
              onChecked: () => unawaited(widget.updates.refresh()),
            ),
          ),
          null => () => unawaited(widget.updates.checkForUpdates()),
        },
        onUninstall: _confirmUninstall,
        onAbout: _showAbout,
        canCheckForUpdates: () => widget.updates.state.canCheck,
        updatesUnavailableReason: () => widget.updates.state.unavailableReason,
        onSetAutomaticUpdates: (enabled) =>
            unawaited(widget.updates.setAutomaticallyChecks(enabled)),
        automaticUpdatesEnabled: () => widget.updates.state.automaticallyChecks,
        canOpenProjects: () => _canOpenProjects,
        onCreateAndApplyMigrations: () => _withNavigatorContext(
          (context) => createAndApplyMigrations(context, widget.process),
        ),
        onCreateRepairMigration: () => _withNavigatorContext(
          (context) => createRepairMigration(context, widget.process),
        ),
        changes: Listenable.merge([
          widget.updates,
          widget.requirements,
          widget.toolchains,
          widget.window,
          widget.desktopIntegration,
        ]),
        // The floating window is the panel and the device alone: the menus
        // stay on their shortcuts.
        stripHidden: () => widget.window.borderless,
        desktopIntegrationStatus: () => widget.desktopIntegration.status,
        onAddToApplications: () => _withNavigatorContext(
          (context) => addToApplications(context, widget.desktopIntegration),
        ),
        onRemoveFromApplications: () => _withNavigatorContext(
          (context) =>
              removeFromApplications(context, widget.desktopIntegration),
        ),
        child: child ?? const SizedBox.shrink(),
      );

  /// Runs a menu command that raises dialogs or toasts. The menu bar lives
  /// above `UnaApp`, so the navigator's context is the one to use.
  void _withNavigatorContext(Future<void> Function(BuildContext) command) {
    final context = _navigatorKey.currentContext;
    if (context != null) unawaited(command(context));
  }

  void _onToolchainsChanged() {
    final canOpen = !_needsToolchainSetup;
    if (canOpen == _menuCanOpenProjects) return;
    _menuCanOpenProjects = canOpen;
    // The same flip swaps the setup screen for the shell, or back.
    //
    // Deferred, unlike the other two callers: this notification arrives from a
    // listener that can be running mid-build, and popping a route from inside a
    // build is illegal.
    //
    // This is what closes `ToolchainSetupDialog` on a first run — the flip
    // lands while the install is still finishing up, so the dialog has not
    // popped itself yet. Its own self-close checks that its route is still
    // current for exactly that reason: a second pop here would take `home` with
    // it and leave an empty navigator.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Behind the requirements question nothing is swapped: that screen
      // stays until it is answered, and the clear would take its question.
      if (!mounted || _belowRequirements) return;
      _clearPushedRoutes();
      // After the clear, or it would take the question with it.
      if (canOpen) _offerAddToApplications();
    });
    _syncMenu();
  }

  /// "Try Anyway" on the requirements question: the gate lifts and setup or
  /// the start page takes the screen, as if the app had just opened on it.
  void _onRequirementsChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _belowRequirements) return;
      _clearPushedRoutes();
      if (!_needsToolchainSetup) _offerAddToApplications();
    });
    _syncMenu();
  }

  /// Linux, as an AppImage nobody added to the app menu: asks whether to,
  /// once per run, over the start page and never among setup's dialogs.
  ///
  /// Then, on Linux, the automatic update check, so the two questions come
  /// one after the other rather than on top of each other.
  void _offerAddToApplications() {
    if (!mounted) return;
    _withNavigatorContext((context) async {
      await _addToApplications.offerOnce(context, onStartPage: _onStartPage);
      if (context.mounted) await _checkForUpdatesIfDue(context);
    });
  }

  /// Whether the start page is what the window shows: no project open, no
  /// setup, no uninstall, and nothing pushed over it. New Project and
  /// Settings are routes over the start page, and a question raised over
  /// them could quit the app in the middle of `serverpod create` or a tool
  /// install.
  bool _onStartPage() =>
      mounted &&
      widget.session.projectPath == null &&
      !_belowRequirements &&
      !_needsToolchainSetup &&
      _uninstalled == null &&
      nothingPushedOver(_navigatorKey);

  /// Linux: the daily update check, over the start page only.
  Future<void> _checkForUpdatesIfDue(BuildContext context) async {
    await _linuxUpdates?.checkIfDue(
      context,
      onStartPage: _onStartPage,
      onChecked: () => unawaited(widget.updates.refresh()),
    );
  }

  /// Whether the first-run setup screen owns the window — see
  /// [ToolchainController.needsSetup].
  bool get _needsToolchainSetup => widget.toolchains.needsSetup;

  /// The requirements question owns the window: the computer falls short and
  /// the user has not yet chosen to go on.
  bool get _belowRequirements => widget.requirements.blocksLaunch;

  /// What File → Open, Open Recent and Settings follow: neither gate is up.
  bool get _canOpenProjects => !_needsToolchainSetup && !_belowRequirements;

  /// Opening a project auto-starts the server, so this is the moment the long
  /// first compile begins — say so before it looks like a hang.
  void _onSessionChanged() {
    final path = widget.session.projectPath;
    if (path == _noticedProjectPath) return;
    _noticedProjectPath = path;
    if (path != null) {
      appAnalytics.projectOpened();
      // Every project opens to its preview, on an upright phone; the log is
      // one click away.
      widget.logView.projectOpened();
      widget.previewMode.projectOpened();
    }
    // Reshapes the window before the shell rebuilds for the new project.
    widget.window.setProject(widget.session.projectName);
    // The session can notify mid-build (closing a project rebuilds the shell),
    // and pushing a route from inside a build is illegal.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navigatorContext = _navigatorKey.currentContext;
      if (!mounted || navigatorContext == null) return;
      // The shell swaps the start page for the panes underneath whatever is
      // pushed over it — ⌘O and Open Recent stay live while the Create
      // Project screen is up, and a project opened that way would otherwise
      // load behind it.
      _clearPushedRoutes();
      if (path == null) return;
      unawaited(_showProjectNotices(path));
    });
  }

  /// The two project notices, in order and never stacked.
  ///
  /// "Starting your project" covers the compile; it closes itself the moment
  /// the project is up, so awaiting it here is also how we wait out a user who
  /// leaves it sitting there. Only then does the "has started" notice go up.
  /// Pushing that one on a timer instead would land it on top of the first.
  Future<void> _showProjectNotices(String path) async {
    final startupContext = _navigatorKey.currentContext;
    if (startupContext == null) return;
    await maybeShowProjectStartupNotice(
      startupContext,
      process: widget.process,
    );
    if (!mounted || widget.session.projectPath != path) return;

    await _awaitProjectReady(path);
    // The project can be closed, swapped or restarted across a compile that
    // takes minutes, and the notice must not arrive for a project that is no
    // longer open.
    if (!mounted || widget.session.projectPath != path) return;

    final navigatorContext = _navigatorKey.currentContext;
    if (navigatorContext == null || !navigatorContext.mounted) return;
    await maybeShowProjectStartedNotice(
      navigatorContext,
      editors: widget.editors,
    );
  }

  /// Completes when the project is running, or when it is no longer [path].
  Future<void> _awaitProjectReady(String path) {
    if (widget.process.projectIsReady) return Future.value();

    final done = Completer<void>();
    void check() {
      if (done.isCompleted) return;
      if (!widget.process.projectIsReady &&
          widget.session.projectPath == path) {
        return;
      }
      done.complete();
    }

    widget.process.addListener(check);
    widget.session.addListener(check);
    return done.future.whenComplete(() {
      widget.process.removeListener(check);
      widget.session.removeListener(check);
    });
  }

  /// Drops everything pushed over [UnaApp.home].
  ///
  /// `home` is the *first* route, so swapping it happens underneath anything
  /// pushed on top: the new screen is there, and invisible. That is how
  /// uninstalling with the New Project screen open left the user filling in
  /// a form for an app that had just deleted itself.
  ///
  /// Called from the three transitions that replace the screen rather than
  /// from `build`, so it stays a consequence of the thing that happened and
  /// not a side effect of painting.
  ///
  /// `Navigator.pop` does not consult `PopScope`, which is what makes this
  /// work on the New Project screen mid-run — a screen the *user* may not
  /// dismiss is still cleared by the app.
  void _clearPushedRoutes() =>
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);

  /// Runs the full uninstall, then replaces the UI with a dead-end screen.
  ///
  /// Nothing is restored afterwards: the toolchain is gone, preferences are
  /// cleared and the session is stopped, so returning to the normal UI would
  /// only let the user act on things that no longer exist — and re-saving a
  /// preference would undo part of what they just asked for.
  /// Windows' Help → About App Studio.
  void _showAbout() {
    final navigatorContext = _navigatorKey.currentContext;
    if (!mounted || navigatorContext == null) return;
    unawaited(showAboutAppStudio(
      navigatorContext,
      versionLabel: widget.updates.state.versionLabel,
    ));
  }

  Future<void> _confirmUninstall() async {
    final navigatorContext = _navigatorKey.currentContext;
    if (!mounted || navigatorContext == null || _uninstalled != null) return;

    final uninstaller = Uninstaller(
      toolchains: widget.toolchains,
      process: widget.process,
      agent: widget.agent,
      cloud: widget.cloud,
    );
    final removable = await widget.toolchains.removableTools();
    if (!mounted || !navigatorContext.mounted) return;
    final choice = await showUninstallConfirmDialog(
      navigatorContext,
      removableTools: removable,
    );
    if (choice == null || !mounted) return;

    // Both screens this leads to replace `home`, which is below anything the
    // user still has open.
    _clearPushedRoutes();
    setState(() => _uninstalling = true);
    final result = await uninstaller.run(choice);

    if (!mounted) return;
    setState(() {
      _uninstalling = false;
      _uninstalled = result;
    });
  }

  void _showNewProjectScreen() {
    final navigatorContext = _navigatorKey.currentContext;
    if (!mounted || navigatorContext == null) return;
    unawaited(
      showNewProjectScreen(
        navigatorContext,
        toolchains: widget.toolchains,
        session: widget.session,
      ),
    );
  }

  @override
  void dispose() {
    _linuxUpdateTimer?.cancel();
    _lifecycle?.dispose();
    widget.updates.removeListener(_syncMenu);
    widget.toolchains.removeListener(_onToolchainsChanged);
    widget.requirements.removeListener(_onRequirementsChanged);
    widget.session.removeListener(_onSessionChanged);
    _macMenu?.dispose();
    // Same teardown Sparkle runs before it relaunches, so the two paths cannot
    // drift apart. Skipped when the exit hook already ran it — that one was
    // awaited, and this one cannot be.
    if (!_exiting) {
      unawaited(
        teardownSession(
          process: widget.process,
          agent: widget.agent,
          cloud: widget.cloud,
        ),
      );
    }
    widget.updates.dispose();
    // `teardownSession` stops the agent; this releases the notifier. It used to
    // do both, which is why the stop could not be awaited.
    widget.agent.dispose();
    widget.process.dispose();
    widget.cloud.dispose();
    widget.session.dispose();
    widget.themeController.dispose();
    widget.window.dispose();
    widget.previewMode.dispose();
    widget.logView.dispose();
    widget.desktopIntegration.dispose();
    widget.requirements.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.themeController,
        widget.requirements,
        widget.toolchains,
        widget.window,
      ]),
      builder: (context, _) {
        return UnaApp(
          navigatorKey: _navigatorKey,
          title: 'App Studio',
          debugShowCheckedModeBanner: false,
          theme: buildLightTheme(),
          darkTheme: buildDarkTheme(),
          themeMode: widget.themeController.mode,
          formFactor: kAppFormFactor,
          // UnaApp paints an opaque background behind every route; with the
          // floating window that would hide the desktop around the panel and
          // the device.
          backgroundColor: widget.window.transparent
              ? const Color(0x00000000)
              : null,
          // Windows and Linux have no menu bar to add to: the menus are a
          // strip in the window, over every screen. macOS gets `MacAppMenu`.
          builder: currentHost.isWindows || currentHost.isLinux
              ? _withWindowsMenu
              : null,
          home: switch (_uninstalled) {
            final result? => UninstalledScreen(result: result),
            // The teardown stops the server and the agent, which takes a
            // moment; the shell would otherwise keep rendering panes for a
            // session that is being dismantled underneath it.
            null when _uninstalling => const UninstallingScreen(),
            // First of the two gates: a computer that cannot run a project
            // should not be taken through setup's downloads to find out.
            null when _belowRequirements => SystemRequirementsScreen(
              requirements: widget.requirements,
            ),
            // Before the start page, not over it: there is nothing to create or
            // open a project with yet.
            null when _needsToolchainSetup => ToolchainSetupScreen(
              toolchains: widget.toolchains,
            ),
            null => StudioShell(
              toolchains: widget.toolchains,
              session: widget.session,
              process: widget.process,
              agent: widget.agent,
              editors: widget.editors,
              cloud: widget.cloud,
              themeController: widget.themeController,
              previewMode: widget.previewMode,
              logView: widget.logView,
              window: widget.window,
            ),
          },
        );
      },
    );
  }
}
