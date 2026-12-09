import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Which point of the window stays put when a layout changes its size.
///
/// In UI terms (top-left origin); the native side translates. The window is
/// then kept on the visible screen, which can move it after all.
enum WindowAnchor {
  /// The middle of the window: a window that changes what it shows.
  center,

  /// The top-left corner: something grows to the right or downwards.
  topLeft,

  /// The top-right corner: the panel grows to the left beside a device that
  /// stays where it is.
  topRight,
}

/// What the native window should be.
@immutable
class WindowLayout {
  /// An ordinary window with the platform's title bar.
  ///
  /// [frameKey] names a frame the native side remembers for this run: leaving
  /// a resizable layout with a key saves the window's frame under it, and
  /// coming back to that key restores it instead of applying [size].
  const WindowLayout.normal({
    required this.size,
    required this.minSize,
    this.resizable = true,
    this.frameKey,
    this.anchor = WindowAnchor.center,
  })  : floating = false,
        margin = 0;

  /// A borderless, see-through window of exactly [size], which the app fills
  /// with shapes that float on the desktop. [margin] is the transparent room
  /// around them for their shadows: a drag may take that much past the top of
  /// the screen, so the shapes themselves can reach it.
  const WindowLayout.floating({
    required this.size,
    required this.margin,
    this.anchor = WindowAnchor.center,
  })  : floating = true,
        minSize = size,
        resizable = false,
        frameKey = null;

  final bool floating;

  /// The window's content size, in logical pixels.
  final Size size;
  final Size minSize;
  final bool resizable;
  final String? frameKey;
  final WindowAnchor anchor;
  final double margin;

  Map<String, Object?> toArgs() => {
        'floating': floating,
        'width': size.width,
        'height': size.height,
        'minWidth': minSize.width,
        'minHeight': minSize.height,
        'resizable': resizable,
        'frameKey': frameKey,
        'anchor': anchor.name,
        'margin': margin,
      };

  @override
  bool operator ==(Object other) =>
      other is WindowLayout &&
      other.floating == floating &&
      other.size == size &&
      other.minSize == minSize &&
      other.resizable == resizable &&
      other.frameKey == frameKey &&
      other.anchor == anchor &&
      other.margin == margin;

  @override
  int get hashCode => Object.hash(
        floating,
        size,
        minSize,
        resizable,
        frameKey,
        anchor,
        margin,
      );

  @override
  String toString() => floating
      ? 'WindowLayout.floating(${size.width}x${size.height}, ${anchor.name})'
      : 'WindowLayout.normal(${size.width}x${size.height}, '
          'min ${minSize.width}x${minSize.height}, key $frameKey)';
}

/// A button a floating window draws for itself, having no title bar.
enum WindowButton { close, minimize }

/// The native window, as the project window needs it.
///
/// An interface rather than the channel itself so the layout policy in
/// `ProjectWindowController` can be tested without a platform.
abstract class AppWindowPlatform {
  /// Whether the window can go borderless and see-through. macOS and Windows
  /// can; elsewhere the floating layout is drawn inside an ordinary window.
  bool get supportsFloating;

  /// The size of the screen area a window may use — less the menu bar, the
  /// Dock or the taskbar — on the screen the window is on. Null when the
  /// platform cannot say.
  Future<Size?> visibleScreenSize();

  Future<void> applyLayout(WindowLayout layout);

  /// Moves the window with the mouse until the button is released. Called
  /// from a pointer-down on a drag area.
  Future<void> startDrag();

  Future<void> press(WindowButton button);

  Future<void> setTitle(String title);
}

/// `dev.serverpod.appstudio/window`: `MainFlutterWindow.swift` on macOS,
/// `windows/runner/app_window.cpp` on Windows and `linux/runner/app_window.cc`
/// on Linux (which has no floating window).
class AppWindowChannel implements AppWindowPlatform {
  const AppWindowChannel();

  static const MethodChannel _channel =
      MethodChannel('dev.serverpod.appstudio/window');

  @override
  bool get supportsFloating =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows;

  @override
  Future<Size?> visibleScreenSize() async {
    final result =
        await _channel.invokeMapMethod<String, Object?>('visibleScreenSize');
    final width = result?['width'];
    final height = result?['height'];
    if (width is! num || height is! num || width <= 0 || height <= 0) {
      return null;
    }
    return Size(width.toDouble(), height.toDouble());
  }

  @override
  Future<void> applyLayout(WindowLayout layout) =>
      _channel.invokeMethod<void>('applyLayout', layout.toArgs());

  @override
  Future<void> startDrag() => _channel.invokeMethod<void>('startDrag');

  @override
  Future<void> press(WindowButton button) =>
      _channel.invokeMethod<void>('windowButton', {'button': button.name});

  @override
  Future<void> setTitle(String title) =>
      _channel.invokeMethod<void>('setTitle', {'title': title});
}
