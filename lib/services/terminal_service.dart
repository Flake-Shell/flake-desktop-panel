import 'package:flutter/services.dart';

/// Launches a terminal emulator in the desktop directory or a given one.
class TerminalService {
  static const MethodChannel _channel = MethodChannel(
    'flake_desktop_panel/terminal',
  );

  /// Open the default terminal emulator, in [directory] if given, or in the
  /// desktop directory otherwise.
  static Future<void> openTerminal({String? directory}) async {
    await _channel.invokeMethod('openTerminal', {'directory': directory});
  }
}
