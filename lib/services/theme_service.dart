import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The seed color and color scheme variant the desktop panel draws with.
@immutable
class PanelTheme {
  final Color seedColor;
  final DynamicSchemeVariant variant;

  const PanelTheme({
    this.seedColor = const Color(0xFF673AB7), // Colors.deepPurple
    this.variant = DynamicSchemeVariant.tonalSpot,
  });

  PanelTheme copyWith({Color? seedColor, DynamicSchemeVariant? variant}) =>
      PanelTheme(
        seedColor: seedColor ?? this.seedColor,
        variant: variant ?? this.variant,
      );
}

/// The theme of flake-personalization-manager, as read by the native side.
///
/// Never blocks: if the personalization manager does not exist, the defaults
/// simply stay.
class ThemeService {
  static const MethodChannel _channel = MethodChannel(
    'flake_desktop_panel/theme',
  );

  /// The current theme. Starts with the defaults until the manager answers.
  static final ValueNotifier<PanelTheme> theme = ValueNotifier(
    const PanelTheme(),
  );

  static bool _started = false;

  /// Listen for changes before asking the native side for the current values,
  /// so an update that arrives while fetching is not lost.
  static void start() {
    if (_started) return;
    _started = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onThemeChanged') {
        _apply(call.arguments as Map);
      }
    });
    unawaited(_fetch());
  }

  static Future<void> _fetch() async {
    try {
      final result = await _channel.invokeMethod<Map>('getTheme');
      if (result != null) _apply(result);
    } on PlatformException catch (e) {
      debugPrint('Failed to read the theme: ${e.message}');
    } on MissingPluginException {
      // The native side does not have the theme channel.
    }
  }

  static void _apply(Map args) {
    final seedColor = _parseSeedColor(args['seedColor']);
    final variant = _parseVariant(args['variant']);
    if (seedColor == null && variant == null) return;
    final next = theme.value.copyWith(seedColor: seedColor, variant: variant);
    if (next.seedColor == theme.value.seedColor &&
        next.variant == theme.value.variant) {
      return;
    }
    theme.value = next;
  }

  /// Parses "#RRGGBB" (or "#AARRGGBB") as returned by the manager.
  static Color? _parseSeedColor(Object? value) {
    if (value is! String) return null;
    var hex = value.trim();
    if (hex.startsWith('#')) hex = hex.substring(1);
    if (hex.length == 6) hex = 'FF$hex';
    if (hex.length != 8) return null;
    final argb = int.tryParse(hex, radix: 16);
    return argb == null ? null : Color(argb);
  }

  static DynamicSchemeVariant? _parseVariant(Object? value) {
    if (value is! String) return null;
    final name = value.toLowerCase().replaceAll(RegExp(r'[-_\s]'), '');
    return switch (name) {
      'tonalspot' => DynamicSchemeVariant.tonalSpot,
      'content' => DynamicSchemeVariant.content,
      'expressive' => DynamicSchemeVariant.expressive,
      'fidelity' => DynamicSchemeVariant.fidelity,
      'fruitsalad' => DynamicSchemeVariant.fruitSalad,
      'monochrome' => DynamicSchemeVariant.monochrome,
      'neutral' => DynamicSchemeVariant.neutral,
      'vibrant' => DynamicSchemeVariant.vibrant,
      'rainbow' => DynamicSchemeVariant.rainbow,
      _ => null,
    };
  }
}
