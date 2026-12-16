#include "screens.h"

#include <gtk-layer-shell.h>

static GtkApplication* s_application = nullptr;
static FlEngine* s_engine = nullptr;
static GPtrArray* s_screens = nullptr;

static void screen_free(gpointer data) {
  Screen* screen = static_cast<Screen*>(data);
  gtk_widget_destroy(screen->window);
  g_object_unref(screen->window);
  g_object_unref(screen->monitor);
  g_free(screen->name);
  g_free(screen);
}

// Flutter follows the focus of the hidden window of the implicit view, which
// never changes, so report the focus of the wallpaper windows instead.
static void is_active_cb(GObject* window, GParamSpec* pspec,
                         gpointer user_data) {
  g_autoptr(FlStringCodec) codec = fl_string_codec_new();
  g_autoptr(FlBasicMessageChannel) channel = fl_basic_message_channel_new(
      fl_engine_get_binary_messenger(s_engine), "flutter/lifecycle",
      FL_MESSAGE_CODEC(codec));
  g_autoptr(FlValue) state = fl_value_new_string(
      gtk_window_is_active(GTK_WINDOW(window)) ? "AppLifecycleState.resumed"
                                               : "AppLifecycleState.inactive");
  fl_basic_message_channel_send(channel, state, nullptr, nullptr, nullptr);
}

static Screen* screen_new(GdkMonitor* monitor, const gchar* name) {
  GtkWidget* window = gtk_application_window_new(s_application);
  gtk_window_set_title(GTK_WINDOW(window), "flake_desktop_panel");

  // Fill the monitor below all windows, and leave the space of panels alone.
  gtk_layer_init_for_window(GTK_WINDOW(window));
  gtk_layer_set_layer(GTK_WINDOW(window), GTK_LAYER_SHELL_LAYER_BACKGROUND);
  gtk_layer_set_exclusive_zone(GTK_WINDOW(window), 0);
  for (int i = 0; i < GTK_LAYER_SHELL_EDGE_ENTRY_NUMBER; i++) {
    gtk_layer_set_anchor(GTK_WINDOW(window), (GtkLayerShellEdge)i, TRUE);
  }
  gtk_layer_set_monitor(GTK_WINDOW(window), monitor);

  // Take the keyboard focus when clicked, for the context menu
  gtk_layer_set_keyboard_mode(GTK_WINDOW(window),
                              GTK_LAYER_SHELL_KEYBOARD_MODE_ON_DEMAND);
  g_signal_connect(window, "notify::is-active", G_CALLBACK(is_active_cb),
                   nullptr);

  FlView* view = fl_view_new_for_engine(s_engine);
  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "#00000000");
  fl_view_set_background_color(view, &background_color);
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
  gtk_widget_show(GTK_WIDGET(view));
  gtk_widget_show(window);
  gtk_widget_grab_focus(GTK_WIDGET(view));

  Screen* screen = g_new0(Screen, 1);
  screen->monitor = GDK_MONITOR(g_object_ref(monitor));
  screen->name = g_strdup(name);
  screen->window = GTK_WIDGET(g_object_ref(window));
  screen->view = view;
  screen->view_id = fl_view_get_id(view);
  return screen;
}

// GTK 3 has no other API for the name of the connector. Returns nullptr while
// the compositor has not sent it yet; "monitors-changed" follows once it has.
static gchar* get_monitor_name(int index) {
  G_GNUC_BEGIN_IGNORE_DEPRECATIONS
  return gdk_screen_get_monitor_plug_name(gdk_screen_get_default(), index);
  G_GNUC_END_IGNORE_DEPRECATIONS
}

static gboolean is_connected(GdkMonitor* monitor) {
  GdkDisplay* display = gdk_display_get_default();
  for (int i = 0; i < gdk_display_get_n_monitors(display); i++) {
    if (gdk_display_get_monitor(display, i) == monitor) return TRUE;
  }
  return FALSE;
}

// Add and remove windows to match the monitors.
static void update_screens(void) {
  for (guint i = s_screens->len; i-- > 0;) {
    Screen* screen = static_cast<Screen*>(g_ptr_array_index(s_screens, i));
    if (!is_connected(screen->monitor)) {
      g_ptr_array_remove_index(s_screens, i);
    }
  }

  GdkDisplay* display = gdk_display_get_default();
  for (int i = 0; i < gdk_display_get_n_monitors(display); i++) {
    g_autofree gchar* name = get_monitor_name(i);
    if (name != nullptr && screens_find_by_name(name) == nullptr) {
      g_ptr_array_add(s_screens,
                      screen_new(gdk_display_get_monitor(display, i), name));
    }
  }
}

void screens_init(GtkApplication* application, FlEngine* engine) {
  s_application = application;
  s_engine = engine;
  s_screens = g_ptr_array_new_with_free_func(screen_free);

  // Monitors may all be gone for a while.
  g_application_hold(G_APPLICATION(application));

  g_signal_connect(gdk_screen_get_default(), "monitors-changed",
                   G_CALLBACK(update_screens), nullptr);
  update_screens();
}

const GPtrArray* screens_get(void) {
  return s_screens;
}

const Screen* screens_find_by_name(const gchar* name) {
  for (guint i = 0; i < s_screens->len; i++) {
    const Screen* screen =
        static_cast<const Screen*>(g_ptr_array_index(s_screens, i));
    if (g_strcmp0(screen->name, name) == 0) return screen;
  }
  return nullptr;
}

const Screen* screens_find_by_view(int64_t view_id) {
  for (guint i = 0; i < s_screens->len; i++) {
    const Screen* screen =
        static_cast<const Screen*>(g_ptr_array_index(s_screens, i));
    if (screen->view_id == view_id) return screen;
  }
  return nullptr;
}

int64_t screens_get_primary_view_id(void) {
  GdkDisplay* display = gdk_display_get_default();
  GdkMonitor* primary = gdk_display_get_primary_monitor(display);
  // Fall back to the first monitor if there is no primary one.
  if (primary == nullptr && gdk_display_get_n_monitors(display) > 0) {
    primary = gdk_display_get_monitor(display, 0);
  }
  if (primary == nullptr) return -1;

  for (guint i = 0; i < s_screens->len; i++) {
    const Screen* screen =
        static_cast<const Screen*>(g_ptr_array_index(s_screens, i));
    if (screen->monitor == primary) return screen->view_id;
  }
  return -1;
}
