import 'dart:io';
import '../lib/services/monitor_service.dart';

/// Launcher script to start FlakeShell on all monitors
/// Usage: dart bin/launcher.dart
void main(List<String> args) async {
  print('FlakeShell Launcher');
  print('===================');

  final executable = 'build/linux/x64/debug/bundle/flake-desktop-panel';
  if (!File(executable).existsSync()) {
    print('Error: Executable not found at $executable');
    print('Please run: flutter build linux');
    exit(1);
  }

  final monitors = await MonitorService.getMonitors();
  print('Found ${monitors.length} monitor(s):');
  for (final monitor in monitors) {
    print('  - ${monitor.name} (${monitor.width}x${monitor.height}) at (${monitor.x}, ${monitor.y})');
  }

  for (final monitor in monitors) {
    print('\nLaunching FlakeShell for monitor ${monitor.index}...');
    try {
      await Process.start(
        executable,
        ['--monitor', '${monitor.index}'],
        mode: ProcessStartMode.detached,
      );
      print('  ✓ Launched successfully');
    } catch (e) {
      print('  ✗ Failed to launch: $e');
    }
  }

  print('\nAll instances launched. Press Ctrl+C to stop.');
}
