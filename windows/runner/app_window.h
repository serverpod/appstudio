#ifndef RUNNER_APP_WINDOW_H_
#define RUNNER_APP_WINDOW_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <map>
#include <memory>
#include <optional>
#include <string>

// dev.serverpod.appstudio/window on Windows: the shape of the main window,
// the counterpart of the window code in macos/Runner/MainFlutterWindow.swift.
// The Dart side is lib/platform/app_window.dart; the policy is in
// lib/preview/project_window_controller.dart.
//
// Two layouts. An ordinary window with its caption, of a size Dart names and
// optionally resizable; and a floating one — borderless and see-through, the
// size of the panel and the device Flutter draws in it, moved by dragging the
// panel's title row. Frames of resizable layouts are remembered by key for
// the run, so the desktop preview's window comes back where the user left it.
class AppWindow {
 public:
  AppWindow(flutter::BinaryMessenger* messenger, HWND window);

  // The window's messages this owns. Sets `result` and returns true when
  // handled.
  bool HandleMessage(UINT message, WPARAM wparam, LPARAM lparam,
                     LRESULT* result);

  bool is_floating() const { return floating_; }

 private:
  // Logical pixels, as Dart sends them.
  struct Layout {
    bool floating = false;
    double width = 0;
    double height = 0;
    double min_width = 0;
    double min_height = 0;
    bool resizable = true;
    std::string frame_key;
    std::string anchor;
    double margin = 0;
  };

  void HandleCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  static std::optional<Layout> ParseLayout(
      const flutter::EncodableValue* arguments);

  void ApplyLayout(const Layout& layout);
  double DpiScale() const;
  // The window size whose client area is |width| x |height| logical pixels
  // with the current style.
  SIZE WindowSizeFor(double width, double height) const;
  // Sets the window's style to |style|'s appearance, keeping its current
  // state: shown, minimized, maximized, disabled.
  void SetStyle(LONG_PTR style);

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  HWND window_;
  // The style the window was created with, appearance only: no state bits.
  LONG_PTR normal_style_;
  bool floating_ = false;
  bool resizable_ = true;
  std::string frame_key_;
  // The client area's minimum, logical pixels. Zero until Dart says.
  double min_width_ = 0;
  double min_height_ = 0;
  std::map<std::string, WINDOWPLACEMENT> saved_;
};

#endif  // RUNNER_APP_WINDOW_H_
