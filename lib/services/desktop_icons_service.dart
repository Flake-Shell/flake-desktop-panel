import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef IconDrop = ({String path, double x, double y});
typedef ExternalDrop = ({List<String> paths, bool cut});
typedef IconPlacement = ({String path, Offset position});

class DesktopIcon {
  final String name;
  final Uint8List? iconData;
  final String path;
  final bool isDesktopFile;

  DesktopIcon({
    required this.name,
    this.iconData,
    required this.path,
    required this.isDesktopFile,
  });

  factory DesktopIcon.fromMap(Map<dynamic, dynamic> map) {
    return DesktopIcon(
      name: map['name'] as String,
      iconData: map['iconData'] as Uint8List?,
      path: map['path'] as String,
      isDesktopFile: map['isDesktopFile'] as bool,
    );
  }
}

class AppInfo {
  final String id;
  final String name;

  AppInfo({required this.id, required this.name});

  factory AppInfo.fromMap(Map<dynamic, dynamic> map) {
    return AppInfo(id: map['id'] as String, name: map['name'] as String);
  }
}

class DesktopProperties {
  final String name;
  final String type;
  final bool isDirectory;
  final int size;
  final DateTime modified;

  DesktopProperties({
    required this.name,
    required this.type,
    required this.isDirectory,
    required this.size,
    required this.modified,
  });

  factory DesktopProperties.fromMap(Map<dynamic, dynamic> map) {
    return DesktopProperties(
      name: map['name'] as String,
      type: map['type'] as String,
      isDirectory: map['isDirectory'] as bool,
      size: map['size'] as int,
      modified: DateTime.fromMillisecondsSinceEpoch(
        (map['modified'] as int) * 1000,
      ),
    );
  }
}

class DesktopIconsService {
  static const MethodChannel _channel = MethodChannel(
    'flake_desktop_panel/desktop_icons',
  );

  /// Bumped whenever the desktop directory changes, so the icons reload.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static final StreamController<IconDrop> _iconDrops =
      StreamController<IconDrop>.broadcast();
  static final StreamController<void> _iconDragEnds =
      StreamController<void>.broadcast();
  static final StreamController<ExternalDrop> _externalDrops =
      StreamController<ExternalDrop>.broadcast();
  static final StreamController<IconPlacement> _placements =
      StreamController<IconPlacement>.broadcast();
  static bool _handlerSet = false;

  /// Places a newly created icon at [position] in the desktop grid.
  static void placeIconAt(String path, Offset position) {
    _placements.add((path: path, position: position));
  }

  static Stream<IconPlacement> get iconPlacements => _placements.stream;

  static void refresh() => revision.value++;

  static void _ensureHandler() {
    if (_handlerSet) return;
    _handlerSet = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onIconDropped') {
        final args = call.arguments as Map;
        _iconDrops.add((
          path: args['path'] as String,
          x: (args['x'] as num).toDouble(),
          y: (args['y'] as num).toDouble(),
        ));
      } else if (call.method == 'onIconDragEnd') {
        _iconDragEnds.add(null);
      } else if (call.method == 'onExternalDrop') {
        final args = call.arguments as Map;
        _externalDrops.add((
          paths: (args['paths'] as List).map((e) => e as String).toList(),
          cut: args['cut'] as bool,
        ));
      }
    });
  }

  /// Drops of a desktop icon on the desktop surface, with the drop position
  /// relative to the screen.
  static Stream<IconDrop> get iconDrops {
    _ensureHandler();
    return _iconDrops.stream;
  }

  /// Emits when a native drag of a desktop icon ends.
  static Stream<void> get iconDragEnds {
    _ensureHandler();
    return _iconDragEnds.stream;
  }

  /// Files dropped onto the desktop from another application.
  static Stream<ExternalDrop> get externalDrops {
    _ensureHandler();
    return _externalDrops.stream;
  }

  /// Starts a native drag-and-drop operation carrying [path] at [x], [y].
  static Future<bool> startIconDrag(String path, double x, double y) async {
    try {
      final result = await _channel.invokeMethod('startIconDrag', {
        'path': path,
        'x': x,
        'y': y,
      });
      return result == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Tells the native side which view shows the icons, so that it can run
  /// native drag-and-drop operations from it.
  static Future<void> setIconLayout(int viewId) async {
    try {
      await _channel.invokeMethod('setIconLayout', {'viewId': viewId});
    } on MissingPluginException {
      // Not available in widget tests.
    }
  }

  static Future<List<DesktopIcon>> getIcons() async {
    final List<dynamic>? result = await _channel.invokeMethod('getIcons');
    if (result == null) return [];
    return result
        .map((e) => DesktopIcon.fromMap(e as Map<dynamic, dynamic>))
        .toList();
  }

  /// Launch the .desktop file at [path].
  static Future<void> launchApp(String path) async {
    await _channel.invokeMethod('launchApp', {'path': path});
  }

  static Future<void> openFile(String path) async {
    await _channel.invokeMethod('openFile', {'path': path});
  }

  static Future<int> getPrimaryViewId() async {
    final int? result = await _channel.invokeMethod<int>('getPrimaryViewId');
    return result ?? -1;
  }

  static Future<String> getDesktopDir() async {
    final String? result = await _channel.invokeMethod<String>('getDesktopDir');
    return result ?? '';
  }

  /// Applications that can open [path].
  static Future<List<AppInfo>> getApps(String path) async {
    final List<dynamic>? result = await _channel.invokeMethod('getApps', {
      'path': path,
    });
    if (result == null) return [];
    return result
        .map((e) => AppInfo.fromMap(e as Map<dynamic, dynamic>))
        .toList();
  }

  static Future<void> openWith(String path, String appId) async {
    await _channel.invokeMethod('openWith', {'path': path, 'appId': appId});
  }

  static Future<void> trash(String path) async {
    await _channel.invokeMethod('trash', {'path': path});
  }

  static Future<DesktopProperties> properties(String path) async {
    final dynamic result = await _channel.invokeMethod('properties', {
      'path': path,
    });
    return DesktopProperties.fromMap(result as Map<dynamic, dynamic>);
  }
}
