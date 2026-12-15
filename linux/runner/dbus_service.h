#ifndef FLAKE_DBUS_SERVICE_H_
#define FLAKE_DBUS_SERVICE_H_

#include <flutter_linux/flutter_linux.h>

// Initialize the DBus service. Call screens_init() first.
// Bus: cc.charofstring.flakeshell.panel
// Path: /cc/charofstring/FlakeShell/Panel
// Methods:
//   SetWallpaper(s path): sets the wallpaper of all monitors
//   GetWallpaper() -> s: the wallpaper of monitors that have no own one
//   SetMonitorWallpaper(s monitor, s path), GetMonitorWallpaper(s monitor) -> s
//   ListMonitors() -> as: the connected monitors, by connector name
//
// Changes are sent to Dart via method channel "flake_desktop_panel/wallpaper"
// with method "onWallpaperChanged". On the same channel, Dart calls
// "getWallpaper" to read the wallpaper of a view, and "pickWallpaper" to let the
// user choose it.
//
// The seed color and Material variant of flake-personalization-manager are
// sent on "flake_desktop_panel/theme" with method "onThemeChanged"; Dart calls
// "getTheme" to read the current values. All D-Bus calls are asynchronous and
// the service is optional.
void flake_dbus_init(FlBinaryMessenger* messenger);

#endif  // FLAKE_DBUS_SERVICE_H_
