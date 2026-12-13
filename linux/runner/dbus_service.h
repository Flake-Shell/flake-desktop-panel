#ifndef FLAKE_DBUS_SERVICE_H_
#define FLAKE_DBUS_SERVICE_H_

#include <flutter_linux/flutter_linux.h>
#include <glib.h>

// Initialize the DBus service.
// Bus: cc.charofstring.flakeshell.panel
// Path: /cc/charofstring/FlakeShell/Panel
// Methods: SetWallpaper(s), GetWallpaper() -> s
//
// On SetWallpaper, also notifies Dart via method channel "flake_desktop_panel/wallpaper"
// with method "onWallpaperChanged". On the same channel, Dart calls "pickWallpaper"
// to let the user choose a wallpaper.
void flake_dbus_init(FlBinaryMessenger* messenger);

// Read the current wallpaper path from config. Caller must g_free() the result.
gchar* flake_dbus_get_wallpaper(void);

// Get the config file path. Caller must g_free() the result.
gchar* flake_dbus_get_config_path(void);

#endif  // FLAKE_DBUS_SERVICE_H_
