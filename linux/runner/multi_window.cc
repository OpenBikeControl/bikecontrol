#include "multi_window.h"

#include <window_manager/window_manager_plugin.h>

#include <string>
#include <vector>

// Why secondary windows are hidden, never destroyed, and draw in software:
//
// Every Flutter engine on Linux opens the X11/Wayland display through EGL and
// calls eglTerminate on it when the engine goes away. EGL hands every engine
// in the process the same display, so shutting a secondary engine down
// terminates the main window's EGL as well, and the next frame ends the
// process with a GLX BadAccess. A second engine rendering with OpenGL beside
// the main one also fails to make its context current and draws nothing.
//
// So a secondary engine renders with the software renderer (the overlay is a
// small card), through Skia, and lives as long as the app: closing its window hides it, and
// opening it again shows the same window and hands the new launch arguments
// to its Dart (kReopenedMethod).

namespace {

constexpr char kChannelName[] = "com.coditas.multi_window_native/pluginChannel";

// The argument that tells a secondary window's Dart its id. window_manager
// has no getId on Linux, so the id travels with the launch arguments.
constexpr char kWindowIdArgument[] = "--overlay-window-id=";

// Sent to a hidden secondary window's engine when it's opened again, with the
// launch arguments createWindow got this time.
constexpr char kReopenedMethod[] = "multiWindow.reopened";

// One Flutter engine: the main window's (id 0) or a secondary window's.
struct Engine {
  int id;
  // Holds the engine's messenger; answers and broadcasts go through it.
  FlMethodChannel* channel;
  // The secondary window's toplevel, or nullptr for the main window.
  GtkWidget* window;
  // The route the secondary window was opened for (its first argument).
  std::string route;
};

std::vector<Engine*> g_engines;
int g_next_window_id = 1;
GtkWindow* g_main_window = nullptr;

void handle_method_call(FlMethodChannel* channel, FlMethodCall* method_call, gpointer user_data);

Engine* find_engine(int id) {
  for (Engine* engine : g_engines) {
    if (engine->id == id) return engine;
  }
  return nullptr;
}

Engine* find_secondary(const std::string& route) {
  for (Engine* engine : g_engines) {
    if (engine->window != nullptr && engine->route == route) return engine;
  }
  return nullptr;
}

FlMethodChannel* new_channel(FlView* view, int id) {
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(fl_view_get_engine(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(messenger, kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, handle_method_call, GINT_TO_POINTER(id), nullptr);
  return channel;
}

// Hands |method| to every engine, the sender's included, as the other
// platforms do. An engine with no listener for it answers with an error,
// which nobody waits for.
void broadcast(const gchar* method, FlValue* args) {
  for (Engine* engine : g_engines) {
    fl_method_channel_invoke_method(engine->channel, method, args, nullptr, nullptr, nullptr);
  }
}

// Hides secondary window |id| from the main loop, after the channel call that
// asked has been answered.
void close_window_soon(int id) {
  g_idle_add(
      [](gpointer data) -> gboolean {
        Engine* engine = find_engine(GPOINTER_TO_INT(data));
        if (engine != nullptr && engine->window != nullptr) gtk_widget_hide(engine->window);
        return G_SOURCE_REMOVE;
      },
      GINT_TO_POINTER(id));
}

void on_first_frame(GtkWidget* window) { gtk_widget_show(window); }

// Shows the hidden window again and passes its Dart this opening's arguments.
void reopen_window(Engine* engine, const std::vector<std::string>& args) {
  g_autoptr(FlValue) list = fl_value_new_list();
  for (const std::string& arg : args) fl_value_append_take(list, fl_value_new_string(arg.c_str()));
  fl_method_channel_invoke_method(engine->channel, kReopenedMethod, list, nullptr, nullptr, nullptr);
  gtk_widget_show(engine->window);
}

// Opens a secondary window running main() with |args| (the route name, the
// launch JSON and the theme from MultiWindowNative.createWindow), or shows the
// one opened for the same route before.
void create_window(const std::vector<std::string>& args) {
  const std::string route = args.empty() ? std::string() : args.front();
  if (Engine* existing = find_secondary(route)) {
    reopen_window(existing, args);
    return;
  }

  const int id = g_next_window_id++;

  std::vector<std::string> arguments = args;
  arguments.push_back(std::string(kWindowIdArgument) + std::to_string(id));
  std::vector<gchar*> argv;
  for (std::string& argument : arguments) argv.push_back(&argument[0]);
  argv.push_back(nullptr);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(project, argv.data());
  // The software renderer draws through Skia; Impeller text can't go there.
  fl_dart_project_set_enable_impeller(project, FALSE);

  // A plain toplevel, not part of the GtkApplication: the app still quits with
  // its main window, and a second launch brings the main window forward.
  // Borderless like the macOS panel; the overlay draws its own resize grip and
  // is moved by dragging it.
  GtkWidget* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_title(GTK_WINDOW(window), "BikeControl Overlay");
  gtk_window_set_icon_name(GTK_WINDOW(window), APPLICATION_ID);
  gtk_window_set_decorated(GTK_WINDOW(window), FALSE);
  gtk_window_set_skip_taskbar_hint(GTK_WINDOW(window), TRUE);
  gtk_window_set_skip_pager_hint(GTK_WINDOW(window), TRUE);
  gtk_window_set_keep_above(GTK_WINDOW(window), TRUE);
  // Clicks on the overlay don't take the keyboard away from the trainer app.
  gtk_window_set_accept_focus(GTK_WINDOW(window), FALSE);
  // The overlay fits the window to what it shows once it has drawn.
  gtk_window_set_default_size(GTK_WINDOW(window), 220, 100);

  // The engine reads the renderer from the environment when it's created
  // (see the top of this file).
  g_autofree gchar* renderer = g_strdup(g_getenv("FLUTTER_LINUX_RENDERER"));
  g_setenv("FLUTTER_LINUX_RENDERER", "software", TRUE);
  FlView* view = fl_view_new(project);
  if (renderer != nullptr) {
    g_setenv("FLUTTER_LINUX_RENDERER", renderer, TRUE);
  } else {
    g_unsetenv("FLUTTER_LINUX_RENDERER");
  }

  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  // Shown once Flutter has drawn, so the rider never sees an empty box.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(on_first_frame), window);
  gtk_widget_realize(GTK_WIDGET(view));

  // Only window_manager: the other plugins hold process-wide resources the
  // main engine already owns (Bluetooth, uinput, media keys), and the overlay
  // needs none of them.
  window_manager_plugin_register_with_registrar(
      fl_plugin_registry_get_registrar_for_plugin(FL_PLUGIN_REGISTRY(view), "WindowManagerPlugin"));

  g_engines.push_back(new Engine{id, new_channel(view, id), window, route});
}

std::vector<std::string> string_values(FlValue* map) {
  std::vector<std::string> values;
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) return values;
  for (size_t i = 0; i < fl_value_get_length(map); i++) {
    FlValue* value = fl_value_get_map_value(map, i);
    if (fl_value_get_type(value) == FL_VALUE_TYPE_STRING) values.push_back(fl_value_get_string(value));
  }
  return values;
}

void respond(FlMethodCall* method_call, FlValue* result) {
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond_success(method_call, result, &error)) {
    g_warning("multi_window: failed to respond to %s: %s", fl_method_call_get_name(method_call), error->message);
  }
}

void handle_method_call(FlMethodChannel* channel, FlMethodCall* method_call, gpointer user_data) {
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  if (g_strcmp0(method, "createWindow") == 0) {
    create_window(string_values(args));
  } else if (g_strcmp0(method, "closeWindow") == 0) {
    FlValue* is_main = nullptr;
    FlValue* window_id = nullptr;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      is_main = fl_value_lookup_string(args, "isMainWindow");
      window_id = fl_value_lookup_string(args, "windowId");
    }
    if (is_main != nullptr && fl_value_get_type(is_main) == FL_VALUE_TYPE_BOOL && fl_value_get_bool(is_main)) {
      if (g_main_window != nullptr) gtk_window_close(g_main_window);
    } else if (window_id != nullptr && fl_value_get_type(window_id) == FL_VALUE_TYPE_STRING) {
      close_window_soon(atoi(fl_value_get_string(window_id)));
    }
  } else if (g_strcmp0(method, "getMessengerCount") == 0) {
    g_autoptr(FlValue) count = fl_value_new_int(static_cast<int64_t>(g_engines.size()));
    respond(method_call, count);
    return;
  } else if (g_strcmp0(method, "setWindowId") == 0 || g_strcmp0(method, "notifyUiReady") == 0) {
    // Nothing to do: each window's id is known from when it was created.
  } else {
    broadcast(method, args);
  }
  g_autoptr(FlValue) ok = fl_value_new_bool(TRUE);
  respond(method_call, ok);
}

// The app quits with its main window; a secondary window must not stay on
// screen while it does.
void on_main_window_destroy(GtkWidget*, gpointer) {
  for (Engine* engine : g_engines) {
    if (engine->window != nullptr) gtk_widget_hide(engine->window);
  }
  g_main_window = nullptr;
}

}  // namespace

void multi_window_attach_main(FlView* view, GtkWindow* window) {
  g_main_window = window;
  g_engines.push_back(new Engine{0, new_channel(view, 0), nullptr, std::string()});
  g_signal_connect(window, "destroy", G_CALLBACK(on_main_window_destroy), nullptr);
}
