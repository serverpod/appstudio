#include "app_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>

#include <algorithm>
#include <string>
#include <variant>

namespace {

constexpr char kChannelName[] = "dev.serverpod.appstudio/window";

// Posted to start a move once the method call has been answered: it is a
// modal loop that runs until the mouse is released.
constexpr UINT kStartMoveMessage = WM_APP + 0x60;

// Windows 11's rounded corners. Older Windows ignores the attribute.
constexpr DWORD kWindowCornerPreference = 33;  // DWMWA_WINDOW_CORNER_PREFERENCE
constexpr DWORD kCornerDefault = 0;            // DWMWCP_DEFAULT
constexpr DWORD kCornerDoNotRound = 1;         // DWMWCP_DONOTROUND

// Lets DWM blend the window per pixel by Flutter's alpha, so the margin around
// the floating panel and device shows the desktop. Blur-behind over an empty
// region blurs nothing; enabling it is what switches the blending on. Off restores the
// opaque window.
void SetSeeThrough(HWND window, bool enabled) {
  HRGN nothing = ::CreateRectRgn(0, 0, -1, -1);
  DWM_BLURBEHIND blur{};
  blur.dwFlags = DWM_BB_ENABLE | DWM_BB_BLURREGION;
  blur.fEnable = enabled;
  blur.hRgnBlur = nothing;
  ::DwmEnableBlurBehindWindow(window, &blur);
  ::DeleteObject(nothing);

  // The frame DWM draws — shadow, Windows 11's border and rounded corners —
  // would outline the whole transparent window. The panel and the device
  // draw their own.
  const DWMNCRENDERINGPOLICY policy = enabled ? DWMNCRP_DISABLED
                                              : DWMNCRP_USEWINDOWSTYLE;
  ::DwmSetWindowAttribute(window, DWMWA_NCRENDERING_POLICY, &policy,
                          sizeof(policy));
  ::DwmSetWindowAttribute(window, kWindowCornerPreference,
                          enabled ? &kCornerDoNotRound : &kCornerDefault,
                          sizeof(DWORD));
}

double ReadDouble(const flutter::EncodableMap& map, const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return 0;
  if (const auto* d = std::get_if<double>(&it->second)) return *d;
  if (const auto* i = std::get_if<int32_t>(&it->second)) return *i;
  if (const auto* l = std::get_if<int64_t>(&it->second)) {
    return static_cast<double>(*l);
  }
  return 0;
}

// The style bits that are the window's state rather than its appearance. The
// window is created hidden, so the style it starts with lacks WS_VISIBLE, and
// writing that style back would hide the window: it stops painting and taking
// input, while DWM goes on showing its last frame, so the app looks frozen.
constexpr LONG_PTR kStateStyles =
    WS_VISIBLE | WS_MINIMIZE | WS_MAXIMIZE | WS_DISABLED;

RECT WorkAreaOf(HWND window) {
  MONITORINFO info{sizeof(MONITORINFO)};
  ::GetMonitorInfo(::MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST),
                   &info);
  return info.rcWork;
}

bool ReadBool(const flutter::EncodableMap& map, const char* key,
              bool fallback) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return fallback;
  if (const auto* b = std::get_if<bool>(&it->second)) return *b;
  return fallback;
}

std::string ReadString(const flutter::EncodableMap& map, const char* key) {
  auto it = map.find(flutter::EncodableValue(key));
  if (it == map.end()) return std::string();
  if (const auto* s = std::get_if<std::string>(&it->second)) return *s;
  return std::string();
}

std::wstring Utf16FromUtf8(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  const int length = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                           static_cast<int>(utf8.size()),
                                           nullptr, 0);
  std::wstring utf16(length, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                        static_cast<int>(utf8.size()), utf16.data(), length);
  return utf16;
}

}  // namespace

AppWindow::AppWindow(flutter::BinaryMessenger* messenger, HWND window)
    : window_(window),
      normal_style_(::GetWindowLongPtr(window, GWL_STYLE) & ~kStateStyles) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    HandleCall(call, std::move(result));
  });
}

std::optional<AppWindow::Layout> AppWindow::ParseLayout(
    const flutter::EncodableValue* arguments) {
  const auto* map = std::get_if<flutter::EncodableMap>(arguments);
  if (map == nullptr) return std::nullopt;
  Layout layout;
  layout.floating = ReadBool(*map, "floating", false);
  layout.width = ReadDouble(*map, "width");
  layout.height = ReadDouble(*map, "height");
  layout.min_width = ReadDouble(*map, "minWidth");
  layout.min_height = ReadDouble(*map, "minHeight");
  layout.resizable = ReadBool(*map, "resizable", true) && !layout.floating;
  layout.frame_key = ReadString(*map, "frameKey");
  layout.anchor = ReadString(*map, "anchor");
  layout.margin = ReadDouble(*map, "margin");
  if (layout.width <= 0 || layout.height <= 0) return std::nullopt;
  return layout;
}

void AppWindow::HandleCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto& method = call.method_name();
  if (method == "applyLayout") {
    auto layout = ParseLayout(call.arguments());
    if (!layout) {
      result->Error("bad_arguments", "Incomplete window layout.");
      return;
    }
    ApplyLayout(*layout);
    result->Success();
  } else if (method == "visibleScreenSize") {
    const RECT work = WorkAreaOf(window_);
    const double dpi = DpiScale();
    flutter::EncodableMap size{
        {flutter::EncodableValue("width"),
         flutter::EncodableValue((work.right - work.left) / dpi)},
        {flutter::EncodableValue("height"),
         flutter::EncodableValue((work.bottom - work.top) / dpi)},
    };
    result->Success(flutter::EncodableValue(size));
  } else if (method == "startDrag") {
    result->Success();
    if (floating_) ::PostMessage(window_, kStartMoveMessage, 0, 0);
  } else if (method == "windowButton") {
    std::string button;
    if (const auto* map = std::get_if<flutter::EncodableMap>(call.arguments())) {
      button = ReadString(*map, "button");
    }
    result->Success();
    if (button == "close") {
      // The same close the caption's button sends, so it reaches Dart's exit
      // teardown (flutter_window.cpp, window_close.dart).
      ::PostMessage(window_, WM_CLOSE, 0, 0);
    } else if (button == "minimize") {
      ::ShowWindow(window_, SW_MINIMIZE);
    }
  } else if (method == "setTitle") {
    std::string title = "App Studio";
    if (const auto* map = std::get_if<flutter::EncodableMap>(call.arguments())) {
      const std::string given = ReadString(*map, "title");
      if (!given.empty()) title = given;
    }
    ::SetWindowTextW(window_, Utf16FromUtf8(title).c_str());
    result->Success();
  } else {
    result->NotImplemented();
  }
}

double AppWindow::DpiScale() const {
  return ::GetDpiForWindow(window_) / 96.0;
}

SIZE AppWindow::WindowSizeFor(double width, double height) const {
  const UINT dpi = ::GetDpiForWindow(window_);
  RECT rect = {0, 0, static_cast<LONG>(width * dpi / 96.0 + 0.5),
               static_cast<LONG>(height * dpi / 96.0 + 0.5)};
  if (!floating_) {
    const DWORD style = static_cast<DWORD>(::GetWindowLongPtr(window_, GWL_STYLE));
    const DWORD ex_style =
        static_cast<DWORD>(::GetWindowLongPtr(window_, GWL_EXSTYLE));
    ::AdjustWindowRectExForDpi(&rect, style, FALSE, ex_style, dpi);
  }
  return {rect.right - rect.left, rect.bottom - rect.top};
}

void AppWindow::SetStyle(LONG_PTR style) {
  const LONG_PTR state = ::GetWindowLongPtr(window_, GWL_STYLE) & kStateStyles;
  ::SetWindowLongPtr(window_, GWL_STYLE, (style & ~kStateStyles) | state);
}

void AppWindow::ApplyLayout(const Layout& layout) {
  const bool was_floating = floating_;
  // Leaving a resizable layout: remember where the user put it.
  if (!was_floating && resizable_ && !frame_key_.empty() &&
      (layout.floating || layout.frame_key != frame_key_)) {
    WINDOWPLACEMENT placement{sizeof(WINDOWPLACEMENT)};
    ::GetWindowPlacement(window_, &placement);
    saved_[frame_key_] = placement;
  }
  const bool same_layout = !layout.floating && !was_floating &&
                           !layout.frame_key.empty() &&
                           layout.frame_key == frame_key_;

  if (layout.floating) {
    if (!was_floating) {
      // A maximized window would keep its maximized size through the style
      // change.
      if (::IsZoomed(window_)) ::ShowWindow(window_, SW_RESTORE);
      LONG_PTR style = normal_style_;
      style &= ~(WS_CAPTION | WS_THICKFRAME | WS_MAXIMIZEBOX);
      style |= WS_POPUP | WS_MINIMIZEBOX | WS_SYSMENU;
      SetStyle(style);
      SetSeeThrough(window_, true);
    }
  } else {
    if (was_floating) SetSeeThrough(window_, false);
    LONG_PTR style = normal_style_;
    if (!layout.resizable) style &= ~(WS_THICKFRAME | WS_MAXIMIZEBOX);
    SetStyle(style);
  }
  floating_ = layout.floating;
  resizable_ = layout.resizable;
  frame_key_ = layout.floating ? std::string() : layout.frame_key;
  min_width_ = layout.resizable ? layout.min_width : layout.width;
  min_height_ = layout.resizable ? layout.min_height : layout.height;
  ::SetWindowPos(window_, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE |
                     SWP_FRAMECHANGED);

  if (!layout.floating && !same_layout) {
    auto saved = saved_.find(layout.frame_key);
    if (saved != saved_.end()) {
      ::SetWindowPlacement(window_, &saved->second);
      return;
    }
  }

  RECT frame;
  ::GetWindowRect(window_, &frame);
  SIZE size;
  if (same_layout) {
    // The same window with a new minimum (the logs opened beside a desktop
    // preview): keep the user's size, growing only to the minimum.
    const SIZE min = WindowSizeFor(layout.min_width, layout.min_height);
    size = {(std::max)(frame.right - frame.left, min.cx),
            (std::max)(frame.bottom - frame.top, min.cy)};
  } else {
    size = WindowSizeFor(layout.width, layout.height);
  }

  // LONG, as the rectangles it is clamped to are: std::min and std::max take
  // one type, and MSVC finds no overload for an int beside a LONG.
  LONG left;
  const int top = layout.anchor == "center"
                      ? (frame.top + frame.bottom) / 2 - size.cy / 2
                      : frame.top;
  if (same_layout || layout.anchor == "topLeft") {
    left = frame.left;
  } else if (layout.anchor == "topRight") {
    left = frame.right - size.cx;
  } else {
    left = (frame.left + frame.right) / 2 - size.cx / 2;
  }

  // On the visible screen; a floating window's transparent margin may go
  // past its edges, the shapes inside it may not.
  RECT area = WorkAreaOf(window_);
  if (layout.floating) {
    const int overhang = static_cast<int>(layout.margin * DpiScale());
    ::InflateRect(&area, overhang, overhang);
  }
  left = (std::max)(area.left, (std::min)(left, area.right - size.cx));
  int clamped_top =
      (std::max)(area.top, (std::min)(same_layout ? frame.top : top,
                                      area.bottom - size.cy));
  ::SetWindowPos(window_, nullptr, left, clamped_top, size.cx, size.cy,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

bool AppWindow::HandleMessage(UINT message, WPARAM wparam, LPARAM lparam,
                              LRESULT* result) {
  switch (message) {
    case WM_NCCALCSIZE:
      // Floating, the whole window is client area: no caption, no border.
      if (floating_ && wparam == TRUE) {
        *result = 0;
        return true;
      }
      return false;
    case WM_GETMINMAXINFO: {
      if (min_width_ <= 0 || min_height_ <= 0) return false;
      // Never more than the screen can show: on a smaller one the window
      // still fits, and the layout copes with what is left.
      const SIZE min = WindowSizeFor(min_width_, min_height_);
      const RECT work = WorkAreaOf(window_);
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize.x = (std::min)(min.cx, work.right - work.left);
      info->ptMinTrackSize.y = (std::min)(min.cy, work.bottom - work.top);
      *result = 0;
      return true;
    }
    case kStartMoveMessage:
      // As if the user had pressed on a caption: Windows runs the move.
      ::ReleaseCapture();
      ::SendMessage(window_, WM_NCLBUTTONDOWN, HTCAPTION, 0);
      *result = 0;
      return true;
  }
  return false;
}
