import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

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

  static void refresh() => revision.value++;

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
