import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flake_desktop_panel/main.dart';

const _wallpaperChannel = MethodChannel('flake_desktop_panel/wallpaper');
const _iconsChannel = MethodChannel('flake_desktop_panel/desktop_icons');

// A 1x1 PNG.
final _png = Uint8List.fromList([
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
  0x0a, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
]);

/// Another screen. Only one view can render in tests.
class _FakeView extends TestFlutterView {
  _FakeView(TestFlutterView view, this.viewId)
    : super(
        view: view,
        platformDispatcher: view.platformDispatcher,
        display: view.display,
      );

  @override
  final int viewId;

  @override
  void render(Scene scene, {Size? size}) {}

  @override
  void updateSemantics(SemanticsUpdate update) {}
}

void main() {
  int primaryViewId = 1;
  final calls = <MethodCall>[];
  final icons = [
    {
      'name': 'Flake Test App',
      'iconData': _png,
      'path': '/home/user/Desktop/test.desktop',
      'isDesktopFile': true,
    },
    {
      'name': 'notes.txt',
      'iconData': null,
      'path': '/home/user/Desktop/notes.txt',
      'isDesktopFile': false,
    },
  ];

  setUp(() {
    calls.clear();
    primaryViewId = 1;
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
      ..setMockMethodCallHandler(_wallpaperChannel, (call) async => null)
      ..setMockMethodCallHandler(_iconsChannel, (call) async {
        calls.add(call);
        if (call.method == 'getPrimaryViewId') return primaryViewId;
        if (call.method == 'getIcons') return icons;
        return null;
      });
  });

  testWidgets('desktop icons show only on the primary screen', (tester) async {
    await tester.pumpWidget(
      wrapWithView: false,
      ViewCollection(
        views: [
          for (final id in const [1, 2])
            View(
              view: _FakeView(tester.view, id),
              child: FlakeShellApp(key: ValueKey(id), viewId: id),
            ),
        ],
      ),
    );
    await tester.pumpAndSettle();

    Finder on(int id, String text) =>
        find.descendant(of: find.byKey(ValueKey(id)), matching: find.text(text));
    expect(on(1, 'Flake Test App'), findsOneWidget);
    expect(on(1, 'notes.txt'), findsOneWidget);
    expect(on(2, 'Flake Test App'), findsNothing);
    expect(on(2, 'notes.txt'), findsNothing);
  });

  testWidgets('tapping selects an icon and double tapping launches it', (
    tester,
  ) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    Color? colorOf(String name) {
      final container = tester.widget<Container>(
        find
            .ancestor(of: find.text(name), matching: find.byType(Container))
            .first,
      );
      return (container.decoration as BoxDecoration?)?.color;
    }

    expect(colorOf('Flake Test App'), isNull);

    await tester.tap(find.text('Flake Test App'));
    // The tap waits for the double tap timeout before it counts.
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(colorOf('Flake Test App'), isNotNull);
    expect(colorOf('notes.txt'), isNull);

    await tester.tap(find.text('Flake Test App'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Flake Test App'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'launchApp').single.arguments,
      {'path': '/home/user/Desktop/test.desktop'},
    );

    await tester.tap(find.text('notes.txt'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('notes.txt'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'openFile').single.arguments,
      {'path': '/home/user/Desktop/notes.txt'},
    );
  });
}
