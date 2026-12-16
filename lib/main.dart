import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'l10n/app_localizations.dart';
import 'services/desktop_files.dart';
import 'services/desktop_icons_service.dart';
import 'services/desktop_undo.dart';
import 'services/desktop_view_settings.dart';
import 'services/terminal_service.dart';
import 'services/theme_service.dart';
import 'services/wallpaper_service.dart';
import 'widgets/desktop_icons.dart';
import 'widgets/desktop_menu.dart';
import 'widgets/wallpaper_view.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  DesktopViewSettings.instance.load();
  ThemeService.start();
  runWidget(const Screens());
}

/// Shows the app on every screen. Each one is a view that the native side adds
/// and removes with the monitor.
class Screens extends StatefulWidget {
  const Screens({super.key});

  @override
  State<Screens> createState() => _ScreensState();
}

class _ScreensState extends State<Screens> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Also called when a view is added or removed.
  @override
  void didChangeMetrics() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    return ViewCollection(
      views: [
        for (final view in dispatcher.views)
          // The implicit view is in a hidden window.
          if (view.viewId != dispatcher.implicitView?.viewId)
            View(
              view: view,
              child: FlakeShellApp(viewId: view.viewId),
            ),
      ],
    );
  }
}

class FlakeShellApp extends StatelessWidget {
  /// The view that shows this app.
  final int viewId;

  const FlakeShellApp({super.key, required this.viewId});

  static ThemeData _theme(PanelTheme panel, Brightness brightness) => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: panel.seedColor,
      brightness: brightness,
      dynamicSchemeVariant: panel.variant,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<PanelTheme>(
      valueListenable: ThemeService.theme,
      builder: (context, panel, _) => MaterialApp(
        title: 'FlakeShell Desktop Panel',
        debugShowCheckedModeBanner: false,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        // The system setting picks one of them.
        theme: _theme(panel, Brightness.light),
        darkTheme: _theme(panel, Brightness.dark),
        home: WallpaperScreen(viewId: viewId),
      ),
    );
  }
}

class WallpaperScreen extends StatefulWidget {
  /// The view that shows this screen.
  final int viewId;

  const WallpaperScreen({super.key, required this.viewId});

  @override
  State<WallpaperScreen> createState() => _WallpaperScreenState();
}

class _WallpaperScreenState extends State<WallpaperScreen>
    with WidgetsBindingObserver {
  String? _wallpaperPath;

  /// Counts the wallpapers. Zero until the first one is known.
  int _revision = 0;
  late final StreamSubscription<WallpaperChange> _subscription;

  /// Whether this is the primary screen (where desktop icons should appear).
  bool _isPrimaryScreen = false;
  final FocusNode _desktopFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    _subscription = WallpaperService.changes
        .where((change) => change.viewId == widget.viewId)
        .listen((change) => _show(change.path));
    _load();
    _checkPrimaryScreen();
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent || !_isPrimaryScreen) return false;
    final keyboard = HardwareKeyboard.instance;
    if (!keyboard.isControlPressed ||
        event.logicalKey != LogicalKeyboardKey.keyZ) {
      return false;
    }
    // Leave Ctrl+Z to dialogs and text fields.
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    final focus = FocusManager.instance.primaryFocus;
    if (focus?.context?.widget is EditableText) return false;
    _undo();
    return true;
  }

  // Also called when a monitor is added or removed.
  @override
  void didChangeMetrics() => _checkPrimaryScreen();

  Future<void> _checkPrimaryScreen() async {
    final primaryViewId = await DesktopIconsService.getPrimaryViewId();
    if (mounted) {
      setState(() {
        _isPrimaryScreen = widget.viewId == primaryViewId;
      });
    }
  }

  Future<void> _load() async {
    final path = await WallpaperService.getWallpaper(widget.viewId);
    // A change may have come first.
    if (mounted && _revision == 0) _show(path);
  }

  void _show(String? path) {
    setState(() {
      _wallpaperPath = path;
      _revision++;
    });
  }

  void _changeWallpaper() {
    final l10n = AppLocalizations.of(context);
    WallpaperService.pickWallpaper(
      viewId: widget.viewId,
      title: l10n.chooseWallpaper,
      filterName: l10n.images,
    );
  }

  void _openTerminal() {
    TerminalService.openTerminal();
  }

  Future<void> _newFolder(Offset position) async {
    final l10n = AppLocalizations.of(context);
    try {
      final directory = await DesktopIconsService.getDesktopDir();
      if (directory.isEmpty) return;
      final path = await DesktopFiles.createDirectory(directory, l10n.newFolder);
      DesktopIconsService.placeIconAt(path, position);
      DesktopUndo.push(() async {
        if (DesktopFiles.exists(path)) await DesktopFiles.deleteEntity(path);
        DesktopIconsService.refresh();
      });
      DesktopIconsService.refresh();
    } catch (error) {
      debugPrint('New folder failed: $error');
      if (!mounted) return;
      await _showError(_errorMessage(error));
    }
  }

  Future<void> _newDocument(
    String baseName,
    String extension,
    Offset position,
  ) async {
    try {
      final directory = await DesktopIconsService.getDesktopDir();
      if (directory.isEmpty) return;
      final path = await DesktopFiles.createFile(
        directory,
        '$baseName.$extension',
      );
      DesktopIconsService.placeIconAt(path, position);
      DesktopUndo.push(() async {
        if (DesktopFiles.exists(path)) await DesktopFiles.deleteEntity(path);
        DesktopIconsService.refresh();
      });
      DesktopIconsService.refresh();
    } catch (error) {
      debugPrint('New document failed: $error');
      if (!mounted) return;
      await _showError(_errorMessage(error));
    }
  }

  void _refreshDesktop() {
    DesktopIconsService.refresh();
  }

  Future<void> _paste() async {
    if (!DesktopClipboard.hasItems) return;
    try {
      final directory = await DesktopIconsService.getDesktopDir();
      if (directory.isEmpty) return;
      final cut = DesktopClipboard.isCut;
      final moves = await DesktopFiles.paste(
        paths: List.of(DesktopClipboard.paths),
        directory: directory,
        cut: cut,
      );
      if (moves.isNotEmpty) {
        DesktopUndo.push(() async {
          await DesktopFiles.undoPaste(moves, cut: cut);
          DesktopIconsService.refresh();
        });
      }
      if (cut) DesktopClipboard.clear();
      DesktopIconsService.refresh();
    } catch (error) {
      debugPrint('Paste failed: $error');
      if (!mounted) return;
      await _showError(_errorMessage(error));
    }
  }

  Future<void> _undo() async {
    if (!DesktopUndo.canUndo) return;
    try {
      await DesktopUndo.undo();
    } catch (error) {
      debugPrint('Undo failed: $error');
      if (!mounted) return;
      await _showError(_errorMessage(error));
    }
  }

  String _errorMessage(Object error) {
    if (error is FileSystemException) {
      return error.osError?.message ?? error.message;
    }
    return error.toString();
  }

  Future<void> _showError(String message) {
    final l10n = AppLocalizations.of(context);
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.operationFailed),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(MaterialLocalizations.of(context).okButtonLabel),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _desktopFocus.dispose();
    _subscription.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: DesktopMenu(
        onChangeWallpaper: _changeWallpaper,
        onOpenTerminal: _openTerminal,
        onPaste: _paste,
        onNewFolder: _newFolder,
        onNewDocument: _newDocument,
        onRefresh: _refreshDesktop,
        focusNode: _desktopFocus,
        child: Stack(
          children: [
            // Wallpaper layer
            _revision == 0
                ? const SizedBox.expand()
                : WallpaperView(wallpaperPath: _wallpaperPath, revision: _revision),
            // Desktop icons only on primary screen
            if (_isPrimaryScreen)
              DesktopIcons(viewId: widget.viewId, focusNode: _desktopFocus),
          ],
        ),
      ),
    );
  }
}
