import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../platform/app_window.dart';
import '../widgets/app_dialog.dart';
import 'preview_mode_controller.dart';
import 'project_window_geometry.dart';

/// The window's title with no project open: the start page and the screens
/// that share its window.
const kStartWindowTitle = 'Serverpod App Studio';

/// Shapes the native window for whatever the app is showing.
///
/// With no project, a small ordinary window for the start page and setup.
/// With one, the window follows the preview: a phone or a tablet floats
/// beside the panel in a borderless, see-through window sized to the two of
/// them; the desktop preview fills an ordinary window with the panel docked
/// on its left. The logs open inside the panel, so they change no size.
///
/// The one place this policy lives, so the shell only draws [geometry] and
/// the native side only does what [AppWindowPlatform] asks.
class ProjectWindowController extends ChangeNotifier {
  ProjectWindowController({
    required this._window,
    required this._previewMode,
    required this._logs,
    required this._logsOpen,
  }) {
    _previewMode.addListener(_onPreviewChanged);
    _logs.addListener(_onLogsChanged);
  }

  final AppWindowPlatform _window;
  final PreviewModeController _previewMode;

  /// Notifies when the logs open or close — and for other things about them,
  /// which [_onLogsChanged] sees through.
  final Listenable _logs;
  final bool Function() _logsOpen;

  bool _started = false;
  String? _projectName;
  Size? _screen;
  ProjectWindowGeometry? _geometry;
  WindowLayout? _applied;
  String? _title;

  /// Where the project window's parts go, or null with no project open.
  ProjectWindowGeometry? get geometry => _geometry;

  /// Whether the window is see-through: the app paints nothing behind the
  /// floating shapes.
  bool get transparent => _geometry?.transparent ?? false;

  /// Whether the window has no title bar, so the app draws the window's
  /// buttons and its drag area itself.
  bool get borderless => transparent;

  /// The project's name, or null when none is open.
  ///
  /// The first call shapes the window whatever it is given: the window the
  /// platform opened is not one this controller chose.
  void setProject(String? name) {
    if (_started && name == _projectName) return;
    _started = true;
    final opening = name != null && _projectName == null;
    _projectName = name;
    _setTitle(name ?? kStartWindowTitle);
    if (opening) {
      // The screen the window is on now, for the scale a tablet needs.
      unawaited(_refreshScreen());
    }
    _update();
  }

  void startDrag() => _run(_window.startDrag());

  void press(WindowButton button) => _run(_window.press(button));

  Future<void> _refreshScreen() async {
    try {
      final screen = await _window.visibleScreenSize();
      if (screen == null || screen == _screen) return;
      _screen = screen;
      _update();
    } catch (e) {
      debugPrint('Window: no screen size: $e');
    }
  }

  /// A new device may need a new scale, on whichever screen the window has
  /// been moved to since.
  void _onPreviewChanged() {
    _update();
    if (_projectName != null) unawaited(_refreshScreen());
  }

  void _onLogsChanged() {
    // The log needs the panel's width: opening it brings a minimized panel
    // back for good, so closing it does not shrink the panel again.
    if (_logsOpen() && _previewMode.panelCollapsed) {
      _previewMode.setPanelCollapsed(false);
      return; // That notified, and updated.
    }
    if (_geometry == null || _geometry!.logsOpen == _logsOpen()) return;
    _update();
  }

  void _update() {
    final ProjectWindowGeometry? next;
    if (_projectName == null) {
      next = null;
    } else {
      next = computeProjectWindowGeometry(
        view: _previewMode.view,
        logsOpen: _logsOpen(),
        collapsed: _previewMode.panelCollapsed,
        transparent: _window.supportsFloating,
        screen: _screen,
      );
    }
    final previous = _geometry;
    // Minimizing or bringing back the panel keeps the device where it is:
    // the panel's side of the window moves, not the device's.
    final anchor =
        next != null &&
            previous != null &&
            previous.view == next.view &&
            previous.collapsed != next.collapsed
        ? switch (next.placement) {
            PanelPlacement.left => WindowAnchor.topRight,
            PanelPlacement.below => WindowAnchor.topLeft,
          }
        : WindowAnchor.center;
    final layout =
        next?.windowLayoutFrom(anchor) ??
        const WindowLayout.normal(
          size: kStartWindowSize,
          minSize: kStartWindowMinSize,
          frameKey: 'start',
        );
    DialogScrim.shaped = next?.transparent ?? false;

    final geometryChanged = next != _geometry;
    _geometry = next;
    if (layout != _applied) {
      _applied = layout;
      _run(_window.applyLayout(layout));
    }
    if (geometryChanged) notifyListeners();
  }

  void _setTitle(String title) {
    if (title == _title) return;
    _title = title;
    _run(_window.setTitle(title));
  }

  /// Native window calls are fire-and-forget: a window that failed to go
  /// see-through is a cosmetic bug, not one worth an unhandled error.
  void _run(Future<void> future) {
    unawaited(
      future.catchError((Object e) {
        debugPrint('Window call failed: $e');
      }),
    );
  }

  @override
  void dispose() {
    _previewMode.removeListener(_onPreviewChanged);
    _logs.removeListener(_onLogsChanged);
    super.dispose();
  }
}
