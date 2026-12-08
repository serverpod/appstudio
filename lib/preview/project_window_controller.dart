import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../platform/app_window.dart';
import '../widgets/app_dialog.dart';
import 'preview_mode_controller.dart';
import 'project_window_geometry.dart';

/// Shapes the native window for whatever the app is showing.
///
/// With no project, a small ordinary window for the start page and setup.
/// With one, the window follows the preview: a phone or a tablet floats
/// beside the panel in a borderless, see-through window sized to the two of
/// them; the desktop preview fills an ordinary window with the panel docked
/// on its left. Opening the logs widens the panel.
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
    _setTitle(name ?? 'App Studio');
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
    if (_geometry == null || _geometry!.logsOpen == _logsOpen()) return;
    _update(anchor: WindowAnchor.topRight);
  }

  void _update({WindowAnchor anchor = WindowAnchor.center}) {
    final ProjectWindowGeometry? next;
    if (_projectName == null) {
      next = null;
    } else {
      next = computeProjectWindowGeometry(
        view: _previewMode.view,
        logsOpen: _logsOpen(),
        transparent: _window.supportsFloating,
        screen: _screen,
      );
    }
    final layout = next?.windowLayout ??
        const WindowLayout.normal(
          size: kStartWindowSize,
          minSize: kStartWindowMinSize,
          frameKey: 'start',
        );
    DialogScrim.shaped = next?.transparent ?? false;

    final geometryChanged = next != _geometry;
    _geometry = next;
    if (layout != _applied) {
      // Toggling the logs grows the panel away from the device beside it;
      // everything else keeps the window's middle where it was.
      final beside = next != null &&
          next.floating &&
          next.placement == PanelPlacement.left;
      _applied = layout;
      _run(_window.applyLayout(_withAnchor(
        layout,
        beside ? anchor : WindowAnchor.center,
      )));
    }
    if (geometryChanged) notifyListeners();
  }

  void _setTitle(String title) {
    if (title == _title) return;
    _title = title;
    _run(_window.setTitle(title));
  }

  static WindowLayout _withAnchor(WindowLayout layout, WindowAnchor anchor) {
    if (layout.anchor == anchor) return layout;
    if (layout.floating) {
      return WindowLayout.floating(
        size: layout.size,
        margin: layout.margin,
        anchor: anchor,
      );
    }
    return WindowLayout.normal(
      size: layout.size,
      minSize: layout.minSize,
      resizable: layout.resizable,
      frameKey: layout.frameKey,
      anchor: anchor,
    );
  }

  /// Native window calls are fire-and-forget: a window that failed to go
  /// see-through is a cosmetic bug, not one worth an unhandled error.
  void _run(Future<void> future) {
    unawaited(future.catchError((Object e) {
      debugPrint('Window call failed: $e');
    }));
  }

  @override
  void dispose() {
    _previewMode.removeListener(_onPreviewChanged);
    _logs.removeListener(_onLogsChanged);
    super.dispose();
  }
}
