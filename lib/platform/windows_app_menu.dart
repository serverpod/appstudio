import 'dart:async';
import 'dart:ui' show AppExitType;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:una/una.dart';

import '../agent/agent_controller.dart';
import '../process/serverpod_process.dart';
import '../session/project_session.dart';
import '../theme/theme_controller.dart';
import '../ui/server_log/log_view_controller.dart';
import '../ui/server_log/server_log_view.dart';
import '../util/open_url.dart';
import '../util/prompt_generator.dart';
import 'host_platform.dart';
import 'linux/desktop_integration_status.dart';

/// The Windows and Linux counterpart of [MacAppMenu]: the same commands with
/// the same rules for when each is live, as a menu strip across the top of the
/// window with `Ctrl` shortcuts — neither has a menu bar of its own to add
/// them to.
///
/// File · View · Server · Logs · Help, the Windows order: Settings and Exit
/// live in File, updates and Uninstall in Help. On Linux ([host]) Exit is
/// Quit on Ctrl+Q, as Linux apps name it, and Uninstall is left out until
/// the uninstaller knows Linux's folders (specs/linux_port.md, PR 5). Every enabled/checked rule
/// here is the one `macos_app_menu.dart` applies to the same command; the two
/// are kept apart so macOS's native menu is untouched.
///
/// The shortcuts are a [HardwareKeyboard] handler rather than a `Shortcuts`
/// widget: they must work whatever has focus — the start page, the shell,
/// the preview — as the macOS menu's key equivalents do. None of them is a
/// key a text field uses.
class WindowsAppMenuBar extends StatefulWidget {
  const WindowsAppMenuBar({
    super.key,
    required this.session,
    required this.process,
    required this.agent,
    required this.themeController,
    required this.logView,
    required this.onNewProject,
    required this.onCheckForUpdates,
    required this.onUninstall,
    required this.onAbout,
    required this.canCheckForUpdates,
    required this.updatesUnavailableReason,
    required this.onSetAutomaticUpdates,
    required this.automaticUpdatesEnabled,
    required this.canOpenProjects,
    required this.onCreateAndApplyMigrations,
    required this.onCreateRepairMigration,
    required this.changes,
    required this.child,
    this.stripHidden,
    this.host = HostPlatform.windows,
    this.desktopIntegrationStatus,
    this.onAddToApplications,
    this.onRemoveFromApplications,
  });

  /// Windows or Linux: the two differ in how quitting is named and bound, and
  /// in whether Uninstall is offered.
  final HostPlatform host;

  final ProjectSession session;
  final ServerpodProcessController process;
  final AgentController agent;
  final ThemeController themeController;
  final LogViewController logView;
  final VoidCallback onNewProject;
  final VoidCallback onCheckForUpdates;
  final VoidCallback onUninstall;

  /// Help → About App Studio: Windows has no system About panel.
  final VoidCallback onAbout;
  final bool Function() canCheckForUpdates;
  final String? Function() updatesUnavailableReason;
  final ValueChanged<bool> onSetAutomaticUpdates;
  final bool Function() automaticUpdatesEnabled;

  /// False while first-run setup owns the screen: no New, Open or Settings.
  final bool Function() canOpenProjects;
  final VoidCallback onCreateAndApplyMigrations;
  final VoidCallback onCreateRepairMigration;

  /// Anything else the menu reads that can change — the updater and the
  /// toolchain — so it is redrawn when they do.
  final Listenable changes;

  /// The app, under the menu strip.
  final Widget child;

  /// True while the strip should not show — the project window hides it
  /// whenever its floating phone or tablet layout is up; the caller decides.
  /// The shortcuts stay live, as the macOS menu bar's do.
  final bool Function()? stripHidden;

  /// Linux: whether App Studio is in the app menu, for Help → Add to
  /// Applications or Remove from Applications. Neither shows without it.
  final DesktopIntegrationStatus Function()? desktopIntegrationStatus;
  final VoidCallback? onAddToApplications;
  final VoidCallback? onRemoveFromApplications;

  @override
  State<WindowsAppMenuBar> createState() => _WindowsAppMenuBarState();
}

class _WindowsAppMenuBarState extends State<WindowsAppMenuBar> {
  late Listenable _listenable;

  /// The runner's apps, by id and name: the Logs menu lists them. The log
  /// notifies on every line, so the menu redraws only when this changes.
  String _appsSignature = '';

  @override
  void initState() {
    super.initState();
    _listen();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void didUpdateWidget(WindowsAppMenuBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _unlisten(oldWidget);
    _listen();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _unlisten(widget);
    super.dispose();
  }

  void _listen() {
    _listenable = Listenable.merge([
      widget.session,
      widget.process,
      widget.logView,
      widget.themeController,
      widget.changes,
    ])..addListener(_redraw);
    _appsSignature = _signature();
    widget.process.log.addListener(_onLogChanged);
  }

  void _unlisten(WindowsAppMenuBar of) {
    _listenable.removeListener(_redraw);
    of.process.log.removeListener(_onLogChanged);
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  String _signature() => [
    for (final app in widget.process.log.apps) '${app.id}\u0000${app.name}',
  ].join('\u0001');

  void _onLogChanged() {
    final signature = _signature();
    if (signature == _appsSignature) return;
    _appsSignature = signature;
    _redraw();
  }

  // -- commands -------------------------------------------------------------
  //
  // Each one re-checks its own rule: a shortcut can land between a state
  // change and the menu catching up with it.

  bool get _canOpen => widget.canOpenProjects();
  bool get _hasProject => widget.session.hasProject;
  bool get _idle => widget.process.runningAction == null;
  bool get _canHotRestart => widget.process.canHotRestart && _idle;
  bool get _canFullRestart => widget.process.canRestart;
  bool get _canMigrate => widget.process.canMigrate && _idle;

  Future<void> _newProject() async {
    if (!_canOpen) return;
    if (_hasProject) {
      await _closeProject();
      // `main.dart` clears pushed routes a frame after a project closes; a
      // screen pushed now would go with them.
      await WidgetsBinding.instance.endOfFrame;
    }
    widget.onNewProject();
  }

  void _open() {
    if (_canOpen) unawaited(widget.session.openProjectPicker());
  }

  Future<void> _closeProject() async {
    if (!_hasProject) return;
    if (widget.process.canStop) await widget.process.stop();
    widget.session.closeProject();
  }

  void _settings() {
    if (_canOpen) widget.agent.openSettings();
  }

  /// The same teardown the window's close button runs.
  void _exit() => unawaited(
    ServicesBinding.instance.exitApplication(AppExitType.cancelable),
  );

  void _hotRestart() {
    if (_canHotRestart) unawaited(widget.process.hotRestart());
  }

  void _fullRestart() {
    if (_canFullRestart) unawaited(widget.process.restart());
  }

  void _migrate() {
    if (_canMigrate) widget.onCreateAndApplyMigrations();
  }

  void _toggleLogs() {
    if (_hasProject) widget.logView.toggleVisible();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keyboard = HardwareKeyboard.instance;
    if (!keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      return false;
    }
    final shift = keyboard.isShiftPressed;
    final VoidCallback? action = switch (event.logicalKey) {
      LogicalKeyboardKey.keyN when !shift => () => unawaited(_newProject()),
      LogicalKeyboardKey.keyO when !shift => _open,
      LogicalKeyboardKey.keyW when !shift => () => unawaited(_closeProject()),
      LogicalKeyboardKey.comma when !shift => _settings,
      LogicalKeyboardKey.keyR => shift ? _fullRestart : _hotRestart,
      LogicalKeyboardKey.keyM when !shift => _migrate,
      LogicalKeyboardKey.keyL when !shift => _toggleLogs,
      LogicalKeyboardKey.keyQ when !shift && widget.host.isLinux => _exit,
      _ => null,
    };
    if (action == null) return false;
    action();
    return true;
  }

  // -- the strip ------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final scheme = UnaTheme.of(context).colorScheme;
    // The menus open in an overlay; the navigator's own is below this.
    return Overlay.wrap(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Swapped for an empty box rather than removed, so [child] keeps
          // its place in the tree and nothing under it is rebuilt.
          if (widget.stripHidden?.call() ?? false)
            const SizedBox.shrink()
          else
            ColoredBox(
              color: scheme.background,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    // A strip across the window, not a floating control: no
                    // border, corners or shadow of its own.
                    child: UnaMenubar(
                      border: UnaBorder.none,
                      borderRadius: BorderRadius.zero,
                      stripShadows: const [],
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      items: [
                        _menu('File', _fileItems()),
                        _menu('View', _viewItems()),
                        _menu('Server', _serverItems()),
                        _menu('Logs', _logsItems()),
                        _menu('Help', _helpItems()),
                      ],
                    ),
                  ),
                  const UnaDivider(margin: EdgeInsets.zero),
                ],
              ),
            ),
          Expanded(child: widget.child),
        ],
      ),
    );
  }

  Widget _menu(String title, List<Widget> items) =>
      UnaMenubarItem(items: items, child: Text(title));

  static const _divider = UnaMenuDivider();

  /// A command. A submenu shows its own caret; a shortcut is only drawn —
  /// [_onKey] binds it.
  Widget _item(
    String label, {
    VoidCallback? onPressed,
    bool enabled = true,
    String? shortcut,
    List<Widget> items = const [],
  }) {
    return UnaMenuItem(
      enabled: enabled,
      onPressed: onPressed,
      shortcut: shortcut == null ? null : UnaMenuShortcut.text(shortcut),
      items: items,
      child: Text(label),
    );
  }

  /// A choice of one [T] from [options], each a label, marked with a dot.
  Widget _choice<T>({
    required T value,
    required ValueChanged<T> onChanged,
    bool enabled = true,
    required List<Widget> children,
  }) => UnaMenuRadioGroup<T>(
    value: value,
    onChanged: enabled ? onChanged : null,
    children: children,
  );

  List<Widget> _fileItems() {
    final recents = widget.session.recents;
    return [
      _item(
        'New Project',
        shortcut: 'Ctrl+N',
        enabled: _canOpen,
        onPressed: () => unawaited(_newProject()),
      ),
      _item('Open...', shortcut: 'Ctrl+O', enabled: _canOpen, onPressed: _open),
      _item(
        'Open Recent',
        enabled: recents.isNotEmpty && _canOpen,
        items: [
          for (final path in recents)
            _item(
              p.basename(path),
              onPressed: () => unawaited(widget.session.openPath(path)),
            ),
        ],
      ),
      _divider,
      _item(
        'Close',
        shortcut: 'Ctrl+W',
        enabled: _hasProject,
        onPressed: () => unawaited(_closeProject()),
      ),
      _divider,
      _item(
        'Settings...',
        shortcut: 'Ctrl+,',
        enabled: _canOpen,
        onPressed: _settings,
      ),
      _divider,
      widget.host.isLinux
          ? _item('Quit', shortcut: 'Ctrl+Q', onPressed: _exit)
          : _item('Exit', shortcut: 'Alt+F4', onPressed: _exit),
    ];
  }

  List<Widget> _viewItems() {
    void set(UnaThemeMode m) => unawaited(widget.themeController.setMode(m));
    return [
      _item(
        'Appearance',
        items: [
          _choice<UnaThemeMode>(
            value: widget.themeController.mode,
            onChanged: set,
            children: const [
              UnaMenuRadioItem(
                value: UnaThemeMode.system,
                child: Text('Use System Appearance'),
              ),
              _divider,
              UnaMenuRadioItem(
                value: UnaThemeMode.light,
                child: Text('Light Mode'),
              ),
              UnaMenuRadioItem(value: UnaThemeMode.dark, child: Text('Dark Mode')),
            ],
          ),
        ],
      ),
    ];
  }

  List<Widget> _serverItems() => [
    _item(
      'Hot Restart',
      shortcut: 'Ctrl+R',
      enabled: _canHotRestart,
      onPressed: _hotRestart,
    ),
    _item(
      'Full Restart',
      shortcut: 'Ctrl+Shift+R',
      enabled: _canFullRestart,
      onPressed: _fullRestart,
    ),
    _divider,
    _item(
      'Create and Apply Migrations',
      shortcut: 'Ctrl+M',
      enabled: _canMigrate,
      onPressed: _migrate,
    ),
    _item(
      'Create Repair Migration',
      enabled: _canMigrate,
      onPressed: widget.onCreateRepairMigration,
    ),
  ];

  List<Widget> _logsItems() {
    final logView = widget.logView;
    final open = _hasProject;
    return [
      _item(
        logView.visible ? 'Hide Logs' : 'Show Logs',
        shortcut: 'Ctrl+L',
        enabled: open,
        onPressed: _toggleLogs,
      ),
      _divider,
      _choice<LeftPaneTab>(
        value: logView.tab,
        enabled: open,
        onChanged: (tab) {
          if (tab case LogTab(:final source)) logView.show(source);
        },
        children: [
          const UnaMenuRadioItem<LeftPaneTab>(
            value: LeftPaneTab.server,
            child: Text('Server'),
          ),
          for (final app in widget.process.log.apps)
            UnaMenuRadioItem<LeftPaneTab>(
              value: LogTab(AppLogSource(app.id)),
              child: Text(app.name),
            ),
        ],
      ),
      _divider,
      _item(
        'Log Level',
        enabled: open,
        items: [
          _choice<LogLevelFilter>(
            value: logView.level,
            onChanged: (level) => logView.level = level,
            children: [
              for (final level in LogLevelFilter.values)
                UnaMenuRadioItem(value: level, child: Text(level.label)),
            ],
          ),
        ],
      ),
    ];
  }

  List<Widget> _helpItems() {
    final canCheck = widget.canCheckForUpdates();
    final reason = widget.updatesUnavailableReason();
    return [
      _item(
        'Open Prompt Generator',
        onPressed: () => unawaited(openUrl(kPromptGeneratorUrl)),
      ),
      _divider,
      _item(
        reason == null ? 'Check for Updates...' : 'Check for Updates ($reason)',
        enabled: canCheck,
        onPressed: widget.onCheckForUpdates,
      ),
      UnaMenuCheckboxItem(
        enabled: canCheck,
        value: widget.automaticUpdatesEnabled(),
        onChanged: widget.onSetAutomaticUpdates,
        child: const Text('Check for Updates Automatically'),
      ),
      _divider,
      if (!widget.host.isLinux) ...[
        _item('Uninstall App Studio...', onPressed: widget.onUninstall),
        _divider,
      ],
      // Only one of the two, and only for an AppImage nobody else added.
      if (widget.host.isLinux)
        ...switch (widget.desktopIntegrationStatus?.call()) {
          DesktopIntegrationStatus.notAdded => [
            _item(
              'Add to Applications...',
              onPressed: widget.onAddToApplications,
            ),
            _divider,
          ],
          DesktopIntegrationStatus.addedByAppStudio => [
            _item(
              'Remove from Applications...',
              onPressed: widget.onRemoveFromApplications,
            ),
            _divider,
          ],
          _ => const <Widget>[],
        },
      _item('About App Studio', onPressed: widget.onAbout),
    ];
  }
}
