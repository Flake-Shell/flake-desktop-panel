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

class DesktopIconsService {
  static const MethodChannel _channel = MethodChannel(
    'flake_desktop_panel/desktop_icons',
  );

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
}
