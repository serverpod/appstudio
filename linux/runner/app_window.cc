#include "app_window.h"

#include <cstring>

namespace {

constexpr char kChannelName[] = "dev.serverpod.appstudio/window";

struct WindowState {
  GtkWindow* window;
  FlMethodChannel* channel;
};

double read_double(FlValue* args, const char* key) {
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr) return 0;
  switch (fl_value_get_type(value)) {
    case FL_VALUE_TYPE_FLOAT:
      return fl_value_get_float(value);
    case FL_VALUE_TYPE_INT:
      return static_cast<double>(fl_value_get_int(value));
    default:
      return 0;
  }
}

bool read_bool(FlValue* args, const char* key, bool fallback) {
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_BOOL) {
    return fallback;
  }
  return fl_value_get_bool(value);
}

const gchar* read_string(FlValue* args, const char* key) {
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return nullptr;
  }
  return fl_value_get_string(value);
}

// The work area of the monitor the window is on, in logical pixels.
bool work_area(GtkWindow* window, GdkRectangle* area) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(window));
  GdkMonitor* monitor =
      gdk_window != nullptr
          ? gdk_display_get_monitor_at_window(display, gdk_window)
          : gdk_display_get_primary_monitor(display);
  if (monitor == nullptr) return false;
  gdk_monitor_get_workarea(monitor, area);
  return area->width > 0 && area->height > 0;
}

// Sizes the window. Its contents are what Dart asked for: GTK sizes a
// window by its contents, title bar aside.
void apply_layout(GtkWindow* window, FlValue* args) {
  const double width = read_double(args, "width");
  const double height = read_double(args, "height");
  if (width <= 0 || height <= 0) return;
  const bool resizable = read_bool(args, "resizable", true) &&
                         !read_bool(args, "floating", false);
  double min_width = read_double(args, "minWidth");
  double min_height = read_double(args, "minHeight");
  if (!resizable || min_width <= 0 || min_height <= 0) {
    min_width = width;
    min_height = height;
  }

  GdkGeometry geometry = {};
  geometry.min_width = static_cast<gint>(min_width);
  geometry.min_height = static_cast<gint>(min_height);
  gtk_window_set_geometry_hints(window, nullptr, &geometry, GDK_HINT_MIN_SIZE);
  gtk_window_set_resizable(window, resizable);
  gtk_window_resize(window, static_cast<gint>(width),
                    static_cast<gint>(height));
}

void set_title(GtkWindow* window, const gchar* title) {
  if (title == nullptr || *title == '\0') title = "App Studio";
  GtkWidget* titlebar = gtk_window_get_titlebar(window);
  if (titlebar != nullptr && GTK_IS_HEADER_BAR(titlebar)) {
    gtk_header_bar_set_title(GTK_HEADER_BAR(titlebar), title);
  }
  gtk_window_set_title(window, title);
}

void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                    gpointer user_data) {
  auto* state = static_cast<WindowState*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  const bool has_map =
      args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP;

  g_autoptr(FlMethodResponse) response = nullptr;
  if (strcmp(method, "applyLayout") == 0) {
    if (has_map) apply_layout(state->window, args);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (strcmp(method, "visibleScreenSize") == 0) {
    GdkRectangle area;
    if (work_area(state->window, &area)) {
      g_autoptr(FlValue) size = fl_value_new_map();
      fl_value_set_string_take(size, "width",
                               fl_value_new_float(area.width));
      fl_value_set_string_take(size, "height",
                               fl_value_new_float(area.height));
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(size));
    } else {
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
  } else if (strcmp(method, "windowButton") == 0) {
    const gchar* button = has_map ? read_string(args, "button") : nullptr;
    if (button != nullptr && strcmp(button, "close") == 0) {
      gtk_window_close(state->window);
    } else if (button != nullptr && strcmp(button, "minimize") == 0) {
      gtk_window_iconify(state->window);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (strcmp(method, "setTitle") == 0) {
    set_title(state->window, has_map ? read_string(args, "title") : nullptr);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (strcmp(method, "startDrag") == 0) {
    // Nothing to drag: the window has its own title bar here.
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

void state_free(gpointer data) {
  auto* state = static_cast<WindowState*>(data);
  g_clear_object(&state->channel);
  delete state;
}

}  // namespace

void app_window_register(FlView* view, GtkWindow* window) {
  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  auto* state = new WindowState{window, nullptr};
  state->channel =
      fl_method_channel_new(messenger, kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(state->channel, method_call_cb,
                                            state, nullptr);
  // Lives as long as the window.
  g_object_set_data_full(G_OBJECT(window), "appstudio-app-window", state,
                         state_free);
}
