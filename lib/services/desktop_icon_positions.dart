import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// A cell in the desktop icon grid.
typedef IconPosition = ({int column, int row});

/// Grid positions of desktop icons, persisted as JSON in the config directory.
class DesktopIconPositions {
  /// Overridden in tests to use a temporary directory.
  static String? storageDirectory;

  static String get _filePath {
    final home = Platform.environment['HOME'] ?? '.';
    final directory =
        storageDirectory ?? '$home/.local/config/flake-desktop-panel';
    return '$directory/icon_positions.json';
  }

  static Future<Map<String, IconPosition>> load() async {
    try {
      final file = File(_filePath);
      if (!file.existsSync()) return {};
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) return {};
      final result = <String, IconPosition>{};
      decoded.forEach((key, value) {
        if (key is String &&
            value is List &&
            value.length == 2 &&
            value[0] is int &&
            value[1] is int) {
          result[key] = (column: value[0] as int, row: value[1] as int);
        }
      });
      return result;
    } catch (error) {
      debugPrint('Failed to load icon positions: $error');
      return {};
    }
  }

  static Future<void> save(Map<String, IconPosition> positions) async {
    try {
      final file = File(_filePath);
      file.parent.createSync(recursive: true);
      final encoded = <String, List<int>>{
        for (final entry in positions.entries)
          entry.key: [entry.value.column, entry.value.row],
      };
      file.writeAsStringSync(jsonEncode(encoded));
    } catch (error) {
      debugPrint('Failed to save icon positions: $error');
    }
  }
}
