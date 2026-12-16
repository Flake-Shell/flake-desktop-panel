import 'dart:io';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flake_desktop_panel/main.dart';
import 'package:flake_desktop_panel/services/desktop_files.dart';
import 'package:flake_desktop_panel/services/desktop_icon_positions.dart';
import 'package:flake_desktop_panel/services/desktop_icons_service.dart';
import 'package:flake_desktop_panel/services/desktop_undo.dart';
import 'package:flake_desktop_panel/services/desktop_view_settings.dart';

const _wallpaperChannel = MethodChannel('flake_desktop_panel/wallpaper');
const _iconsChannel = MethodChannel('flake_desktop_panel/desktop_icons');
const _terminalChannel = MethodChannel('flake_desktop_panel/terminal');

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

Future<void> _pumpUntil(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 300; i++) {
    await tester.pump();
    if (condition()) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail('Timed out waiting for condition');
}

void main() {
  int primaryViewId = 1;
  final calls = <MethodCall>[];
  late Directory desktopDir;
  late Directory externalDir;
  late String desktopFile;
  late String notesFile;
  late String folderPath;
  late List<Map<String, dynamic>> icons;
  String? autoIncludePath;

  setUp(() {
    calls.clear();
    primaryViewId = 1;
    DesktopClipboard.clear();
    DesktopUndo.clear();
    DesktopFiles.trashDirectory = null;
    DesktopViewSettings.instance.reset();
    desktopDir = Directory.systemTemp.createTempSync('flake_desktop_test');
    externalDir = Directory.systemTemp.createTempSync('flake_external_test');
    DesktopIconPositions.storageDirectory = desktopDir.path;
    DesktopViewSettings.storageDirectory = desktopDir.path;
    autoIncludePath = null;
    desktopFile = '${desktopDir.path}/test.desktop';
    File(desktopFile).writeAsStringSync('[Desktop Entry]\nType=Application\n');
    notesFile = '${desktopDir.path}/notes.txt';
    File(notesFile).writeAsStringSync('hello');
    folderPath = '${desktopDir.path}/folder';
    Directory(folderPath).createSync();
    icons = [
      {
        'name': 'Flake Test App',
        'iconData': _png,
        'path': desktopFile,
        'isDesktopFile': true,
      },
      {
        'name': 'notes.txt',
        'iconData': null,
        'path': notesFile,
        'isDesktopFile': false,
      },
      {
        'name': 'folder',
        'iconData': null,
        'path': folderPath,
        'isDesktopFile': false,
      },
    ];

    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
      ..setMockMethodCallHandler(_wallpaperChannel, (call) async => null)
      ..setMockMethodCallHandler(_terminalChannel, (call) async {
        calls.add(call);
        return null;
      })
      ..setMockMethodCallHandler(_iconsChannel, (call) async {
        calls.add(call);
        switch (call.method) {
          case 'getPrimaryViewId':
            return primaryViewId;
          case 'getIcons':
            final result = List<Map<String, dynamic>>.of(icons);
            if (autoIncludePath != null &&
                Directory(autoIncludePath!).existsSync()) {
              result.add({
                'name': DesktopFiles.baseName(autoIncludePath!),
                'iconData': null,
                'path': autoIncludePath,
                'isDesktopFile': false,
              });
            }
            return result;
          case 'getDesktopDir':
            return desktopDir.path;
          case 'getApps':
            return [
              {'id': 'editor.desktop', 'name': 'Editor'},
              {'id': 'viewer.desktop', 'name': 'Viewer'},
            ];
          case 'properties':
            return {
              'name': 'notes.txt',
              'type': 'plain text document',
              'isDirectory': false,
              'size': 1024,
              'modified':
                  DateTime(2026, 12, 15, 10, 30).millisecondsSinceEpoch ~/ 1000,
            };
          default:
            return null;
        }
      });
  });

  tearDown(() {
    DesktopClipboard.clear();
    DesktopUndo.clear();
    DesktopViewSettings.instance.reset();
    DesktopViewSettings.storageDirectory = null;
    DesktopIconPositions.storageDirectory = null;
    if (desktopDir.existsSync()) {
      desktopDir.deleteSync(recursive: true);
    }
    if (externalDir.existsSync()) {
      externalDir.deleteSync(recursive: true);
    }
  });

  Future<void> openMenu(WidgetTester tester, String iconName) async {
    await tester.tap(find.text(iconName), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
  }

  Future<void> sendCtrlZ(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  Future<void> dropIcon(
    WidgetTester tester,
    String path,
    Offset position,
  ) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _iconsChannel.name,
      _iconsChannel.codec.encodeMethodCall(
        MethodCall('onIconDropped', {
          'path': path,
          'x': position.dx,
          'y': position.dy,
        }),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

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
      {'path': desktopFile},
    );

    await tester.tap(find.text('notes.txt'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('notes.txt'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'openFile').single.arguments,
      {'path': notesFile},
    );
  });

  testWidgets('right-clicking a file or folder opens its menu', (
    tester,
  ) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await openMenu(tester, 'notes.txt');
    for (final item in [
      'Open',
      'Open With Other Application',
      'Cut',
      'Copy',
      'Rename...',
      'Move to Trash',
      'Compress 1 file',
      'New Folder with 1 item',
      'Properties',
      'Show in Files',
      'Open in Terminal',
    ]) {
      expect(find.text(item), findsOneWidget, reason: item);
    }
    expect(find.text('Change wallpaper'), findsNothing);

    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();

    await openMenu(tester, 'folder');
    expect(find.text('Compress 1 folder'), findsOneWidget);
  });

  testWidgets('the open and open with actions', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await openMenu(tester, 'notes.txt');
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'openFile').single.arguments,
      {'path': notesFile},
    );

    await openMenu(tester, 'notes.txt');
    await tester.tap(find.text('Open With Other Application'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editor'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'getApps').single.arguments,
      {'path': notesFile},
    );
    expect(
      calls.where((call) => call.method == 'openWith').single.arguments,
      {'path': notesFile, 'appId': 'editor.desktop'},
    );
  });

  testWidgets('show in files and open in terminal', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await openMenu(tester, 'notes.txt');
    await tester.tap(find.text('Show in Files'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'openFile').single.arguments,
      {'path': desktopDir.path},
    );

    await openMenu(tester, 'folder');
    await tester.tap(find.text('Open in Terminal'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'openTerminal').last.arguments,
      {'directory': folderPath},
    );

    await openMenu(tester, 'notes.txt');
    await tester.tap(find.text('Open in Terminal'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'openTerminal').last.arguments,
      {'directory': desktopDir.path},
    );
  });

  testWidgets('rename renames the file and Ctrl+Z undoes it', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await openMenu(tester, 'notes.txt');
    await tester.tap(find.text('Rename...'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'renamed.txt');
    await tester.tap(find.widgetWithText(FilledButton, 'Rename...'));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => File('${desktopDir.path}/renamed.txt').existsSync(),
    );
    expect(File(notesFile).existsSync(), isFalse);

    await _pumpUntil(tester, () => DesktopUndo.canUndo);
    await sendCtrlZ(tester);
    await _pumpUntil(tester, () => File(notesFile).existsSync());
    expect(File('${desktopDir.path}/renamed.txt').existsSync(), isFalse);
  });

  testWidgets('new folder with item moves the item into the new folder', (
    tester,
  ) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await openMenu(tester, 'folder');
    await tester.tap(find.text('New Folder with 1 item'));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => Directory('${desktopDir.path}/New Folder/folder').existsSync(),
    );
    expect(
      Directory('${desktopDir.path}/New Folder/folder').existsSync(),
      isTrue,
    );
    expect(Directory(folderPath).existsSync(), isFalse);
  });

  testWidgets('compress creates a zip archive', (tester) async {
    if (Process.runSync('zip', ['-v']).exitCode != 0) return;
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await openMenu(tester, 'folder');
    await tester.tap(find.text('Compress 1 folder'));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => File('${desktopDir.path}/folder.zip').existsSync(),
    );
  });

  testWidgets('move to trash and properties', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    final before = calls.where((call) => call.method == 'getIcons').length;
    await openMenu(tester, 'notes.txt');
    await tester.tap(find.text('Move to Trash'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'trash').single.arguments,
      {'path': notesFile},
    );
    expect(
      calls.where((call) => call.method == 'getIcons').length,
      greaterThan(before),
    );

    await openMenu(tester, 'notes.txt');
    await tester.tap(find.text('Properties'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'properties').single.arguments,
      {'path': notesFile},
    );
    expect(find.text('plain text document'), findsOneWidget);
    expect(find.text('1.0 KB'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  });

  testWidgets('copy and cut paste through the desktop menu', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    // Nothing to paste yet.
    await tester.tapAt(const Offset(700, 500), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<MenuItemButton>(
            find.widgetWithText(MenuItemButton, 'Paste'),
          )
          .onPressed,
      isNull,
    );
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();

    await openMenu(tester, 'notes.txt');
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(DesktopClipboard.paths, [notesFile]);

    await tester.tapAt(const Offset(700, 500), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => File('${desktopDir.path}/notes (1).txt').existsSync(),
    );
    expect(File(notesFile).existsSync(), isTrue);

    await openMenu(tester, 'notes.txt');
    await tester.tap(find.text('Cut'));
    await tester.pumpAndSettle();
    expect(DesktopClipboard.isCut, isTrue);

    await tester.tapAt(const Offset(700, 500), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () =>
          File('${desktopDir.path}/notes (2).txt').existsSync() &&
          !DesktopClipboard.hasItems,
    );
    expect(File(notesFile).existsSync(), isFalse);
    expect(DesktopClipboard.hasItems, isFalse);
  });

  testWidgets('dropping an icon moves it to another grid cell', (
    tester,
  ) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    final notes = find.byKey(ValueKey(notesFile));
    expect(tester.getTopLeft(notes), const Offset(16, 116));

    await dropIcon(tester, notesFile, const Offset(166, 66));
    expect(tester.getTopLeft(notes), const Offset(116, 16));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    final saved = await tester.runAsync(DesktopIconPositions.load);
    expect(saved![notesFile], (column: 1, row: 0));
  });

  testWidgets('a drop is kept when the native drag ends right after', (
    tester,
  ) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    final notes = find.byKey(ValueKey(notesFile));
    expect(tester.getTopLeft(notes), const Offset(16, 116));

    final messenger = tester.binding.defaultBinaryMessenger;
    await messenger.handlePlatformMessage(
      _iconsChannel.name,
      _iconsChannel.codec.encodeMethodCall(
        MethodCall('onIconDropped', {
          'path': notesFile,
          'x': 166.0,
          'y': 66.0,
        }),
      ),
      (_) {},
    );
    await messenger.handlePlatformMessage(
      _iconsChannel.name,
      _iconsChannel.codec.encodeMethodCall(
        const MethodCall('onIconDragEnd'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(notes), const Offset(116, 16));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    final saved = await tester.runAsync(DesktopIconPositions.load);
    expect(saved![notesFile], (column: 1, row: 0));
  });

  testWidgets('dropping onto another icon swaps their positions', (
    tester,
  ) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    final notes = find.byKey(ValueKey(notesFile));
    final folder = find.byKey(ValueKey(folderPath));
    expect(tester.getTopLeft(notes), const Offset(16, 116));
    expect(tester.getTopLeft(folder), const Offset(16, 216));

    await dropIcon(tester, folderPath, const Offset(66, 166));

    expect(tester.getTopLeft(folder), const Offset(16, 116));
    expect(tester.getTopLeft(notes), const Offset(16, 216));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    final saved = await tester.runAsync(DesktopIconPositions.load);
    expect(saved![folderPath], (column: 0, row: 1));
    expect(saved[notesFile], (column: 0, row: 2));
  });

  testWidgets('dropping an icon onto a folder moves it inside', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    final notesIcon = icons.firstWhere((icon) => icon['path'] == notesFile);
    expect(
      tester.getTopLeft(find.byKey(ValueKey(folderPath))),
      const Offset(16, 216),
    );
    icons = icons.where((icon) => icon['path'] != notesFile).toList();
    await dropIcon(tester, notesFile, const Offset(66, 266));
    await _pumpUntil(
      tester,
      () =>
          File('$folderPath/notes.txt').existsSync() &&
          find.byKey(ValueKey(notesFile)).evaluate().isEmpty,
    );
    expect(File(notesFile).existsSync(), isFalse);
    expect(
      tester.getTopLeft(find.byKey(ValueKey(folderPath))),
      const Offset(16, 216),
    );
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    final saved = await tester.runAsync(DesktopIconPositions.load);
    expect(saved!.containsKey(notesFile), isFalse);

    await _pumpUntil(tester, () => DesktopUndo.canUndo);
    icons.add(notesIcon);
    await sendCtrlZ(tester);
    await _pumpUntil(
      tester,
      () =>
          File(notesFile).existsSync() &&
          find.byKey(ValueKey(notesFile)).evaluate().isNotEmpty,
    );
    expect(File('$folderPath/notes.txt').existsSync(), isFalse);
    expect(
      tester.getTopLeft(find.byKey(ValueKey(notesFile))),
      const Offset(16, 116),
    );
  });

  testWidgets('dragging an icon starts a native drag', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(ValueKey(notesFile))),
    );
    await gesture.moveBy(const Offset(50, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    final drag = calls.where((call) => call.method == 'startIconDrag').toList();
    expect(drag, isNotEmpty);
    final args = drag.single.arguments as Map;
    expect(args['path'], notesFile);
    expect((args['x'] as num).toDouble(), greaterThan(50));
    expect((args['y'] as num).toDouble(), greaterThan(100));
  });

  testWidgets('the view is reported to the native drag side', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    final layout = calls
        .where((call) => call.method == 'setIconLayout')
        .toList();
    expect(layout, isNotEmpty);
    expect(layout.last.arguments, {'viewId': 1});
  });

  testWidgets('saved positions are restored on start', (tester) async {
    await tester.runAsync(
      () => DesktopIconPositions.save({
        notesFile: (column: 2, row: 2),
        folderPath: (column: 1, row: 0),
      }),
    );
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(find.byKey(ValueKey(notesFile))),
      const Offset(216, 216),
    );
    expect(
      tester.getTopLeft(find.byKey(ValueKey(folderPath))),
      const Offset(116, 16),
    );
    // The unpositioned icon takes the first free cell.
    expect(
      tester.getTopLeft(find.byKey(ValueKey(desktopFile))),
      const Offset(16, 16),
    );
  });

  Future<void> externalDrop(
    WidgetTester tester,
    List<String> paths, {
    required bool cut,
  }) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _iconsChannel.name,
      _iconsChannel.codec.encodeMethodCall(
        MethodCall('onExternalDrop', {'paths': paths, 'cut': cut}),
      ),
      (_) {},
    );
    await tester.pump();
  }

  testWidgets('dropping files from another app moves them in and undoes it', (
    tester,
  ) async {
    final source = File('${externalDir.path}/dropped.txt')
      ..writeAsStringSync('drop');
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await externalDrop(tester, [source.path], cut: true);
    await _pumpUntil(
      tester,
      () => File('${desktopDir.path}/dropped.txt').existsSync(),
    );
    expect(source.existsSync(), isFalse);

    await _pumpUntil(tester, () => DesktopUndo.canUndo);
    await sendCtrlZ(tester);
    await _pumpUntil(tester, () => source.existsSync());
    expect(File('${desktopDir.path}/dropped.txt').existsSync(), isFalse);
  });

  testWidgets('copy drop from another app is undone by removing the copy', (
    tester,
  ) async {
    final source = File('${externalDir.path}/copied.txt')
      ..writeAsStringSync('copy');
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await externalDrop(tester, [source.path], cut: false);
    await _pumpUntil(
      tester,
      () => File('${desktopDir.path}/copied.txt').existsSync(),
    );
    expect(source.existsSync(), isTrue);

    await _pumpUntil(tester, () => DesktopUndo.canUndo);
    await sendCtrlZ(tester);
    await _pumpUntil(
      tester,
      () => !File('${desktopDir.path}/copied.txt').existsSync(),
    );
    expect(source.existsSync(), isTrue);
  });

  testWidgets('dragging on the desktop selects icons with a marquee', (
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

    final gesture = await tester.startGesture(const Offset(5, 5));
    await gesture.moveTo(const Offset(130, 210));
    await tester.pump();
    expect(find.byKey(const ValueKey('marquee-selection')), findsOneWidget);
    final marquee = tester.widget<DecoratedBox>(
      find.byKey(const ValueKey('marquee-selection')),
    );
    expect(
      (marquee.decoration as BoxDecoration).borderRadius,
      BorderRadius.circular(8),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(colorOf('Flake Test App'), isNotNull);
    expect(colorOf('notes.txt'), isNotNull);
    expect(colorOf('folder'), isNull);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('marquee-selection')), findsNothing);
    expect(colorOf('Flake Test App'), isNotNull);
    expect(colorOf('notes.txt'), isNotNull);
    expect(colorOf('folder'), isNull);

    // Clicking the empty desktop clears the selection.
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();
    expect(colorOf('Flake Test App'), isNull);
    expect(colorOf('notes.txt'), isNull);
  });

  Future<void> openDesktopMenu(WidgetTester tester) async {
    await tester.tapAt(const Offset(700, 500), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
  }

  testWidgets('the desktop menu offers the new actions', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await openDesktopMenu(tester);
    for (final item in [
      'New Folder',
      'New Document',
      'Sort By',
      'Icon Size',
      'Auto Arrange',
      'Hide Desktop Icons',
      'Refresh',
      'Paste',
      'Open in Terminal',
      'Change wallpaper',
    ]) {
      expect(find.text(item), findsOneWidget, reason: item);
    }
  });

  testWidgets('New Folder creates a folder and Ctrl+Z removes it', (
    tester,
  ) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await openDesktopMenu(tester);
    await tester.tap(find.text('New Folder'));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => Directory('${desktopDir.path}/New Folder').existsSync(),
    );
    await _pumpUntil(tester, () => DesktopUndo.canUndo);
    await sendCtrlZ(tester);
    await _pumpUntil(
      tester,
      () => !Directory('${desktopDir.path}/New Folder').existsSync(),
    );
  });

  testWidgets('new folder is placed at the clicked grid cell', (tester) async {
    final folderPath = '${desktopDir.path}/New Folder';
    autoIncludePath = folderPath;
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await openDesktopMenu(tester);
    await tester.tap(find.widgetWithText(MenuItemButton, 'New Folder'));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => Directory(folderPath).existsSync() && DesktopUndo.canUndo,
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(ValueKey(folderPath))),
      const Offset(616, 416),
    );
  });

  testWidgets('New Document submenu creates a text file and undoes it', (
    tester,
  ) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await openDesktopMenu(tester);
    await tester.tap(find.text('New Document'));
    await tester.pumpAndSettle();
    expect(find.text('New Text Document'), findsOneWidget);
    await tester.tap(find.text('New Text Document'));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => File('${desktopDir.path}/New Text Document.txt').existsSync(),
    );
    await _pumpUntil(tester, () => DesktopUndo.canUndo);
    await sendCtrlZ(tester);
    await _pumpUntil(
      tester,
      () => !File('${desktopDir.path}/New Text Document.txt').existsSync(),
    );
  });

  testWidgets('sorting by size reorders icons', (tester) async {
    final small = File('${desktopDir.path}/small.txt')
      ..writeAsStringSync('a');
    final medium = File('${desktopDir.path}/medium.txt')
      ..writeAsStringSync('a' * 20);
    final large = File('${desktopDir.path}/large.txt')
      ..writeAsStringSync('a' * 100);
    icons = [
      for (final file in [small, medium, large])
        {
          'name': DesktopFiles.baseName(file.path),
          'iconData': null,
          'path': file.path,
          'isDesktopFile': false,
        },
    ];
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await openDesktopMenu(tester);
    await tester.tap(find.text('Sort By'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Size'));
    await tester.pumpAndSettle();
    expect(DesktopViewSettings.instance.sortMode, DesktopSortMode.size);
    expect(
      tester.getTopLeft(find.byKey(ValueKey(small.path))),
      const Offset(16, 16),
    );
    expect(
      tester.getTopLeft(find.byKey(ValueKey(medium.path))),
      const Offset(16, 116),
    );
    expect(
      tester.getTopLeft(find.byKey(ValueKey(large.path))),
      const Offset(16, 216),
    );
  });

  testWidgets('icon size, hide icons and refresh work', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();
    final notes = find.byKey(ValueKey(notesFile));
    expect(tester.getTopLeft(notes), const Offset(16, 116));

    await openDesktopMenu(tester);
    await tester.tap(find.text('Icon Size'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Large Icons'));
    await tester.pumpAndSettle();
    expect(DesktopViewSettings.instance.iconSize, DesktopIconSize.large);
    expect(tester.getTopLeft(notes), const Offset(16, 140));

    await openDesktopMenu(tester);
    await tester.tap(find.text('Hide Desktop Icons'));
    await tester.pumpAndSettle();
    expect(find.text('notes.txt'), findsNothing);

    await openDesktopMenu(tester);
    await tester.tap(find.text('Show Desktop Icons'));
    await tester.pumpAndSettle();
    expect(find.text('notes.txt'), findsOneWidget);

    final before = calls.where((call) => call.method == 'getIcons').length;
    await openDesktopMenu(tester);
    await tester.tap(find.text('Refresh'));
    await tester.pumpAndSettle();
    expect(
      calls.where((call) => call.method == 'getIcons').length,
      greaterThan(before),
    );
  });

  testWidgets('auto arrange clears saved positions', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();
    final notes = find.byKey(ValueKey(notesFile));
    await dropIcon(tester, notesFile, const Offset(166, 66));
    expect(tester.getTopLeft(notes), const Offset(116, 16));

    await openDesktopMenu(tester);
    await tester.tap(find.text('Auto Arrange'));
    await tester.pumpAndSettle();
    expect(DesktopViewSettings.instance.autoArrange, isTrue);
    expect(tester.getTopLeft(notes), const Offset(16, 116));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    final saved = await tester.runAsync(DesktopIconPositions.load);
    expect(saved, isEmpty);
  });

  testWidgets('Delete moves the selected icon to trash', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await tester.tap(find.text('notes.txt'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();

    expect(
      calls.where((call) => call.method == 'trash').single.arguments,
      {'path': notesFile},
    );
  });

  testWidgets('Delete moves all icons selected with the marquee to trash', (
    tester,
  ) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(5, 5));
    await gesture.moveTo(const Offset(130, 210));
    await tester.pump(const Duration(milliseconds: 150));
    await gesture.up();
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.pumpAndSettle();

    final trashed = calls
        .where((call) => call.method == 'trash')
        .map((call) => (call.arguments as Map)['path'])
        .toList();
    expect(trashed, unorderedEquals([desktopFile, notesFile]));
  });

  testWidgets('removed icons fade out with an animation', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    icons = icons.where((icon) => icon['path'] != notesFile).toList();
    DesktopIconsService.refresh();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(ValueKey('exiting-$notesFile')), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(ValueKey('exiting-$notesFile')), findsNothing);
  });

  testWidgets('deleting an icon leaves other icons in place', (tester) async {
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();
    final folder = find.byKey(ValueKey(folderPath));
    expect(tester.getTopLeft(folder), const Offset(16, 216));

    icons = icons.where((icon) => icon['path'] != notesFile).toList();
    DesktopIconsService.refresh();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    expect(find.text('notes.txt'), findsNothing);
    expect(tester.getTopLeft(folder), const Offset(16, 216));
  });

  testWidgets('the file menu is translated', (tester) async {
    tester.platformDispatcher.localesTestValue = [const Locale('zh', 'CN')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(const FlakeShellApp(viewId: 1));
    await tester.pumpAndSettle();

    await openMenu(tester, 'notes.txt');
    expect(find.text('打开'), findsOneWidget);
    expect(find.text('剪切'), findsOneWidget);
    expect(find.text('重命名...'), findsOneWidget);
    expect(find.text('属性'), findsOneWidget);
  });
}
