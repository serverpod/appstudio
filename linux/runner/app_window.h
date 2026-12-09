#ifndef RUNNER_APP_WINDOW_H_
#define RUNNER_APP_WINDOW_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// dev.serverpod.appstudio/window on Linux: the counterpart of the window code
// in macos/Runner/MainFlutterWindow.swift and windows/runner/app_window.cpp.
// The Dart side is lib/platform/app_window.dart.
//
// Linux has no floating window (`AppWindowChannel.supportsFloating`): the
// floating layout is drawn by Flutter inside an ordinary window, which this
// sizes. A tiling window manager may ignore the size, and the Dart side
// scales the layout down to whatever the window turns out to be.
void app_window_register(FlView* view, GtkWindow* window);

#endif  // RUNNER_APP_WINDOW_H_
