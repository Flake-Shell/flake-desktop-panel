import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef WallpaperChange = ({int viewId, String? path});

/// The wallpapers, as stored by the native side.
///
/// Every screen is a Flutter view, and may have its own wallpaper. The native
/// side knows which monitor a view is on.
class WallpaperService {
  static const MethodChannel _channel = MethodChannel(
    'flake_desktop_panel/wallpaper',
  );

  /// The path of the wallpaper of the view, or null if there is none.
  static Future<String?> getWallpaper(int viewId) =>
      _channel.invokeMethod<String>('getWallpaper', viewId);

  /// Let the user choose the wallpaper of the view in the file chooser of the
  /// desktop portal. The choice arrives through [changes].
  static Future<void> pickWallpaper({
    required int viewId,
    required String title,
    required String filterName,
  }) async {
    try {
      await _channel.invokeMethod('pickWallpaper', {
        'viewId': viewId,
        'title': title,
        'filterName': filterName,
      });
    } on PlatformException catch (e) {
      debugPrint('Failed to change the wallpaper: ${e.message}');
    }
  }

  /// Emits each time a wallpaper is set, via DBus or by the user. The path may
  /// be the same as before, with a new image.
  static final Stream<WallpaperChange> changes = _listen();

  static Stream<WallpaperChange> _listen() {
    final controller = StreamController<WallpaperChange>.broadcast();

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onWallpaperChanged') {
        final args = call.arguments as Map;
        controller.add((
          viewId: args['viewId'] as int,
          path: args['path'] as String?,
        ));
      }
    });

    return controller.stream;
  }
}
