#include "dbus_service.h"

#include "screens.h"

#include <gio/gio.h>
#include <glib.h>
#include <glib/gstdio.h>
#include <string.h>

#define BUS_NAME "cc.charofstring.flakeshell.panel"
#define OBJECT_PATH "/cc/charofstring/FlakeShell/Panel"
#define IFACE_NAME "cc.charofstring.flakeshell.Panel"

#define CONFIG_DIR_NAME "flake-desktop-panel"
#define MONITORS_DIR_NAME "monitors"
#define WALLPAPER_CONF "wallpaper.conf"

static guint s_registration_id = 0;
static GDBusNodeInfo* s_introspection_data = nullptr;
static FlMethodChannel* s_wallpaper_channel = nullptr;
static FlMethodChannel* s_terminal_channel = nullptr;
static FlMethodChannel* s_theme_channel = nullptr;
static GDBusConnection* s_connection = nullptr;

// Personalization manager client state.
#define PM_BUS_NAME "org.flake.PersonalizationManager"
#define PM_OBJECT_PATH "/org/flake/PersonalizationManager"
#define PM_IFACE_NAME "org.flake.PersonalizationManager"

static gchar* s_current_seed = nullptr;
static gchar* s_current_variant = nullptr;

// Defined in the personalization manager client section below.
static void request_seed_recalculation(const gchar* path);

// The main thread also draws the frames of Flutter, so nothing in here may block
// it: files are copied in this pool, and the file chooser is another process.
// One thread, so that the last of several requests wins.
static GThreadPool* s_copy_pool = nullptr;

static const gchar introspection_xml[] =
    "<node>"
    "  <interface name='" IFACE_NAME "'>"
    "    <method name='SetWallpaper'>"
    "      <arg type='s' name='path' direction='in'/>"
    "    </method>"
    "    <method name='GetWallpaper'>"
    "      <arg type='s' name='path' direction='out'/>"
    "    </method>"
    "    <method name='SetMonitorWallpaper'>"
    "      <arg type='s' name='monitor' direction='in'/>"
    "      <arg type='s' name='path' direction='in'/>"
    "    </method>"
    "    <method name='GetMonitorWallpaper'>"
    "      <arg type='s' name='monitor' direction='in'/>"
    "      <arg type='s' name='path' direction='out'/>"
    "    </method>"
    "    <method name='ListMonitors'>"
    "      <arg type='as' name='monitors' direction='out'/>"
    "    </method>"
    "  </interface>"
    "</node>";

// Resolve the config directory: ~/.local/config/flake-desktop-panel/ for the
// default wallpaper, and monitors/<name>/ in there for the one of a monitor. Both
// hold a copy of the image, and its path in wallpaper.conf.
static gchar* get_config_dir(const gchar* monitor) {
  g_autofree gchar* dir = g_build_filename(g_get_home_dir(), ".local", "config",
                                           CONFIG_DIR_NAME, nullptr);
  if (monitor == nullptr) return g_steal_pointer(&dir);
  return g_build_filename(dir, MONITORS_DIR_NAME, monitor, nullptr);
}

static gchar* get_config_file(const gchar* monitor) {
  g_autofree gchar* dir = get_config_dir(monitor);
  return g_build_filename(dir, WALLPAPER_CONF, nullptr);
}

static gchar* read_wallpaper_conf(const gchar* monitor) {
  g_autofree gchar* conf_path = get_config_file(monitor);
  g_autofree gchar* contents = nullptr;
  if (!g_file_get_contents(conf_path, &contents, nullptr, nullptr)) {
    return nullptr;
  }
  g_strstrip(contents);
  return contents[0] == '\0' ? nullptr : g_steal_pointer(&contents);
}

// The wallpaper that the monitor shows: its own one, or else the default one.
static gchar* get_monitor_wallpaper(const gchar* monitor) {
  gchar* path = read_wallpaper_conf(monitor);
  return path != nullptr ? path : read_wallpaper_conf(nullptr);
}

static gboolean write_wallpaper_conf(const gchar* monitor, const gchar* path) {
  g_autofree gchar* conf_path = get_config_file(monitor);
  return g_file_set_contents(conf_path, path, -1, nullptr);
}

// Let the monitor show the default wallpaper again.
static void remove_wallpaper_conf(const gchar* monitor) {
  g_autofree gchar* conf_path = get_config_file(monitor);
  g_unlink(conf_path);
}

static void remove_all_monitor_wallpaper_confs(void) {
  g_autofree gchar* base = get_config_dir(nullptr);
  g_autofree gchar* monitors = g_build_filename(base, MONITORS_DIR_NAME, nullptr);
  g_autoptr(GDir) dir = g_dir_open(monitors, 0, nullptr);
  if (dir == nullptr) return;
  while (const gchar* monitor = g_dir_read_name(dir)) {
    remove_wallpaper_conf(monitor);
  }
}

static gchar* expand_path(const gchar* raw) {
  if (raw == nullptr || raw[0] == '\0') return nullptr;

  gchar* expanded = nullptr;
  if (raw[0] == '~' && (raw[1] == '/' || raw[1] == '\0')) {
    expanded = g_build_filename(g_get_home_dir(), raw + 1, nullptr);
  } else if (g_path_is_absolute(raw)) {
    expanded = g_strdup(raw);
  } else {
    gchar* cwd = g_get_current_dir();
    expanded = g_build_filename(cwd, raw, nullptr);
    g_free(cwd);
  }

  gchar* canonical = realpath(expanded, nullptr);
  g_free(expanded);
  return canonical ? canonical : g_strdup(raw);
}

static gchar* copy_wallpaper_to_config(const gchar* monitor,
                                       const gchar* source_path) {
  gchar* abs_source = expand_path(source_path);
  if (abs_source == nullptr || !g_file_test(abs_source, G_FILE_TEST_EXISTS)) {
    g_free(abs_source);
    return nullptr;
  }

  g_autofree gchar* dir = get_config_dir(monitor);
  g_mkdir_with_parents(dir, 0755);
  gchar* basename = g_path_get_basename(abs_source);
  gchar* dest = g_build_filename(dir, basename, nullptr);
  g_free(basename);

  if (g_strcmp0(abs_source, dest) != 0) {
    GFile* src_file = g_file_new_for_path(abs_source);
    GFile* dst_file = g_file_new_for_path(dest);
    gboolean ok = g_file_copy(src_file, dst_file,
                              G_FILE_COPY_OVERWRITE, nullptr, nullptr,
                              nullptr, nullptr);
    g_object_unref(src_file);
    g_object_unref(dst_file);
    if (!ok) {
      g_free(dest);
      g_free(abs_source);
      return nullptr;
    }
  }

  g_free(abs_source);
  return dest;
}

// Notify Dart that the wallpaper of the screen has changed via method channel.
static void notify_dart_wallpaper_changed(const Screen* screen) {
  g_autofree gchar* path = get_monitor_wallpaper(screen->name);
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(args, "viewId", fl_value_new_int(screen->view_id));
  fl_value_set_string_take(
      args, "path", path ? fl_value_new_string(path) : fl_value_new_null());
  fl_method_channel_invoke_method(s_wallpaper_channel, "onWallpaperChanged",
                                  args, nullptr, nullptr, nullptr);
}

typedef enum {
  // Every monitor: set the default wallpaper and forget those of the monitors.
  WALLPAPER_SCOPE_ALL,
  // One of several monitors: set the wallpaper of that monitor.
  WALLPAPER_SCOPE_MONITOR,
  // The only monitor: set the default wallpaper, for the monitors that may be
  // connected later, but leave those that have their own one alone.
  WALLPAPER_SCOPE_ONLY_MONITOR,
} WallpaperScope;

typedef struct {
  WallpaperScope scope;
  gchar* monitor;  // nullptr for WALLPAPER_SCOPE_ALL.
  gchar* path;
} WallpaperRequest;

static void wallpaper_request_free(gpointer data) {
  WallpaperRequest* request = static_cast<WallpaperRequest*>(data);
  g_free(request->monitor);
  g_free(request->path);
  g_free(request);
}

// Runs in s_copy_pool.
static void set_wallpaper_thread(gpointer data, gpointer user_data) {
  g_autoptr(GTask) task = G_TASK(data);
  const WallpaperRequest* request =
      static_cast<const WallpaperRequest*>(g_task_get_task_data(task));
  const gchar* target = request->scope == WALLPAPER_SCOPE_MONITOR
                            ? request->monitor
                            : nullptr;

  g_autofree gchar* copied = copy_wallpaper_to_config(target, request->path);
  if (copied == nullptr) {
    g_task_return_new_error(task, G_DBUS_ERROR, G_DBUS_ERROR_FAILED,
                            "Failed to copy wallpaper: %s", request->path);
    return;
  }
  if (!write_wallpaper_conf(target, copied)) {
    g_task_return_new_error(task, G_DBUS_ERROR, G_DBUS_ERROR_FAILED,
                            "Failed to write wallpaper config");
    return;
  }

  if (request->scope == WALLPAPER_SCOPE_ALL) {
    remove_all_monitor_wallpaper_confs();
  } else if (request->scope == WALLPAPER_SCOPE_ONLY_MONITOR) {
    remove_wallpaper_conf(request->monitor);
  }

  // Request personalization manager to recompute seed from the new wallpaper.
  request_seed_recalculation(copied);

  g_task_return_boolean(task, TRUE);
}

// Make a copy of the image the wallpaper of the monitor, or of all if that is
// nullptr. The callback must call set_wallpaper_finish().
static void set_wallpaper_async(const gchar* monitor, const gchar* path,
                                GAsyncReadyCallback callback,
                                gpointer user_data) {
  WallpaperRequest* request = g_new0(WallpaperRequest, 1);
  if (monitor == nullptr) {
    request->scope = WALLPAPER_SCOPE_ALL;
  } else if (screens_get()->len > 1) {
    request->scope = WALLPAPER_SCOPE_MONITOR;
  } else {
    request->scope = WALLPAPER_SCOPE_ONLY_MONITOR;
  }
  request->monitor = g_strdup(monitor);
  request->path = g_strdup(path);

  GTask* task = g_task_new(nullptr, nullptr, callback, user_data);
  g_task_set_task_data(task, request, wallpaper_request_free);
  g_thread_pool_push(s_copy_pool, task, nullptr);
}

static gboolean set_wallpaper_finish(GAsyncResult* result, GError** error) {
  if (!g_task_propagate_boolean(G_TASK(result), error)) return FALSE;

  // Notify Dart immediately — no polling needed
  const WallpaperRequest* request =
      static_cast<const WallpaperRequest*>(g_task_get_task_data(G_TASK(result)));
  const GPtrArray* screens = screens_get();
  for (guint i = 0; i < screens->len; i++) {
    const Screen* screen =
        static_cast<const Screen*>(g_ptr_array_index(screens, i));
    if (request->scope != WALLPAPER_SCOPE_MONITOR ||
        g_strcmp0(screen->name, request->monitor) == 0) {
      notify_dart_wallpaper_changed(screen);
    }
  }
  return TRUE;
}

#define PORTAL_BUS_NAME "org.freedesktop.portal.Desktop"
#define PORTAL_PATH "/org/freedesktop/portal/desktop"
#define PORTAL_REQUEST_IFACE "org.freedesktop.portal.Request"

// The open file chooser, if any.
static FlMethodCall* s_chooser_call = nullptr;
static gchar* s_chooser_monitor = nullptr;
static gchar* s_chooser_handle = nullptr;
static guint s_chooser_subscription = 0;

static void respond(FlMethodCall* method_call, const GError* error) {
  if (error != nullptr) {
    fl_method_call_respond_error(method_call, "wallpaper", error->message,
                                 nullptr, nullptr);
  } else {
    fl_method_call_respond_success(method_call, nullptr, nullptr);
  }
}

// Forget the open file chooser. Returns the call that opened it.
static FlMethodCall* take_chooser_call(void) {
  g_dbus_connection_signal_unsubscribe(s_connection, s_chooser_subscription);
  s_chooser_subscription = 0;
  g_clear_pointer(&s_chooser_monitor, g_free);
  g_clear_pointer(&s_chooser_handle, g_free);
  return g_steal_pointer(&s_chooser_call);
}

static void chosen_wallpaper_set_cb(GObject* source, GAsyncResult* result,
                                    gpointer user_data) {
  g_autoptr(FlMethodCall) method_call = FL_METHOD_CALL(user_data);
  g_autoptr(GError) error = nullptr;
  set_wallpaper_finish(result, &error);
  respond(method_call, error);
}

static void chooser_response_cb(GDBusConnection* connection,
                                const gchar* sender, const gchar* object_path,
                                const gchar* interface_name,
                                const gchar* signal_name, GVariant* parameters,
                                gpointer user_data) {
  g_autofree gchar* monitor = g_steal_pointer(&s_chooser_monitor);
  g_autoptr(FlMethodCall) method_call = take_chooser_call();

  guint32 response = 0;
  g_autoptr(GVariant) results = nullptr;
  g_variant_get(parameters, "(u@a{sv})", &response, &results);

  g_autofree const gchar** uris = nullptr;
  if (response != 0 || !g_variant_lookup(results, "uris", "^a&s", &uris) ||
      uris[0] == nullptr) {
    respond(method_call, nullptr);  // Cancelled.
    return;
  }

  g_autoptr(GError) error = nullptr;
  g_autofree gchar* path = g_filename_from_uri(uris[0], nullptr, &error);
  if (path == nullptr) {
    respond(method_call, error);
    return;
  }
  set_wallpaper_async(monitor, path, chosen_wallpaper_set_cb,
                      g_steal_pointer(&method_call));
}

static void chooser_opened_cb(GObject* source, GAsyncResult* result,
                              gpointer user_data) {
  g_autofree gchar* handle = static_cast<gchar*>(user_data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(source), result, &error);
  if (error != nullptr && g_strcmp0(handle, s_chooser_handle) == 0) {
    g_autoptr(FlMethodCall) method_call = take_chooser_call();
    respond(method_call, error);
  }
}

// Let the user choose the wallpaper of a screen. Responds to the call once that is done.
static void pick_wallpaper(FlMethodCall* method_call) {
  if (s_connection == nullptr) {
    g_autoptr(GError) error = g_error_new_literal(
        G_IO_ERROR, G_IO_ERROR_NOT_CONNECTED, "No session bus");
    respond(method_call, error);
    return;
  }

  // Replace a chooser that is still open: it may be hidden behind other
  // windows, or its portal may be gone.
  if (s_chooser_call != nullptr) {
    g_dbus_connection_call(s_connection, PORTAL_BUS_NAME, s_chooser_handle,
                           PORTAL_REQUEST_IFACE, "Close", nullptr, nullptr,
                           G_DBUS_CALL_FLAGS_NO_AUTO_START, -1, nullptr,
                           nullptr, nullptr);
    g_autoptr(FlMethodCall) previous_call = take_chooser_call();
    respond(previous_call, nullptr);
  }

  FlValue* args = fl_method_call_get_args(method_call);
  const Screen* screen = screens_find_by_view(
      fl_value_get_int(fl_value_lookup_string(args, "viewId")));
  if (screen == nullptr) {  // Just disconnected.
    respond(method_call, nullptr);
    return;
  }
  const gchar* title =
      fl_value_get_string(fl_value_lookup_string(args, "title"));
  const gchar* filter_name =
      fl_value_get_string(fl_value_lookup_string(args, "filterName"));

  // The portal derives the path of the request from the sender and the token.
  // Subscribing before the call makes sure that no response is missed.
  static guint serial = 0;
  g_autofree gchar* token = g_strdup_printf("wallpaper%u", ++serial);
  g_autofree gchar* sender =
      g_strdup(g_dbus_connection_get_unique_name(s_connection) + 1);
  g_strdelimit(sender, ".", '_');
  s_chooser_handle =
      g_strdup_printf(PORTAL_PATH "/request/%s/%s", sender, token);
  s_chooser_call = FL_METHOD_CALL(g_object_ref(method_call));
  s_chooser_monitor = g_strdup(screen->name);
  s_chooser_subscription = g_dbus_connection_signal_subscribe(
      s_connection, PORTAL_BUS_NAME, PORTAL_REQUEST_IFACE, "Response",
      s_chooser_handle, nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
      chooser_response_cb, nullptr, nullptr);

  // The formats that Flutter decodes.
  GVariantBuilder types;
  g_variant_builder_init(&types, G_VARIANT_TYPE("a(us)"));
  const gchar* const mime_types[] = {"image/jpeg", "image/png", "image/webp",
                                     "image/gif", "image/bmp"};
  for (const gchar* type : mime_types) {
    g_variant_builder_add(&types, "(us)", 1, type);  // 1: a MIME type.
  }
  GVariantBuilder filters;
  g_variant_builder_init(&filters, G_VARIANT_TYPE("a(sa(us))"));
  g_variant_builder_add(&filters, "(sa(us))", filter_name, &types);

  GVariantBuilder options;
  g_variant_builder_init(&options, G_VARIANT_TYPE_VARDICT);
  g_variant_builder_add(&options, "{sv}", "handle_token",
                        g_variant_new_string(token));
  g_variant_builder_add(&options, "{sv}", "filters",
                        g_variant_builder_end(&filters));
  const gchar* pictures = g_get_user_special_dir(G_USER_DIRECTORY_PICTURES);
  if (pictures != nullptr) {
    g_variant_builder_add(&options, "{sv}", "current_folder",
                          g_variant_new_bytestring(pictures));
  }

  // No parent window: the desktop is a layer surface.
  g_dbus_connection_call(
      s_connection, PORTAL_BUS_NAME, PORTAL_PATH,
      "org.freedesktop.portal.FileChooser", "OpenFile",
      g_variant_new("(ssa{sv})", "", title, &options), G_VARIANT_TYPE("(o)"),
      G_DBUS_CALL_FLAGS_NONE, -1, nullptr, chooser_opened_cb,
      g_strdup(s_chooser_handle));
}

static void wallpaper_method_call_cb(FlMethodChannel* channel,
                                     FlMethodCall* method_call,
                                     gpointer user_data) {
  const gchar* name = fl_method_call_get_name(method_call);
  if (g_strcmp0(name, "pickWallpaper") == 0) {
    pick_wallpaper(method_call);
  } else if (g_strcmp0(name, "getWallpaper") == 0) {
    const Screen* screen = screens_find_by_view(
        fl_value_get_int(fl_method_call_get_args(method_call)));
    g_autofree gchar* path =
        screen != nullptr ? get_monitor_wallpaper(screen->name) : nullptr;
    g_autoptr(FlValue) result =
        path != nullptr ? fl_value_new_string(path) : fl_value_new_null();
    fl_method_call_respond_success(method_call, result, nullptr);
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
  }
}

static void terminal_method_call_cb(FlMethodChannel* channel,
                                    FlMethodCall* method_call,
                                    gpointer user_data) {
  const gchar* name = fl_method_call_get_name(method_call);
  if (g_strcmp0(name, "openTerminal") == 0) {
    const gchar* directory = nullptr;
    FlValue* args = fl_method_call_get_args(method_call);
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* dir_value = fl_value_lookup_string(args, "directory");
      if (dir_value != nullptr &&
          fl_value_get_type(dir_value) == FL_VALUE_TYPE_STRING) {
        directory = fl_value_get_string(dir_value);
      }
    }
    if (directory == nullptr ||
        !g_file_test(directory, G_FILE_TEST_IS_DIR)) {
      // Get the localized desktop directory (e.g., ~/Desktop or ~/桌面)
      directory = g_get_user_special_dir(G_USER_DIRECTORY_DESKTOP);
      if (directory == nullptr) {
        directory = g_get_home_dir();
      }
    }
    const gchar* const terminals[] = {
        "x-terminal-emulator", "deepin-terminal", "gnome-terminal",
        "konsole", "xfce4-terminal", "alacritty", "kitty", "foot",
        "xterm", nullptr};
    gboolean ok = FALSE;
    g_autoptr(GError) error = nullptr;
    for (const gchar* const* terminal = terminals; *terminal != nullptr;
         terminal++) {
      gchar* argv[] = {(gchar*)*terminal, nullptr};
      g_clear_error(&error);
      ok = g_spawn_async(directory, argv, nullptr, G_SPAWN_SEARCH_PATH,
                         nullptr, nullptr, nullptr, &error);
      if (ok) break;
    }
    if (ok) {
      fl_method_call_respond_success(method_call, nullptr, nullptr);
    } else {
      fl_method_call_respond_error(
          method_call, "terminal",
          error != nullptr ? error->message : "No terminal emulator found",
          nullptr, nullptr);
    }
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
  }
}

// --- Personalization manager client ---

// Notify Dart of the current seed and variant via the theme channel.
static void notify_dart_theme_changed(void) {
  if (s_theme_channel == nullptr) return;
  g_autoptr(FlValue) args = fl_value_new_map();
  fl_value_set_string_take(
      args, "seedColor",
      s_current_seed ? fl_value_new_string(s_current_seed) : fl_value_new_null());
  fl_value_set_string_take(
      args, "variant",
      s_current_variant ? fl_value_new_string(s_current_variant)
                        : fl_value_new_null());
  fl_method_channel_invoke_method(s_theme_channel, "onThemeChanged", args,
                                  nullptr, nullptr, nullptr);
}

// Handle SeedChanged(s) and VariantChanged(s) signals from personalization
// manager. Update the cache and notify Dart.
static void personalization_signal_cb(GDBusConnection* connection,
                                      const gchar* sender,
                                      const gchar* object_path,
                                      const gchar* interface_name,
                                      const gchar* signal_name,
                                      GVariant* parameters,
                                      gpointer user_data) {
  const gchar* value = nullptr;
  g_variant_get(parameters, "(&s)", &value);

  bool updated = false;
  if (g_strcmp0(signal_name, "SeedChanged") == 0) {
    if (g_strcmp0(s_current_seed, value) != 0) {
      g_free(s_current_seed);
      s_current_seed = g_strdup(value);
      updated = true;
    }
  } else if (g_strcmp0(signal_name, "VariantChanged") == 0) {
    if (g_strcmp0(s_current_variant, value) != 0) {
      g_free(s_current_variant);
      s_current_variant = g_strdup(value);
      updated = true;
    }
  }
  if (updated) notify_dart_theme_changed();
}

// Handle PropertiesChanged for SeedColor and Variant. The service emits this
// on startup as well as on changes, so a service that starts after the panel
// still delivers its values.
static void personalization_properties_changed_cb(
    GDBusConnection* connection,
    const gchar* sender,
    const gchar* object_path,
    const gchar* interface_name,
    const gchar* signal_name,
    GVariant* parameters,
    gpointer user_data) {
  const gchar* changed_interface = nullptr;
  g_autoptr(GVariant) changed = nullptr;
  g_autoptr(GVariant) invalidated = nullptr;
  g_variant_get(parameters, "(&s@a{sv}@as)", &changed_interface, &changed,
                &invalidated);
  if (g_strcmp0(changed_interface, PM_IFACE_NAME) != 0) return;

  bool updated = false;
  g_autofree gchar* seed = nullptr;
  if (g_variant_lookup(changed, "SeedColor", "s", &seed) &&
      g_strcmp0(s_current_seed, seed) != 0) {
    g_free(s_current_seed);
    s_current_seed = g_steal_pointer(&seed);
    updated = true;
  }
  g_autofree gchar* variant = nullptr;
  if (g_variant_lookup(changed, "Variant", "s", &variant) &&
      g_strcmp0(s_current_variant, variant) != 0) {
    g_free(s_current_variant);
    s_current_variant = g_steal_pointer(&variant);
    updated = true;
  }
  if (updated) notify_dart_theme_changed();
}

// Async callback for the initial GetSeedColor call.
static void initial_seed_fetched(GObject* source, GAsyncResult* result,
                                 gpointer user_data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(source), result, &error);
  if (error != nullptr) {
    // Service not running or call failed — silently ignore.
    return;
  }
  const gchar* seed = nullptr;
  g_variant_get(reply, "(&s)", &seed);
  g_free(s_current_seed);
  s_current_seed = g_strdup(seed);
  notify_dart_theme_changed();
}

// Async callback for the initial GetVariant call.
static void initial_variant_fetched(GObject* source, GAsyncResult* result,
                                    gpointer user_data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(source), result, &error);
  if (error != nullptr) return;
  const gchar* variant = nullptr;
  g_variant_get(reply, "(&s)", &variant);
  g_free(s_current_variant);
  s_current_variant = g_strdup(variant);
  notify_dart_theme_changed();
}

// Subscribe to the personalization manager's signals, then fetch the initial
// seed color and variant asynchronously. No blocking: if the service is not
// installed, the async calls fail silently and the defaults stay.
static void flake_dbus_subscribe_personalization(void) {
  if (s_connection == nullptr) return;

  g_dbus_connection_signal_subscribe(
      s_connection, PM_BUS_NAME, PM_IFACE_NAME, "SeedChanged",
      PM_OBJECT_PATH, nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
      personalization_signal_cb, nullptr, nullptr);

  g_dbus_connection_signal_subscribe(
      s_connection, PM_BUS_NAME, PM_IFACE_NAME, "VariantChanged",
      PM_OBJECT_PATH, nullptr, G_DBUS_SIGNAL_FLAGS_NONE,
      personalization_signal_cb, nullptr, nullptr);

  g_dbus_connection_signal_subscribe(
      s_connection, PM_BUS_NAME, "org.freedesktop.DBus.Properties",
      "PropertiesChanged", PM_OBJECT_PATH, PM_IFACE_NAME,
      G_DBUS_SIGNAL_FLAGS_NONE, personalization_properties_changed_cb,
      nullptr, nullptr);

  // The service is D-Bus activatable, so let the bus start it if needed. If it
  // is not installed the calls fail asynchronously; the panel never waits.
  g_dbus_connection_call(s_connection, PM_BUS_NAME, PM_OBJECT_PATH,
                         PM_IFACE_NAME, "GetSeedColor", nullptr,
                         G_VARIANT_TYPE("(s)"), G_DBUS_CALL_FLAGS_NONE, -1,
                         nullptr, initial_seed_fetched, nullptr);

  g_dbus_connection_call(s_connection, PM_BUS_NAME, PM_OBJECT_PATH,
                         PM_IFACE_NAME, "GetVariant", nullptr,
                         G_VARIANT_TYPE("(s)"), G_DBUS_CALL_FLAGS_NONE, -1,
                         nullptr, initial_variant_fetched, nullptr);
}

// Ask personalization manager to recompute the seed from a wallpaper image.
// Fire-and-forget: the result arrives via SeedChanged signal.
static void request_seed_recalculation(const gchar* path) {
  if (s_connection == nullptr || path == nullptr) return;
  g_dbus_connection_call(
      s_connection, PM_BUS_NAME, PM_OBJECT_PATH, PM_IFACE_NAME,
      "SetWallpaper", g_variant_new("(s)", path), nullptr,
      G_DBUS_CALL_FLAGS_NONE, -1, nullptr, nullptr, nullptr);
}

// Handle Dart's getTheme method call.
static void theme_method_call_cb(FlMethodChannel* channel,
                                 FlMethodCall* method_call,
                                 gpointer user_data) {
  const gchar* name = fl_method_call_get_name(method_call);
  if (g_strcmp0(name, "getTheme") == 0) {
    g_autoptr(FlValue) result = fl_value_new_map();
    fl_value_set_string_take(
        result, "seedColor",
        s_current_seed ? fl_value_new_string(s_current_seed)
                       : fl_value_new_null());
    fl_value_set_string_take(
        result, "variant",
        s_current_variant ? fl_value_new_string(s_current_variant)
                          : fl_value_new_null());
    fl_method_call_respond_success(method_call, result, nullptr);
  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
  }
}

static void set_wallpaper_cb(GObject* source, GAsyncResult* result,
                             gpointer user_data) {
  GDBusMethodInvocation* invocation = G_DBUS_METHOD_INVOCATION(user_data);
  g_autoptr(GError) error = nullptr;
  if (set_wallpaper_finish(result, &error)) {
    g_dbus_method_invocation_return_value(invocation, nullptr);
  } else {
    g_dbus_method_invocation_return_gerror(invocation, error);
  }
}

static void handle_method_call(GDBusConnection* connection,
                               const gchar* sender,
                               const gchar* object_path,
                               const gchar* interface_name,
                               const gchar* method_name,
                               GVariant* parameters,
                               GDBusMethodInvocation* invocation,
                               gpointer user_data) {
  if (g_strcmp0(method_name, "SetWallpaper") == 0) {
    const gchar* path = nullptr;
    g_variant_get(parameters, "(&s)", &path);
    set_wallpaper_async(nullptr, path, set_wallpaper_cb, invocation);

  } else if (g_strcmp0(method_name, "GetWallpaper") == 0) {
    g_autofree gchar* path = read_wallpaper_conf(nullptr);
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(s)", path ? path : ""));

  } else if (g_strcmp0(method_name, "ListMonitors") == 0) {
    GVariantBuilder names;
    g_variant_builder_init(&names, G_VARIANT_TYPE_STRING_ARRAY);
    const GPtrArray* screens = screens_get();
    for (guint i = 0; i < screens->len; i++) {
      const Screen* screen =
          static_cast<const Screen*>(g_ptr_array_index(screens, i));
      g_variant_builder_add(&names, "s", screen->name);
    }
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(as)", &names));

  } else {
    // SetMonitorWallpaper and GetMonitorWallpaper.
    const gchar* monitor = nullptr;
    g_variant_get_child(parameters, 0, "&s", &monitor);
    if (screens_find_by_name(monitor) == nullptr) {
      g_dbus_method_invocation_return_error(invocation, G_DBUS_ERROR,
                                            G_DBUS_ERROR_INVALID_ARGS,
                                            "No such monitor: %s", monitor);
    } else if (g_strcmp0(method_name, "SetMonitorWallpaper") == 0) {
      const gchar* path = nullptr;
      g_variant_get_child(parameters, 1, "&s", &path);
      set_wallpaper_async(monitor, path, set_wallpaper_cb, invocation);
    } else {
      g_autofree gchar* path = get_monitor_wallpaper(monitor);
      g_dbus_method_invocation_return_value(
          invocation, g_variant_new("(s)", path ? path : ""));
    }
  }
}

static void on_bus_acquired(GDBusConnection* connection,
                            const gchar* name,
                            gpointer user_data) {
  static const GDBusInterfaceVTable vtable = {
    handle_method_call, nullptr, nullptr, {0}
  };
  g_set_object(&s_connection, connection);

  GError* error = nullptr;
  s_registration_id = g_dbus_connection_register_object(
      connection, OBJECT_PATH,
      s_introspection_data->interfaces[0],
      &vtable,
      nullptr, nullptr, &error);
  if (s_registration_id == 0) {
    g_warning("Failed to register DBus object: %s", error->message);
    g_error_free(error);
  }

  // Subscribe to personalization manager signals and fetch initial theme values
  flake_dbus_subscribe_personalization();
}

static void on_name_acquired(GDBusConnection* connection,
                             const gchar* name,
                             gpointer user_data) {
  g_print("DBus name acquired: %s\n", name);
}

static void on_name_lost(GDBusConnection* connection,
                         const gchar* name,
                         gpointer user_data) {
  g_warning("DBus name lost: %s", name);
}

void flake_dbus_init(FlBinaryMessenger* messenger) {
  s_copy_pool =
      g_thread_pool_new(set_wallpaper_thread, nullptr, 1, FALSE, nullptr);

  // Create persistent method channel for wallpaper notifications
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  s_wallpaper_channel = fl_method_channel_new(
      messenger, "flake_desktop_panel/wallpaper", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      s_wallpaper_channel, wallpaper_method_call_cb, nullptr, nullptr);

  g_autoptr(FlStandardMethodCodec) terminal_codec = fl_standard_method_codec_new();
  s_terminal_channel = fl_method_channel_new(
      messenger, "flake_desktop_panel/terminal", FL_METHOD_CODEC(terminal_codec));
  fl_method_channel_set_method_call_handler(
      s_terminal_channel, terminal_method_call_cb, nullptr, nullptr);

  g_autoptr(FlStandardMethodCodec) theme_codec = fl_standard_method_codec_new();
  s_theme_channel = fl_method_channel_new(
      messenger, "flake_desktop_panel/theme", FL_METHOD_CODEC(theme_codec));
  fl_method_channel_set_method_call_handler(
      s_theme_channel, theme_method_call_cb, nullptr, nullptr);

  s_introspection_data = g_dbus_node_info_new_for_xml(introspection_xml,
                                                       nullptr);
  if (s_introspection_data == nullptr) {
    g_warning("Failed to parse DBus introspection XML");
    return;
  }

  g_bus_own_name(G_BUS_TYPE_SESSION, BUS_NAME,
                 G_BUS_NAME_OWNER_FLAGS_NONE,
                 on_bus_acquired, on_name_acquired, on_name_lost,
                 nullptr, nullptr);
}
