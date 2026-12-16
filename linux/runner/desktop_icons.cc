#include "desktop_icons.h"

#include "screens.h"

#include <cairo.h>
#include <gio/gdesktopappinfo.h>
#include <gio/gio.h>
#include <glib.h>
#include <gtk/gtk.h>
#include <librsvg/rsvg.h>
#include <string.h>

// Icons are rendered at this size; the widget scales them down if needed.
#define ICON_SIZE 64

typedef struct {
  gchar* name;
  GBytes* icon_bytes;
  gchar* path;
  gboolean is_desktop_file;
} DesktopIcon;

static FlMethodChannel* s_desktop_icons_channel = nullptr;

static void desktop_icon_free(DesktopIcon* icon) {
  if (icon == nullptr) return;
  g_free(icon->name);
  g_clear_pointer(&icon->icon_bytes, g_bytes_unref);
  g_free(icon->path);
  g_free(icon);
}

// Resolve an icon name or path to an absolute path.
static gchar* resolve_icon(const gchar* icon_name_or_path) {
  if (icon_name_or_path == nullptr || icon_name_or_path[0] == '\0') {
    return nullptr;
  }

  // If it's an absolute path, check if it exists.
  if (g_path_is_absolute(icon_name_or_path)) {
    if (g_file_test(icon_name_or_path, G_FILE_TEST_EXISTS)) {
      return g_strdup(icon_name_or_path);
    }
    return nullptr;
  }

  // Try to look up the icon in the theme.
  GtkIconTheme* theme = gtk_icon_theme_get_default();
  GtkIconInfo* info = gtk_icon_theme_lookup_icon(
      theme, icon_name_or_path, ICON_SIZE, GTK_ICON_LOOKUP_USE_BUILTIN);

  if (info == nullptr) {
    return nullptr;
  }

  const gchar* filename = gtk_icon_info_get_filename(info);
  gchar* result = filename != nullptr ? g_strdup(filename) : nullptr;
  g_object_unref(info);
  return result;
}

static cairo_status_t write_png_cb(void* closure, const unsigned char* data,
                                   unsigned int length) {
  GByteArray* buffer = static_cast<GByteArray*>(closure);
  g_byte_array_append(buffer, data, length);
  return CAIRO_STATUS_SUCCESS;
}

// Render an SVG file to PNG bytes at the requested size.
static GBytes* render_svg(const gchar* path) {
  GError* error = nullptr;
  RsvgHandle* handle = rsvg_handle_new_from_file(path, &error);
  if (handle == nullptr) {
    g_error_free(error);
    return nullptr;
  }

  cairo_surface_t* surface =
      cairo_image_surface_create(CAIRO_FORMAT_ARGB32, ICON_SIZE, ICON_SIZE);
  cairo_t* cr = cairo_create(surface);
  RsvgRectangle viewport = {0, 0, ICON_SIZE, ICON_SIZE};
  gboolean ok = rsvg_handle_render_document(handle, cr, &viewport, &error);

  cairo_destroy(cr);
  g_object_unref(handle);

  GBytes* result = nullptr;
  if (ok) {
    GByteArray* png = g_byte_array_new();
    if (cairo_surface_write_to_png_stream(surface, write_png_cb, png) ==
        CAIRO_STATUS_SUCCESS) {
      guint length = png->len;
      guint8* data = g_byte_array_free(png, FALSE);
      result = g_bytes_new_take(data, length);
    } else {
      g_byte_array_free(png, TRUE);
    }
  } else if (error != nullptr) {
    g_error_free(error);
  }

  cairo_surface_destroy(surface);
  return result;
}

// Load an icon file as PNG bytes, rendering SVG files first.
static GBytes* load_icon_bytes(const gchar* path) {
  if (path == nullptr) return nullptr;

  g_autofree gchar* lower = g_ascii_strdown(path, -1);
  if (g_str_has_suffix(lower, ".svg") || g_str_has_suffix(lower, ".svgz")) {
    return render_svg(path);
  }

  gchar* contents = nullptr;
  gsize length = 0;
  if (!g_file_get_contents(path, &contents, &length, nullptr)) {
    return nullptr;
  }
  return g_bytes_new_take(contents, length);
}

// Parse a .desktop file and extract icon information.
static DesktopIcon* parse_desktop_file(const gchar* path) {
  GKeyFile* key_file = g_key_file_new();

  if (!g_key_file_load_from_file(key_file, path, G_KEY_FILE_NONE, nullptr)) {
    g_key_file_free(key_file);
    return nullptr;
  }

  gchar* name = g_key_file_get_locale_string(key_file, G_KEY_FILE_DESKTOP_GROUP,
                                              G_KEY_FILE_DESKTOP_KEY_NAME,
                                              nullptr, nullptr);
  gchar* icon = g_key_file_get_string(key_file, G_KEY_FILE_DESKTOP_GROUP,
                                      G_KEY_FILE_DESKTOP_KEY_ICON, nullptr);

  g_key_file_free(key_file);

  if (name == nullptr) {
    g_free(icon);
    return nullptr;
  }

  DesktopIcon* desktop_icon = g_new0(DesktopIcon, 1);
  desktop_icon->name = name;
  g_autofree gchar* icon_path = resolve_icon(icon);
  desktop_icon->icon_bytes = load_icon_bytes(icon_path);
  desktop_icon->path = g_strdup(path);
  desktop_icon->is_desktop_file = TRUE;

  g_free(icon);
  return desktop_icon;
}

// Get icon for a regular file or directory based on its MIME type.
static DesktopIcon* create_file_icon(const gchar* path) {
  g_autoptr(GFile) file = g_file_new_for_path(path);
  GFileInfo* info = g_file_query_info(
      file,
      G_FILE_ATTRIBUTE_STANDARD_DISPLAY_NAME ","
      G_FILE_ATTRIBUTE_STANDARD_CONTENT_TYPE ","
      G_FILE_ATTRIBUTE_STANDARD_TYPE,
      G_FILE_QUERY_INFO_NONE, nullptr, nullptr);

  if (info == nullptr) {
    return nullptr;
  }

  g_autofree gchar* display_name =
      g_strdup(g_file_info_get_display_name(info));
  const gchar* content_type = g_file_info_get_content_type(info);

  if (display_name == nullptr) {
    g_object_unref(info);
    return nullptr;
  }

  gchar* icon_name = nullptr;
  if (content_type != nullptr) {
    GIcon* icon = g_content_type_get_icon(content_type);
    if (icon != nullptr) {
      if (G_IS_THEMED_ICON(icon)) {
        const gchar* const* names = g_themed_icon_get_names(G_THEMED_ICON(icon));
        if (names != nullptr && names[0] != nullptr) {
          icon_name = g_strdup(names[0]);
        }
      }
      g_object_unref(icon);
    }
  }

  const gboolean is_dir =
      g_file_info_get_file_type(info) == G_FILE_TYPE_DIRECTORY;
  g_object_unref(info);

  if (icon_name == nullptr) {
    icon_name = g_strdup(is_dir ? "folder" : "text-x-generic");
  }

  DesktopIcon* desktop_icon = g_new0(DesktopIcon, 1);
  desktop_icon->name = g_strdup(display_name);
  g_autofree gchar* icon_path = resolve_icon(icon_name);
  desktop_icon->icon_bytes = load_icon_bytes(icon_path);
  desktop_icon->path = g_strdup(path);
  desktop_icon->is_desktop_file = FALSE;

  g_free(icon_name);
  return desktop_icon;
}

static gint compare_icons(gconstpointer a, gconstpointer b) {
  const DesktopIcon* icon_a = *static_cast<const DesktopIcon* const*>(a);
  const DesktopIcon* icon_b = *static_cast<const DesktopIcon* const*>(b);
  return g_utf8_collate(icon_a->name, icon_b->name);
}

// Scan the desktop directory and return a list of icons.
static GPtrArray* scan_desktop_directory(void) {
  GPtrArray* icons = g_ptr_array_new_with_free_func(
      (GDestroyNotify)desktop_icon_free);

  const gchar* desktop_dir = g_get_user_special_dir(G_USER_DIRECTORY_DESKTOP);
  if (desktop_dir == nullptr) {
    desktop_dir = g_get_home_dir();
  }

  GDir* dir = g_dir_open(desktop_dir, 0, nullptr);
  if (dir == nullptr) {
    return icons;
  }

  const gchar* filename;
  while ((filename = g_dir_read_name(dir)) != nullptr) {
    // Skip hidden files.
    if (filename[0] == '.') continue;

    g_autofree gchar* path = g_build_filename(desktop_dir, filename, nullptr);

    DesktopIcon* icon = nullptr;
    if (g_str_has_suffix(filename, ".desktop")) {
      icon = parse_desktop_file(path);
    } else if (g_file_test(path, G_FILE_TEST_IS_REGULAR) ||
               g_file_test(path, G_FILE_TEST_IS_DIR)) {
      icon = create_file_icon(path);
    }

    if (icon != nullptr) {
      g_ptr_array_add(icons, icon);
    }
  }

  g_dir_close(dir);
  g_ptr_array_sort(icons, compare_icons);
  return icons;
}

// Convert a DesktopIcon to FlValue.
static FlValue* desktop_icon_to_flvalue(const DesktopIcon* icon) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "name", fl_value_new_string(icon->name));
  fl_value_set_string_take(
      map, "iconData",
      icon->icon_bytes != nullptr
          ? fl_value_new_uint8_list_from_bytes(icon->icon_bytes)
          : fl_value_new_null());
  fl_value_set_string_take(map, "path", fl_value_new_string(icon->path));
  fl_value_set_string_take(map, "isDesktopFile",
                           fl_value_new_bool(icon->is_desktop_file));
  return map;
}

// Launch an application from a .desktop file, handling Exec field codes.
static gboolean launch_desktop_file(const gchar* path) {
  if (path == nullptr) return FALSE;

  g_autoptr(GDesktopAppInfo) app = g_desktop_app_info_new_from_filename(path);
  if (app == nullptr) return FALSE;

  GError* error = nullptr;
  gboolean ok = g_app_info_launch(G_APP_INFO(app), nullptr, nullptr, &error);

  if (!ok) {
    g_error_free(error);
  }

  return ok;
}

// Open a file or directory with its default application.
static gboolean open_file(const gchar* path) {
  if (path == nullptr) return FALSE;

  g_autofree gchar* uri = g_filename_to_uri(path, nullptr, nullptr);
  if (uri == nullptr) return FALSE;

  GError* error = nullptr;
  gboolean ok = g_app_info_launch_default_for_uri(uri, nullptr, &error);

  if (!ok) {
    g_error_free(error);
  }

  return ok;
}

static const gchar* lookup_string_arg(FlValue* args, const gchar* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return nullptr;
  }
  return fl_value_get_string(value);
}

static gchar* get_content_type(const gchar* path) {
  if (path == nullptr) return nullptr;

  g_autoptr(GFile) file = g_file_new_for_path(path);
  g_autoptr(GFileInfo) info = g_file_query_info(
      file, G_FILE_ATTRIBUTE_STANDARD_CONTENT_TYPE, G_FILE_QUERY_INFO_NONE,
      nullptr, nullptr);
  if (info == nullptr) return nullptr;

  const gchar* content_type = g_file_info_get_content_type(info);
  return content_type != nullptr ? g_strdup(content_type) : nullptr;
}

// Collect the applications that can open the file at path.
static GList* get_apps_for_path(const gchar* path) {
  g_autofree gchar* content_type = get_content_type(path);
  if (content_type == nullptr) return nullptr;
  return g_app_info_get_all_for_type(content_type);
}

static const gchar* app_info_id(GAppInfo* app) {
  const gchar* id = g_app_info_get_id(app);
  if (id != nullptr) return id;
  const gchar* name = g_app_info_get_display_name(app);
  return name != nullptr ? name : g_app_info_get_name(app);
}

static const gchar* app_info_name(GAppInfo* app) {
  const gchar* name = g_app_info_get_display_name(app);
  return name != nullptr ? name : g_app_info_get_name(app);
}

static void respond_properties(FlMethodCall* method_call, const gchar* path) {
  if (path == nullptr) {
    fl_method_call_respond_error(method_call, "properties", "No path",
                                 nullptr, nullptr);
    return;
  }

  g_autoptr(GFile) file = g_file_new_for_path(path);
  g_autoptr(GFileInfo) info = g_file_query_info(
      file,
      G_FILE_ATTRIBUTE_STANDARD_DISPLAY_NAME ","
      G_FILE_ATTRIBUTE_STANDARD_TYPE ","
      G_FILE_ATTRIBUTE_STANDARD_SIZE ","
      G_FILE_ATTRIBUTE_STANDARD_CONTENT_TYPE ","
      G_FILE_ATTRIBUTE_TIME_MODIFIED,
      G_FILE_QUERY_INFO_NONE, nullptr, nullptr);
  if (info == nullptr) {
    fl_method_call_respond_error(method_call, "properties",
                                 "Failed to read file properties", nullptr,
                                 nullptr);
    return;
  }

  const gchar* display_name = g_file_info_get_display_name(info);
  const gchar* content_type = g_file_info_get_content_type(info);
  g_autofree gchar* type_description =
      content_type != nullptr ? g_content_type_get_description(content_type)
                              : nullptr;

  g_autoptr(FlValue) result = fl_value_new_map();
  fl_value_set_string_take(
      result, "name",
      fl_value_new_string(display_name != nullptr ? display_name : ""));
  fl_value_set_string_take(
      result, "type",
      fl_value_new_string(type_description != nullptr ? type_description : ""));
  fl_value_set_string_take(
      result, "isDirectory",
      fl_value_new_bool(g_file_info_get_file_type(info) ==
                        G_FILE_TYPE_DIRECTORY));
  fl_value_set_string_take(result, "size",
                           fl_value_new_int(g_file_info_get_size(info)));
  fl_value_set_string_take(
      result, "modified",
      fl_value_new_int((int64_t)g_file_info_get_attribute_uint64(
          info, G_FILE_ATTRIBUTE_TIME_MODIFIED)));
  fl_method_call_respond_success(method_call, result, nullptr);
}

static void respond_apps(FlMethodCall* method_call, const gchar* path) {
  GList* apps = get_apps_for_path(path);
  g_autoptr(FlValue) list = fl_value_new_list();
  for (GList* l = apps; l != nullptr; l = l->next) {
    GAppInfo* app = G_APP_INFO(l->data);
    const gchar* id = app_info_id(app);
    const gchar* app_name = app_info_name(app);
    if (id == nullptr || app_name == nullptr) continue;
    FlValue* map = fl_value_new_map();
    fl_value_set_string_take(map, "id", fl_value_new_string(id));
    fl_value_set_string_take(map, "name", fl_value_new_string(app_name));
    fl_value_append_take(list, map);
  }
  g_list_free_full(apps, g_object_unref);
  fl_method_call_respond_success(method_call, list, nullptr);
}

static gboolean launch_with_app(const gchar* path, const gchar* app_id) {
  if (path == nullptr || app_id == nullptr) return FALSE;

  GList* apps = get_apps_for_path(path);
  gboolean ok = FALSE;
  for (GList* l = apps; l != nullptr; l = l->next) {
    GAppInfo* app = G_APP_INFO(l->data);
    const gchar* id = app_info_id(app);
    const gchar* app_name = app_info_name(app);
    if (g_strcmp0(id, app_id) == 0 || g_strcmp0(app_name, app_id) == 0) {
      GList* files = g_list_append(nullptr, g_file_new_for_path(path));
      GError* error = nullptr;
      ok = g_app_info_launch(app, files, nullptr, &error);
      g_list_free_full(files, g_object_unref);
      if (!ok) g_clear_error(&error);
      break;
    }
  }
  g_list_free_full(apps, g_object_unref);
  return ok;
}

// Handle the 3-argument callback form for responding later.
static void trash_cb(GObject* source, GAsyncResult* result,
                     gpointer user_data) {
  g_autoptr(FlMethodCall) method_call = FL_METHOD_CALL(user_data);
  GError* error = nullptr;
  gboolean ok = g_file_trash_finish(G_FILE(source), result, &error);
  if (ok) {
    fl_method_call_respond_success(method_call, nullptr, nullptr);
  } else {
    fl_method_call_respond_error(
        method_call, "trash",
        error != nullptr ? error->message : "Failed to move to trash", nullptr,
        nullptr);
    g_clear_error(&error);
  }
}

static void desktop_icons_method_call_cb(FlMethodChannel* channel,
                                         FlMethodCall* method_call,
                                         gpointer user_data) {
  const gchar* name = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  if (g_strcmp0(name, "getIcons") == 0) {
    GPtrArray* icons = scan_desktop_directory();
    FlValue* list = fl_value_new_list();
    for (guint i = 0; i < icons->len; i++) {
      const DesktopIcon* icon =
          static_cast<const DesktopIcon*>(g_ptr_array_index(icons, i));
      fl_value_append_take(list, desktop_icon_to_flvalue(icon));
    }
    g_ptr_array_free(icons, TRUE);
    fl_method_call_respond_success(method_call, list, nullptr);
    fl_value_unref(list);

  } else if (g_strcmp0(name, "launchApp") == 0) {
    const gchar* path = lookup_string_arg(args, "path");
    if (launch_desktop_file(path)) {
      fl_method_call_respond_success(method_call, nullptr, nullptr);
    } else {
      fl_method_call_respond_error(method_call, "launch",
                                   "Failed to launch application",
                                   nullptr, nullptr);
    }

  } else if (g_strcmp0(name, "openFile") == 0) {
    const gchar* path = lookup_string_arg(args, "path");
    if (open_file(path)) {
      fl_method_call_respond_success(method_call, nullptr, nullptr);
    } else {
      fl_method_call_respond_error(method_call, "open",
                                   "Failed to open file",
                                   nullptr, nullptr);
    }

  } else if (g_strcmp0(name, "trash") == 0) {
    const gchar* path = lookup_string_arg(args, "path");
    if (path == nullptr) {
      fl_method_call_respond_error(method_call, "trash", "No path", nullptr,
                                   nullptr);
      return;
    }
    g_autoptr(GFile) file = g_file_new_for_path(path);
    g_file_trash_async(file, G_PRIORITY_DEFAULT, nullptr, trash_cb,
                       g_object_ref(method_call));

  } else if (g_strcmp0(name, "properties") == 0) {
    respond_properties(method_call, lookup_string_arg(args, "path"));

  } else if (g_strcmp0(name, "getApps") == 0) {
    respond_apps(method_call, lookup_string_arg(args, "path"));

  } else if (g_strcmp0(name, "openWith") == 0) {
    const gchar* path = lookup_string_arg(args, "path");
    const gchar* app_id = lookup_string_arg(args, "appId");
    if (launch_with_app(path, app_id)) {
      fl_method_call_respond_success(method_call, nullptr, nullptr);
    } else {
      fl_method_call_respond_error(method_call, "openWith",
                                   "Failed to open with application", nullptr,
                                   nullptr);
    }

  } else if (g_strcmp0(name, "getDesktopDir") == 0) {
    const gchar* desktop_dir = g_get_user_special_dir(G_USER_DIRECTORY_DESKTOP);
    if (desktop_dir == nullptr) desktop_dir = g_get_home_dir();
    g_autoptr(FlValue) result = fl_value_new_string(desktop_dir);
    fl_method_call_respond_success(method_call, result, nullptr);

  } else if (g_strcmp0(name, "getPrimaryViewId") == 0) {
    int64_t view_id = screens_get_primary_view_id();
    g_autoptr(FlValue) result = fl_value_new_int(view_id);
    fl_method_call_respond_success(method_call, result, nullptr);

  } else {
    fl_method_call_respond_not_implemented(method_call, nullptr);
  }
}

void desktop_icons_init(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  s_desktop_icons_channel = fl_method_channel_new(
      messenger, "flake_desktop_panel/desktop_icons", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      s_desktop_icons_channel, desktop_icons_method_call_cb, nullptr, nullptr);
}
