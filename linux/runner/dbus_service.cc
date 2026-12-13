#include "dbus_service.h"

#include <gio/gio.h>
#include <glib.h>
#include <glib/gstdio.h>
#include <string.h>

#define BUS_NAME "cc.charofstring.flakeshell.panel"
#define OBJECT_PATH "/cc/charofstring/FlakeShell/Panel"
#define IFACE_NAME "cc.charofstring.flakeshell.Panel"

#define CONFIG_DIR_NAME "flake-desktop-panel"
#define WALLPAPER_CONF "wallpaper.conf"

static guint s_registration_id = 0;
static GDBusNodeInfo* s_introspection_data = nullptr;
static FlMethodChannel* s_wallpaper_channel = nullptr;
static GDBusConnection* s_connection = nullptr;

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
    "  </interface>"
    "</node>";

// Resolve the config directory: ~/.local/config/flake-desktop-panel/
static gchar* get_config_dir(void) {
  return g_build_filename(g_get_home_dir(), ".local", "config",
                          CONFIG_DIR_NAME, nullptr);
}

static gchar* get_config_file(void) {
  gchar* dir = get_config_dir();
  gchar* path = g_build_filename(dir, WALLPAPER_CONF, nullptr);
  g_free(dir);
  return path;
}

static void ensure_config_dir(void) {
  gchar* dir = get_config_dir();
  g_mkdir_with_parents(dir, 0755);
  g_free(dir);
}

gchar* flake_dbus_get_config_path(void) {
  return get_config_file();
}

gchar* flake_dbus_get_wallpaper(void) {
  gchar* conf_path = get_config_file();
  gchar* contents = nullptr;
  if (g_file_get_contents(conf_path, &contents, nullptr, nullptr)) {
    g_free(conf_path);
    g_strstrip(contents);
    if (contents[0] == '\0') {
      g_free(contents);
      return nullptr;
    }
    return contents;
  }
  g_free(conf_path);
  return nullptr;
}

static gboolean write_wallpaper_conf(const gchar* path) {
  ensure_config_dir();
  gchar* conf_path = get_config_file();
  gboolean ok = g_file_set_contents(conf_path, path, -1, nullptr);
  g_free(conf_path);
  return ok;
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

static gchar* copy_wallpaper_to_config(const gchar* source_path) {
  gchar* abs_source = expand_path(source_path);
  if (abs_source == nullptr || !g_file_test(abs_source, G_FILE_TEST_EXISTS)) {
    g_free(abs_source);
    return nullptr;
  }

  ensure_config_dir();
  gchar* basename = g_path_get_basename(abs_source);
  gchar* dest = g_build_filename(get_config_dir(), basename, nullptr);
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

// Notify Dart that the wallpaper has changed via method channel.
static void notify_dart_wallpaper_changed(const gchar* path) {
  if (s_wallpaper_channel == nullptr) return;

  g_autoptr(FlValue) args = fl_value_new_string(path ? path : "");
  fl_method_channel_invoke_method(s_wallpaper_channel, "onWallpaperChanged",
                                  args, nullptr, nullptr, nullptr);
}

// Runs in s_copy_pool.
static void copy_wallpaper_thread(gpointer data, gpointer user_data) {
  g_autoptr(GTask) task = G_TASK(data);
  const gchar* path = static_cast<const gchar*>(g_task_get_task_data(task));

  g_autofree gchar* copied = copy_wallpaper_to_config(path);
  if (copied == nullptr) {
    g_task_return_new_error(task, G_DBUS_ERROR, G_DBUS_ERROR_FAILED,
                            "Failed to copy wallpaper: %s", path);
  } else if (!write_wallpaper_conf(copied)) {
    g_task_return_new_error(task, G_DBUS_ERROR, G_DBUS_ERROR_FAILED,
                            "Failed to write wallpaper config");
  } else {
    g_task_return_pointer(task, g_steal_pointer(&copied), g_free);
  }
}

// Make a copy of the image the wallpaper. The callback must call
// set_wallpaper_finish().
static void set_wallpaper_async(const gchar* path, GAsyncReadyCallback callback,
                                gpointer user_data) {
  GTask* task = g_task_new(nullptr, nullptr, callback, user_data);
  g_task_set_task_data(task, g_strdup(path), g_free);
  g_thread_pool_push(s_copy_pool, task, nullptr);
}

static gboolean set_wallpaper_finish(GAsyncResult* result, GError** error) {
  g_autofree gchar* copied =
      static_cast<gchar*>(g_task_propagate_pointer(G_TASK(result), error));
  if (copied == nullptr) return FALSE;

  // Notify Dart immediately — no polling needed
  notify_dart_wallpaper_changed(copied);
  return TRUE;
}

#define PORTAL_BUS_NAME "org.freedesktop.portal.Desktop"
#define PORTAL_PATH "/org/freedesktop/portal/desktop"
#define PORTAL_REQUEST_IFACE "org.freedesktop.portal.Request"

// The open file chooser, if any.
static FlMethodCall* s_chooser_call = nullptr;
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
  set_wallpaper_async(path, chosen_wallpaper_set_cb,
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

// Let the user choose a wallpaper. Responds to the call once that is done.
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
  if (g_strcmp0(fl_method_call_get_name(method_call), "pickWallpaper") == 0) {
    pick_wallpaper(method_call);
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
    const gchar* raw_path = nullptr;
    g_variant_get(parameters, "(&s)", &raw_path);
    set_wallpaper_async(raw_path, set_wallpaper_cb, invocation);

  } else if (g_strcmp0(method_name, "GetWallpaper") == 0) {
    gchar* wp = flake_dbus_get_wallpaper();
    g_dbus_method_invocation_return_value(
        invocation, g_variant_new("(s)", wp ? wp : ""));
    g_free(wp);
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
      g_thread_pool_new(copy_wallpaper_thread, nullptr, 1, FALSE, nullptr);

  // Create persistent method channel for wallpaper notifications
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  s_wallpaper_channel = fl_method_channel_new(
      messenger, "flake_desktop_panel/wallpaper", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      s_wallpaper_channel, wallpaper_method_call_cb, nullptr, nullptr);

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
