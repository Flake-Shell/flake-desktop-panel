# Flake Desktop Panel
## Introduction
Flake Desktop Panel is the wallpaper layer for `flake-shell`. It is written using Flutter and currently is Wayland only.

## D-Bus
### Wallpaper Configuration
To set the wallpaper of all monitors:
```bash
busctl --user call cc.charofstring.flakeshell.panel \
  /cc/charofstring/FlakeShell/Panel \
  cc.charofstring.flakeshell.Panel \
  SetWallpaper s \
  '<WALLPAPER_ABSOLUTE_PATH>'
```

To set the wallpaper of one monitor:
```bash
busctl --user call cc.charofstring.flakeshell.panel \
  /cc/charofstring/FlakeShell/Panel \
  cc.charofstring.flakeshell.Panel \
  SetMonitorWallpaper ss \
  'DP-1' '<WALLPAPER_ABSOLUTE_PATH>'
```
`ListMonitors` returns the names of the connected monitors, and `GetMonitorWallpaper` the wallpaper of one of them.

To get the path of the default wallpaper, which the monitors without their own one show:
```bash
dbus-send --session --dest=cc.charofstring.flakeshell.panel \
  --type=method_call --print-reply \
  /cc/charofstring/FlakeShell/Panel \
  cc.charofstring.flakeshell.Panel.GetWallpaper
```

## Copying
The project is licensed under GPL 3.0 or later. You may obtain a copy of the license [here](./COPYING).