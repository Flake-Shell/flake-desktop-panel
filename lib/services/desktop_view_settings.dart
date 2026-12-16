import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

enum DesktopSortMode { name, size, type, modified }

enum DesktopIconSize {
  small(cellSize: 88, iconSize: 46, labelSize: 11),
  medium(cellSize: 100, iconSize: 64, labelSize: 12),
  large(cellSize: 124, iconSize: 80, labelSize: 13);

  const DesktopIconSize({
    required this.cellSize,
    required this.iconSize,
    required this.labelSize,
  });

  final double cellSize;
  final double iconSize;
  final double labelSize;
}

/// Desktop view preferences: sorting, icon size, auto arrange and visibility.
class DesktopViewSettings extends ChangeNotifier {
  DesktopViewSettings._();

  static final DesktopViewSettings instance = DesktopViewSettings._();

  /// Overridden in tests to use a temporary directory.
  static String? storageDirectory;

  static String get _filePath {
    final home = Platform.environment['HOME'] ?? '.';
    final directory =
        storageDirectory ?? '$home/.local/config/flake-desktop-panel';
    return '$directory/desktop_view.json';
  }

  DesktopSortMode sortMode = DesktopSortMode.name;
  DesktopIconSize iconSize = DesktopIconSize.medium;
  bool autoArrange = false;
  bool hiddenIcons = false;
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final file = File(_filePath);
      if (!file.existsSync()) return;
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) return;
      sortMode = DesktopSortMode.values.firstWhere(
        (mode) => mode.name == decoded['sort'],
        orElse: () => DesktopSortMode.name,
      );
      iconSize = DesktopIconSize.values.firstWhere(
        (size) => size.name == decoded['iconSize'],
        orElse: () => DesktopIconSize.medium,
      );
      autoArrange = decoded['autoArrange'] == true;
      hiddenIcons = decoded['hiddenIcons'] == true;
      notifyListeners();
    } catch (error) {
      debugPrint('Failed to load desktop view settings: $error');
    }
  }

  Future<void> save() async {
    try {
      final file = File(_filePath);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        jsonEncode({
          'sort': sortMode.name,
          'iconSize': iconSize.name,
          'autoArrange': autoArrange,
          'hiddenIcons': hiddenIcons,
        }),
      );
    } catch (error) {
      debugPrint('Failed to save desktop view settings: $error');
    }
  }

  void setSortMode(DesktopSortMode value) {
    if (sortMode == value) return;
    sortMode = value;
    save();
    notifyListeners();
  }

  void setIconSize(DesktopIconSize value) {
    if (iconSize == value) return;
    iconSize = value;
    save();
    notifyListeners();
  }

  void setAutoArrange(bool value) {
    if (autoArrange == value) return;
    autoArrange = value;
    save();
    notifyListeners();
  }

  void setHiddenIcons(bool value) {
    if (hiddenIcons == value) return;
    hiddenIcons = value;
    save();
    notifyListeners();
  }

  void reset() {
    sortMode = DesktopSortMode.name;
    iconSize = DesktopIconSize.medium;
    autoArrange = false;
    hiddenIcons = false;
    _loaded = false;
  }
}
