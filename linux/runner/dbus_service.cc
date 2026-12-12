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

    gchar* copied = copy_wallpaper_to_config(raw_path);
    if (copied == nullptr) {
      g_dbus_method_invocation_return_error(
          invocation, G_DBUS_ERROR, G_DBUS_ERROR_FAILED,
          "Failed to copy wallpaper: %s", raw_path);
      return;
    }

    if (!write_wallpaper_conf(copied)) {
      g_free(copied);
      g_dbus_method_invocation_return_error(
          invocation, G_DBUS_ERROR, G_DBUS_ERROR_FAILED,
          "Failed to write wallpaper config");
      return;
    }

    // Notify Dart immediately — no polling needed
    notify_dart_wallpaper_changed(copied);
    g_free(copied);

    g_dbus_method_invocation_return_value(invocation, nullptr);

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
  // Create persistent method channel for wallpaper notifications
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  s_wallpaper_channel = fl_method_channel_new(
      messenger, "flake_desktop_panel/wallpaper", FL_METHOD_CODEC(codec));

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
