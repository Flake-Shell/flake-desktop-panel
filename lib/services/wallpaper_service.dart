import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Service for reading and watching the wallpaper configuration.
///
/// Config file: ~/.local/config/flake-desktop-panel/wallpaper.conf
/// Contains a single line: the absolute path to the wallpaper image.
///
/// The DBus interface (cc.charofstring.flakeshell.panel) writes to this file
/// when SetWallpaper is called. The native side also sends a method channel
/// notification, so we don't need to poll.
class WallpaperService {
  static const String _configDir = '.local/config/flake-desktop-panel';
  static const String _configFile = 'wallpaper.conf';
  static const MethodChannel _channel = MethodChannel(
    'flake_desktop_panel/wallpaper',
  );

  static String get configPath {
    final home = Platform.environment['HOME'] ?? '';
    return '$home/$_configDir/$_configFile';
  }

  /// Read the current wallpaper path from config.
  /// Returns null if no wallpaper is configured.
  static Future<String?> getWallpaper() async {
    final file = File(configPath);
    if (!await file.exists()) return null;
    final content = (await file.readAsString()).trim();
    if (content.isEmpty) return null;
    return content;
  }

  /// Let the user choose the wallpaper in the file chooser of the desktop portal.
  /// The choice arrives through [watch].
  static Future<void> pickWallpaper({
    required String title,
    required String filterName,
  }) async {
    try {
      await _channel.invokeMethod('pickWallpaper', {
        'title': title,
        'filterName': filterName,
      });
    } on PlatformException catch (e) {
      debugPrint('Failed to change the wallpaper: ${e.message}');
    }
  }

  /// Stream of wallpaper change notifications from native side.
  /// Emits the new wallpaper path each time SetWallpaper is called via DBus or
  /// the user chooses a wallpaper.
  static Stream<String?> watch() {
    final controller = StreamController<String?>();

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onWallpaperChanged') {
        final path = call.arguments as String?;
        controller.add(path != null && path.isNotEmpty ? path : null);
      }
    });

    return controller.stream;
  }
}
