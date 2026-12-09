import 'dart:ui';

import 'package:appstudio/platform/app_window.dart';

/// Records what the project window asks of the native window, instead of
/// touching one.
class FakeAppWindow implements AppWindowPlatform {
  FakeAppWindow({this.supportsFloating = true, this.screen});

  @override
  final bool supportsFloating;

  /// What [visibleScreenSize] answers.
  Size? screen;

  final layouts = <WindowLayout>[];
  final titles = <String>[];
  final calls = <String>[];

  WindowLayout? get lastLayout => layouts.isEmpty ? null : layouts.last;

  @override
  Future<Size?> visibleScreenSize() async => screen;

  @override
  Future<void> applyLayout(WindowLayout layout) async => layouts.add(layout);

  @override
  Future<void> startDrag() async => calls.add('startDrag');

  @override
  Future<void> press(WindowButton button) async =>
      calls.add('press:${button.name}');

  @override
  Future<void> setTitle(String title) async => titles.add(title);
}
