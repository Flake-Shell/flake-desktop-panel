#ifndef FLAKE_SCREENS_H_
#define FLAKE_SCREENS_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// A monitor with its wallpaper window.
typedef struct {
  GdkMonitor* monitor;
  gchar* name;  // Of the connector, such as "DP-1".
  GtkWidget* window;
  FlView* view;
  int64_t view_id;
} Screen;

// Keep one wallpaper window on every monitor, as views of the running engine.
void screens_init(GtkApplication* application, FlEngine* engine);

// The current screens, as Screen*.
const GPtrArray* screens_get(void);

// Returns nullptr if there is no such screen.
const Screen* screens_find_by_name(const gchar* name);
const Screen* screens_find_by_view(int64_t view_id);

// Returns the view_id of the primary monitor, or -1 if not found.
int64_t screens_get_primary_view_id(void);

#endif  // FLAKE_SCREENS_H_
