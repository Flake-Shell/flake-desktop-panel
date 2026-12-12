import 'dart:io';
import 'package:flutter/services.dart';
import '../models/monitor_info.dart';

/// Service to detect and manage multiple monitors
class MonitorService {
  static const MethodChannel _channel = MethodChannel('flake_desktop_panel/monitors');

  /// Get list of all connected monitors
  static Future<List<MonitorInfo>> getMonitors() async {
    try {
      final List<dynamic> monitors = await _channel.invokeMethod('getMonitors');
      return monitors.map((m) {
        final map = Map<String, dynamic>.from(m);
        return MonitorInfo(
          index: map['index'] as int,
          name: map['name'] as String,
          x: map['x'] as int,
          y: map['y'] as int,
          width: map['width'] as int,
          height: map['height'] as int,
          isPrimary: map['isPrimary'] as bool,
        );
      }).toList();
    } catch (e) {
      print('Error getting monitors: $e');
      // Fallback: return single monitor
      return [
        const MonitorInfo(
          index: 0,
          name: 'Default',
          x: 0,
          y: 0,
          width: 1920,
          height: 1080,
          isPrimary: true,
        ),
      ];
    }
  }

  /// Get the monitor index from command line arguments
  static int getMonitorIndexFromArgs(List<String> args) {
    for (int i = 0; i < args.length - 1; i++) {
      if (args[i] == '--monitor' && int.tryParse(args[i + 1]) != null) {
        return int.parse(args[i + 1]);
      }
    }
    return 0; // Default to primary monitor
  }

  /// Launch instances for all monitors
  static Future<void> launchForAllMonitors(String executable) async {
    final monitors = await getMonitors();
    print('Found ${monitors.length} monitors');
    
    for (final monitor in monitors) {
      print('Launching for monitor ${monitor.index}: ${monitor.name}');
      await Process.start(
        executable,
        ['--monitor', '${monitor.index}'],
        mode: ProcessStartMode.detached,
      );
    }
  }
}
