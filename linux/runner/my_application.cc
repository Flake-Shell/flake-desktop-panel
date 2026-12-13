#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <flutter_layer_shell/flutter_layer_shell_plugin.h>
#include <gtk-layer-shell.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include "dbus_service.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Parse --monitor N from dart entrypoint arguments
static int parse_monitor_arg(char** args) {
  if (args == nullptr) return 0;
  for (int i = 0; args[i] != nullptr; i++) {
    if (g_strcmp0(args[i], "--monitor") == 0 && args[i + 1] != nullptr) {
      return atoi(args[i + 1]);
    }
  }
  return 0;
}

// Assign the layer shell window to a specific monitor by index
static void assign_monitor(GtkWindow* window, int monitor_index) {
  GdkDisplay* display = gdk_display_get_default();
  if (display == nullptr) return;

  GdkMonitor* monitor = nullptr;

  int n_monitors = gdk_display_get_n_monitors(display);
  g_print("Available monitors: %d\n", n_monitors);

  for (int i = 0; i < n_monitors; i++) {
    GdkMonitor* m = gdk_display_get_monitor(display, i);
    const char* name = gdk_monitor_get_model(m);
    GdkRectangle geo;
    gdk_monitor_get_geometry(m, &geo);
    g_print("  Monitor %d: %s (%dx%d at %d,%d)%s\n",
            i, name ? name : "unknown",
            geo.width, geo.height, geo.x, geo.y,
            gdk_monitor_is_primary(m) ? " [primary]" : "");

    if (i == monitor_index) {
      monitor = m;
    }
  }

  if (monitor != nullptr) {
    gtk_layer_set_monitor(window, monitor);
    g_print("Assigned to monitor %d\n", monitor_index);
  } else {
    g_warning("Monitor %d not found, using default", monitor_index);
  }
}

// Method channel handler for monitor enumeration
static void monitor_method_call_cb(FlMethodChannel* channel,
                                    FlMethodCall* method_call,
                                    gpointer user_data) {
  g_autoptr(FlMethodResponse) response = nullptr;
  const gchar* method = fl_method_call_get_name(method_call);

  if (g_strcmp0(method, "getMonitors") == 0) {
    GdkDisplay* display = gdk_display_get_default();
    g_autoptr(FlValue) list = fl_value_new_list();

    if (display != nullptr) {
      int n_monitors = gdk_display_get_n_monitors(display);
      for (int i = 0; i < n_monitors; i++) {
        GdkMonitor* m = gdk_display_get_monitor(display, i);
        GdkRectangle geo;
        gdk_monitor_get_geometry(m, &geo);

        g_autoptr(FlValue) entry = fl_value_new_map();
        fl_value_set_string_take(entry, "index", fl_value_new_int(i));
        fl_value_set_string_take(entry, "name",
            fl_value_new_string(gdk_monitor_get_model(m) ?
                gdk_monitor_get_model(m) : "Unknown"));
        fl_value_set_string_take(entry, "x", fl_value_new_int(geo.x));
        fl_value_set_string_take(entry, "y", fl_value_new_int(geo.y));
        fl_value_set_string_take(entry, "width", fl_value_new_int(geo.width));
        fl_value_set_string_take(entry, "height", fl_value_new_int(geo.height));
        fl_value_set_string_take(entry, "isPrimary",
            fl_value_new_bool(gdk_monitor_is_primary(m)));
        fl_value_append(list, entry);
      }
    }

    response = FL_METHOD_RESPONSE(fl_method_success_response_new(list));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Initialize layer shell for wallpaper (BACKGROUND layer, no exclusive zone)
  gtk_layer_init_for_window(window);
  gtk_layer_set_layer(window, GTK_LAYER_SHELL_LAYER_BACKGROUND);
  gtk_layer_set_exclusive_zone(window, 0);  // No exclusive zone for wallpaper
  
  // Anchor to all edges to fill the screen
  for (int i = 0; i < GTK_LAYER_SHELL_EDGE_ENTRY_NUMBER; i++) {
    gtk_layer_set_anchor(window, (GtkLayerShellEdge)i, TRUE);
  }

  // Take the keyboard focus when clicked, for the context menu
  gtk_layer_set_keyboard_mode(window, GTK_LAYER_SHELL_KEYBOARD_MODE_ON_DEMAND);

  // Assign to specific monitor if requested
  int monitor_index = parse_monitor_arg(self->dart_entrypoint_arguments);
  assign_monitor(window, monitor_index);

  gtk_window_set_title(window, "flake_desktop_panel");
  gtk_window_set_default_size(window, 1280, 720);
  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#00000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  // Register monitor method channel using the view's engine messenger
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlMethodChannel) monitor_channel =
      fl_method_channel_new(messenger,
          "flake_desktop_panel/monitors", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(monitor_channel,
      monitor_method_call_cb, nullptr, nullptr);

  // Initialize DBus service for wallpaper management
  flake_dbus_init(messenger);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
