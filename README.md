# Flake Desktop Panel
## Introduction
Flake Desktop Panel is the wallpaper layer for `flake-shell`. It is written using Flutter and currently is Wayland only.

## D-Bus
### Wallpaper Configuration
To set wallpaper:
```bash
busctl --user call cc.charofstring.flakeshell.panel \
  /cc/charofstring/FlakeShell/Panel \
  cc.charofstring.flakeshell.Panel \
  SetWallpaper s \
  '<WALLPAPER_ABSOLUTE_PATH>'
```

To get wallpaper path:
```bash
dbus-send --session --dest=cc.charofstring.flakeshell.panel \
  --type=method_call --print-reply \
  /cc/charofstring/FlakeShell/Panel \
  cc.charofstring.flakeshell.Panel.GetWallpaper
```

## Copying
The project is licensed under GPL 3.0 or later. You may obtain a copy of the license [here](./COPYING).