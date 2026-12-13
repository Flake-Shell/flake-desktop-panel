import 'package:flutter/services.dart';

/// Launches a terminal emulator with the desktop directory as cwd.
class TerminalService {
  static const MethodChannel _channel = MethodChannel(
    'flake_desktop_panel/terminal',
  );

  /// Open the default terminal emulator in the desktop directory.
  static Future<void> openTerminal() async {
    await _channel.invokeMethod('openTerminal');
  }
}
