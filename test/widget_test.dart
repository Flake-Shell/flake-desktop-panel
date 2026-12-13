import 'dart:io';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flake_desktop_panel/l10n/app_localizations.dart';
import 'package:flake_desktop_panel/main.dart';
import 'package:flake_desktop_panel/widgets/wallpaper_view.dart';

const _channel = MethodChannel('flake_desktop_panel/wallpaper');

// A 1x1 PNG.
final _png = [
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
  0x0a, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
];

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
  final wallpapers = <int, String>{};
  final picks = <Object?>[];

  setUp(() {
    wallpapers.clear();
    picks.clear();
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          if (call.method == 'getWallpaper') return wallpapers[call.arguments];
          expect(call.method, 'pickWallpaper');
          picks.add(call.arguments);
          return null;
        });
  });

  testWidgets('every screen has its own wallpaper', (tester) async {
    wallpapers.addAll({1: '/one.png', 2: '/two.png'});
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

    Finder on(int id, Finder finder) =>
        find.descendant(of: find.byKey(ValueKey(id)), matching: finder);
    String? path(int id) => tester
        .widget<WallpaperView>(on(id, find.byType(WallpaperView)))
        .wallpaperPath;
    expect([path(1), path(2)], ['/one.png', '/two.png']);

    await tester.tap(
      on(2, find.byType(WallpaperView)),
      buttons: kSecondaryButton,
      warnIfMissed: false, // The menu around it takes the click.
    );
    await tester.pumpAndSettle();
    expect(on(1, find.text('Change wallpaper')), findsNothing);
    await tester.tap(on(2, find.text('Change wallpaper')));
    await tester.pumpAndSettle();
    expect((picks.single as Map)['viewId'], 2);

    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(
        const MethodCall('onWallpaperChanged', {
          'viewId': 2,
          'path': '/new.png',
        }),
      ),
      null,
    );
    await tester.pumpAndSettle();
    expect([path(1), path(2)], ['/one.png', '/new.png']);
  });

  testWidgets('the context menu opens the file chooser', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 0));
    await tester.pumpAndSettle();
    expect(find.text('Change wallpaper'), findsNothing);

    await tester.tapAt(const Offset(300, 200), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change wallpaper'));
    await tester.pumpAndSettle();

    expect(find.text('Change wallpaper'), findsNothing);
    expect(picks.single, {
      'title': 'Choose a wallpaper',
      'filterName': 'Images',
      'viewId': 0,
    });
  });

  testWidgets('clicking elsewhere closes the context menu', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 0));
    await tester.tapAt(const Offset(300, 200), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Change wallpaper'), findsOneWidget);

    await tester.tapAt(const Offset(10, 500));
    await tester.pumpAndSettle();
    expect(find.text('Change wallpaper'), findsNothing);
  });

  testWidgets('the context menu opens and closes with an animation', (
    tester,
  ) async {
    // From the inside out: the item, the menu panel, the desktop.
    double height() => tester
        .getSize(
          find
              .ancestor(
                of: find.text('Change wallpaper'),
                matching: find.byType(Material),
              )
              .at(1),
        )
        .height;

    await tester.pumpWidget(const FlakeShellApp(viewId: 0));
    await tester.tapAt(const Offset(300, 200), buttons: kSecondaryButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final opening = height();
    await tester.pumpAndSettle();
    final open = height();
    expect(opening, lessThan(open));

    await tester.tapAt(const Offset(10, 500));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(height(), lessThan(open));
    await tester.pumpAndSettle();
    expect(find.text('Change wallpaper'), findsNothing);
  });

  testWidgets('a right-click elsewhere closes the context menu and opens it '
      'there', (tester) async {
    const first = Offset(300, 200);
    const second = Offset(100, 400);
    Rect menu() => tester.getRect(find.byType(SizeTransition).last);

    await tester.pumpWidget(const FlakeShellApp(viewId: 0));
    await tester.tapAt(first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    final open = menu();
    expect(open.topLeft, first);

    await tester.tapAt(second, buttons: kSecondaryButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(menu().topLeft, first);
    expect(menu().height, lessThan(open.height));

    await tester.pump(const Duration(milliseconds: 40));
    await tester.pump(const Duration(milliseconds: 20));
    expect(menu().topLeft, second);
    expect(menu().height, lessThan(open.height));

    await tester.pumpAndSettle();
    expect(menu(), second & open.size);
  });

  testWidgets('the last of several quick right-clicks wins', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 0));
    for (final x in const [100.0, 200.0, 300.0, 400.0]) {
      await tester.tapAt(Offset(x, 200), buttons: kSecondaryButton);
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
    expect(find.text('Change wallpaper'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byType(SizeTransition).last),
      const Offset(400, 200),
    );
  });

  testWidgets('the context menu stays on the screen', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 0));
    await tester.tapAt(const Offset(795, 595), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(
      tester.getBottomRight(find.byType(SizeTransition).last),
      const Offset(800, 600),
    );
  });

  testWidgets('the theme follows the system', (tester) async {
    Brightness brightness() =>
        Theme.of(tester.element(find.byType(Scaffold))).brightness;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpWidget(const FlakeShellApp(viewId: 0));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.light);

    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);
  });

  testWidgets('Escape closes the context menu', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 0));
    // Twice: the focus must come back for the second menu.
    for (var i = 0; i < 2; i++) {
      await tester.tapAt(const Offset(300, 200), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Change wallpaper'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Change wallpaper'), findsNothing);
    }
  });

  final languages = {
    const Locale('ar'): 'تغيير الخلفية',
    const Locale('en', 'GB'): 'Change wallpaper',
    const Locale('es', 'MX'): 'Cambiar fondo de pantalla',
    const Locale('fr', 'FR'): 'Changer le fond d’écran',
    const Locale('ja', 'JP'): '壁紙を変更',
    const Locale('ko', 'KR'): '배경화면 변경',
    const Locale('ru', 'RU'): 'Сменить обои',
    const Locale('zh', 'CN'): '更换壁纸',
    const Locale('zh', 'HK'): '更換牆紙',
    const Locale('de', 'DE'): 'Change wallpaper', // Not translated.
  };
  languages.forEach((locale, text) {
    testWidgets('the context menu is translated: $locale', (tester) async {
      tester.platformDispatcher.localesTestValue = [locale];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await tester.pumpWidget(const FlakeShellApp(viewId: 0));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(300, 200), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
    });
  });

  test('every language is supported', () {
    expect(AppLocalizations.supportedLocales.length, 9);
  });

  testWidgets('a new wallpaper fades in over the previous one', (tester) async {
    final dir = Directory.systemTemp.createTempSync('wallpaper_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/a.png')..writeAsBytesSync(_png);

    Future<void> show(int revision) async {
      await tester.pumpWidget(
        MaterialApp(
          home: WallpaperView(wallpaperPath: file.path, revision: revision),
        ),
      );
    }

    // Real I/O and decoding, then the frame that starts the fade.
    Future<void> load() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
    }

    double topOpacity() =>
        tester.widgetList<Opacity>(find.byType(Opacity)).last.opacity;

    await show(0);
    await load();
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(topOpacity(), 1);

    // The same path, as when the file was replaced.
    await show(1);
    expect(find.byType(Image), findsNWidgets(2));
    await load();
    await tester.pump(WallpaperView.fadeDuration ~/ 2);
    expect(find.byType(Image), findsNWidgets(2));
    expect(topOpacity(), allOf(greaterThan(0), lessThan(1)));

    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);
    expect(topOpacity(), 1);
  });
}
