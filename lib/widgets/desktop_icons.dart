import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../services/desktop_files.dart';
import '../services/desktop_icon_positions.dart';
import '../services/desktop_icons_service.dart';
import '../services/desktop_undo.dart';
import '../services/desktop_view_settings.dart';
import '../services/terminal_service.dart';
import 'desktop_menu_panel.dart';

enum _FileMenuAction {
  open,
  openWith,
  cut,
  copy,
  rename,
  moveToTrash,
  compress,
  newFolderWithItems,
  properties,
  showInFiles,
  openInTerminal,
}

class DesktopIcons extends StatefulWidget {
  /// The view that shows the icons.
  final int viewId;

  /// The desktop focus, restored after dialogs close so shortcuts keep working.
  final FocusNode? focusNode;

  const DesktopIcons({super.key, required this.viewId, this.focusNode});

  @override
  State<DesktopIcons> createState() => _DesktopIconsState();
}

class _DesktopIconsState extends State<DesktopIcons>
    with SingleTickerProviderStateMixin {
  static const double _padding = 16;

  DesktopIconSize get _iconSize => DesktopViewSettings.instance.iconSize;
  double get _cellWidth => _iconSize.cellSize;
  double get _cellHeight => _iconSize.cellSize;

  DesktopSortMode _appliedSortMode = DesktopViewSettings.instance.sortMode;

  List<DesktopIcon> _icons = [];
  final Set<String> _selectedPaths = {};
  final Map<String, ({DesktopIcon icon, IconPosition position})> _exitingIcons =
      {};
  Map<String, IconPosition> _lastPositions = {};
  final _gridKey = GlobalKey();
  Map<String, IconPosition> _savedPositions = {};
  late final StreamSubscription<IconDrop> _dropSubscription;
  late final StreamSubscription<void> _dragEndSubscription;
  late final StreamSubscription<ExternalDrop> _externalDropSubscription;
  late final StreamSubscription<IconPlacement> _placementSubscription;
  bool _reportedView = false;

  String? _draggingPath;
  int? _dragPointer;
  String? _dragPath;
  Offset? _dragStart;
  bool _dragStarted = false;
  bool _dragDropped = false;

  int? _marqueePointer;
  Offset? _marqueeStart;
  Rect? _marqueeRect;
  bool _marqueeActive = false;
  bool _marqueeAdditive = false;
  Set<String> _marqueeBaseSelection = {};
  late final AnimationController _marqueeController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
    reverseDuration: const Duration(milliseconds: 100),
  );
  late final CurvedAnimation _marqueeCurve = CurvedAnimation(
    parent: _marqueeController,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );
  late final Animation<double> _marqueeScale = Tween<double>(
    begin: 0.96,
    end: 1.0,
  ).animate(_marqueeCurve);

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    DesktopViewSettings.instance.addListener(_handleSettingsChanged);
    DesktopIconsService.revision.addListener(_handleRevision);
    _dropSubscription = DesktopIconsService.iconDrops.listen(_handleDrop);
    _dragEndSubscription = DesktopIconsService.iconDragEnds.listen((_) {
      if (!mounted) return;
      final dropped = _dragDropped;
      _dragDropped = false;
      setState(() => _draggingPath = null);
      // A move to another application removes the file from the desktop.
      if (!dropped) _loadIcons();
    });
    _externalDropSubscription =
        DesktopIconsService.externalDrops.listen(_handleExternalDrop);
    _placementSubscription =
        DesktopIconsService.iconPlacements.listen(_handlePlacement);
    _init();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    DesktopViewSettings.instance.removeListener(_handleSettingsChanged);
    DesktopIconsService.revision.removeListener(_handleRevision);
    _dropSubscription.cancel();
    _dragEndSubscription.cancel();
    _externalDropSubscription.cancel();
    _placementSubscription.cancel();
    _marqueeCurve.dispose();
    _marqueeController.dispose();
    super.dispose();
  }

  void _handleSettingsChanged() {
    final settings = DesktopViewSettings.instance;
    if (settings.hiddenIcons) {
      _selectedPaths.clear();
      _exitingIcons.clear();
    }
    if (settings.autoArrange && _savedPositions.isNotEmpty) {
      _savedPositions = {};
      DesktopIconPositions.save(_savedPositions);
    }
    if (settings.sortMode != _appliedSortMode) {
      _appliedSortMode = settings.sortMode;
      _savedPositions = {};
      DesktopIconPositions.save(_savedPositions);
      _loadIcons(preserveLayout: false);
    }
    if (mounted) setState(() {});
  }

  Future<void> _init() async {
    final positions = await DesktopIconPositions.load();
    if (!mounted) return;
    _savedPositions = positions;
    await _loadIcons();
  }

  void _handleRevision() {
    _loadIcons();
  }

  int _columnsFor(double width) =>
      math.max(1, ((width - _padding * 2) / _cellWidth).floor());

  int _rowsFor(double height) =>
      math.max(1, ((height - _padding * 2) / _cellHeight).floor());

  /// Places saved icons first, then fills the remaining cells in column order.
  Map<String, IconPosition> _resolvePositions(
    List<DesktopIcon> icons,
    int columns,
    int rows,
  ) {
    final result = <String, IconPosition>{};
    final occupied = <IconPosition>{};

    bool inBounds(IconPosition position) =>
        position.column >= 0 &&
        position.column < columns &&
        position.row >= 0 &&
        position.row < rows;

    if (!DesktopViewSettings.instance.autoArrange) {
      for (final icon in icons) {
        final saved = _savedPositions[icon.path];
        if (saved == null || !inBounds(saved) || occupied.contains(saved)) {
          continue;
        }
        result[icon.path] = saved;
        occupied.add(saved);
      }
    }

    final cells = <IconPosition>[
      for (var column = 0; column < columns; column++)
        for (var row = 0; row < rows; row++) (column: column, row: row),
    ];
    var cellIndex = 0;
    var overflow = 0;
    for (final icon in icons) {
      if (result.containsKey(icon.path)) continue;
      while (cellIndex < cells.length && occupied.contains(cells[cellIndex])) {
        cellIndex++;
      }
      if (cellIndex < cells.length) {
        final position = cells[cellIndex++];
        result[icon.path] = position;
        occupied.add(position);
      } else {
        // More icons than the screen holds: continue in extra columns.
        final position = (
          column: columns + overflow ~/ rows,
          row: overflow % rows,
        );
        overflow++;
        result[icon.path] = position;
        occupied.add(position);
      }
    }
    return result;
  }

  Future<void> _savePositions() async {
    await DesktopIconPositions.save(_savedPositions);
  }

  void _handleDrop(IconDrop drop) {
    _dragDropped = true;
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final columns = _columnsFor(box.size.width);
    final rows = _rowsFor(box.size.height);
    final column = math.min(
      columns - 1,
      math.max(0, ((drop.x - _padding) / _cellWidth).floor()),
    );
    final row = math.min(
      rows - 1,
      math.max(0, ((drop.y - _padding) / _cellHeight).floor()),
    );
    final target = (column: column, row: row);
    final positions = _resolvePositions(_icons, columns, rows);
    for (final icon in _icons) {
      if (icon.path == drop.path) continue;
      if (positions[icon.path] == target &&
          DesktopFiles.isDirectory(icon.path)) {
        _moveIntoFolder(drop.path, icon.path);
        return;
      }
    }
    _moveIconTo(drop.path, target);
  }

  bool _isSameOrInside(String path, String folder) {
    final base = folder.endsWith('/')
        ? folder.substring(0, folder.length - 1)
        : folder;
    return path == base || path.startsWith('$base/');
  }

  Future<void> _moveIntoFolder(String path, String folderPath) async {
    // A folder cannot be moved inside itself or one of its subfolders.
    if (DesktopFiles.isDirectory(path) &&
        _isSameOrInside(folderPath, path)) {
      return;
    }
    final savedPosition = _savedPositions[path] ?? _lastPositions[path];
    try {
      final moves = await DesktopFiles.paste(
        paths: [path],
        directory: folderPath,
        cut: true,
      );
      if (moves.isEmpty) return;
      DesktopUndo.push(() async {
        await DesktopFiles.undoPaste(moves, cut: true);
        if (!mounted) return;
        if (savedPosition != null) {
          final position = savedPosition;
          setState(() {
            _savedPositions[path] = position;
            _lastPositions[path] = position;
          });
        }
        await _loadIcons();
        await DesktopIconPositions.save(_savedPositions);
      });
      if (!mounted) return;
      await _loadIcons();
      await DesktopIconPositions.save(_savedPositions);
    } catch (error) {
      debugPrint('Move into folder failed: $error');
      if (!mounted) return;
      await _showError(_errorMessage(error));
    }
  }

  Future<void> _moveIconTo(String path, IconPosition target) async {
    if (DesktopViewSettings.instance.autoArrange) return;
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final columns = _columnsFor(box.size.width);
    final rows = _rowsFor(box.size.height);
    final positions = _resolvePositions(_icons, columns, rows);
    final current = positions[path];
    if (current == null || current == target) return;

    DesktopIcon? occupant;
    for (final other in _icons) {
      if (other.path == path) continue;
      if (positions[other.path] == target) {
        occupant = other;
        break;
      }
    }

    final previous = Map<String, IconPosition>.of(_savedPositions);
    setState(() {
      if (occupant != null) {
        _savedPositions[occupant.path] = current;
        _lastPositions[occupant.path] = current;
      }
      _savedPositions[path] = target;
      _lastPositions[path] = target;
    });
    await _savePositions();
    DesktopUndo.push(() async {
      if (!mounted) return;
      setState(() => _savedPositions = Map<String, IconPosition>.of(previous));
      await DesktopIconPositions.save(_savedPositions);
    });
  }

  String _errorMessage(Object error) {
    if (error is PlatformException) return error.message ?? error.code;
    if (error is FileSystemException) {
      return error.osError?.message ?? error.message;
    }
    return error.toString();
  }

  void _registerUndoPaste(List<FileMove> moves, {required bool cut}) {
    DesktopUndo.push(() async {
      await DesktopFiles.undoPaste(moves, cut: cut);
      DesktopIconsService.refresh();
    });
  }

  Future<void> _handleExternalDrop(ExternalDrop drop) async {
    final directory = await DesktopIconsService.getDesktopDir();
    if (!mounted || directory.isEmpty || drop.paths.isEmpty) return;
    try {
      final moves = await DesktopFiles.paste(
        paths: drop.paths,
        directory: directory,
        cut: drop.cut,
      );
      if (moves.isNotEmpty) {
        _registerUndoPaste(moves, cut: drop.cut);
      }
      DesktopIconsService.refresh();
    } catch (error) {
      debugPrint('External drop failed: $error');
      if (mounted) {
        await _showError(_errorMessage(error));
      }
    }
  }

  Future<void> _loadIcons({bool preserveLayout = true}) async {
    final icons = await DesktopIconsService.getIcons();
    if (!mounted) return;
    final paths = icons.map((icon) => icon.path).toSet();
    _savedPositions.removeWhere((path, _) => !paths.contains(path));
    _selectedPaths.retainAll(paths);
    final oldPositions = Map<String, IconPosition>.of(_lastPositions);
    var positionsChanged = false;
    if (preserveLayout &&
        !DesktopViewSettings.instance.autoArrange &&
        _icons.isNotEmpty) {
      // Keep the current layout when files are added or removed.
      for (final path in paths) {
        final oldPosition = oldPositions[path];
        if (oldPosition == null) continue;
        if (_savedPositions[path] != oldPosition) {
          _savedPositions[path] = oldPosition;
          positionsChanged = true;
        }
      }
    }
    final sorted = _sortIcons(icons);
    setState(() {
      for (final icon in _icons) {
        if (paths.contains(icon.path)) continue;
        final position = _lastPositions[icon.path];
        if (position != null) {
          _exitingIcons[icon.path] = (icon: icon, position: position);
        }
      }
      for (final path in paths) {
        _exitingIcons.remove(path);
      }
      _icons = sorted;
    });
    if (positionsChanged) {
      DesktopIconPositions.save(_savedPositions);
    }
  }

  List<DesktopIcon> _sortIcons(List<DesktopIcon> icons) {
    final mode = DesktopViewSettings.instance.sortMode;
    if (mode == DesktopSortMode.name) return icons;
    final result = List<DesktopIcon>.of(icons);
    int compareName(DesktopIcon a, DesktopIcon b) =>
        a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (mode == DesktopSortMode.size) {
      int sizeOf(DesktopIcon icon) {
        try {
          return FileStat.statSync(icon.path).size;
        } catch (_) {
          return 0;
        }
      }

      result.sort((a, b) {
        final c = sizeOf(a).compareTo(sizeOf(b));
        return c != 0 ? c : compareName(a, b);
      });
    } else if (mode == DesktopSortMode.type) {
      String typeOf(DesktopIcon icon) {
        if (DesktopFiles.isDirectory(icon.path)) return '';
        final name = DesktopFiles.baseName(icon.path);
        final dot = name.lastIndexOf('.');
        return dot > 0 ? name.substring(dot + 1).toLowerCase() : '';
      }

      result.sort((a, b) {
        final c = typeOf(a).compareTo(typeOf(b));
        return c != 0 ? c : compareName(a, b);
      });
    } else if (mode == DesktopSortMode.modified) {
      DateTime modifiedOf(DesktopIcon icon) {
        try {
          return FileStat.statSync(icon.path).modified;
        } catch (_) {
          return DateTime.fromMillisecondsSinceEpoch(0);
        }
      }

      result.sort((a, b) {
        final c = modifiedOf(a).compareTo(modifiedOf(b));
        return c != 0 ? c : compareName(a, b);
      });
    }
    return result;
  }

  void _handleTap(DesktopIcon icon) {
    setState(() {
      _selectedPaths
        ..clear()
        ..add(icon.path);
    });
  }

  Future<void> _openIcon(DesktopIcon icon) async {
    if (icon.isDesktopFile) {
      await DesktopIconsService.launchApp(icon.path);
    } else {
      await DesktopIconsService.openFile(icon.path);
    }
  }

  void _handleDoubleTap(DesktopIcon icon) async {
    await _openIcon(icon);
    if (mounted) {
      setState(() => _selectedPaths.clear());
    }
  }

  void _handleBackgroundPointerDown(PointerDownEvent event) {
    if ((event.buttons & kPrimaryButton) == 0) return;
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    final local =
        box != null ? box.globalToLocal(event.position) : event.position;
    _marqueePointer = event.pointer;
    _marqueeStart = local;
    _marqueeRect = null;
    _marqueeActive = false;
    _marqueeAdditive = HardwareKeyboard.instance.isControlPressed;
    _marqueeBaseSelection =
        _marqueeAdditive ? Set<String>.of(_selectedPaths) : <String>{};
  }

  void _handleBackgroundPointerMove(PointerMoveEvent event) {
    if (_marqueePointer != event.pointer) return;
    if ((event.buttons & kPrimaryButton) == 0) return;
    final start = _marqueeStart;
    if (start == null) return;
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final local = box.globalToLocal(event.position);
    if (!_marqueeActive) {
      if ((local - start).distance < 4) return;
      _marqueeActive = true;
      _marqueeController.forward(from: 0);
    }
    final rect = Rect.fromPoints(start, local);
    final columns = _columnsFor(box.size.width);
    final rows = _rowsFor(box.size.height);
    final positions = _resolvePositions(_icons, columns, rows);
    final selected = <String>{..._marqueeBaseSelection};
    for (final icon in _icons) {
      final position = positions[icon.path]!;
      final iconRect = Rect.fromLTWH(
        _padding + position.column * _cellWidth,
        _padding + position.row * _cellHeight,
        _cellWidth,
        _cellHeight,
      );
      if (iconRect.overlaps(rect)) {
        selected.add(icon.path);
      }
    }
    setState(() {
      _marqueeRect = rect;
      _selectedPaths
        ..clear()
        ..addAll(selected);
    });
  }

  void _handleBackgroundPointerEnd(PointerEvent event) {
    if (_marqueePointer != event.pointer) return;
    final wasActive = _marqueeActive;
    final additive = _marqueeAdditive;
    _marqueePointer = null;
    _marqueeStart = null;
    _marqueeBaseSelection = {};
    if (!mounted) return;
    if (wasActive) {
      setState(() => _marqueeActive = false);
      _marqueeController.reverse().whenComplete(() {
        if (!mounted || _marqueeActive) return;
        setState(() => _marqueeRect = null);
      });
      return;
    }
    setState(() {
      _marqueeRect = null;
      if (!additive) _selectedPaths.clear();
    });
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.delete) return false;
    if (!mounted || _selectedPaths.isEmpty) return false;
    if (DesktopViewSettings.instance.hiddenIcons) return false;
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    final focus = FocusManager.instance.primaryFocus;
    if (focus?.context?.widget is EditableText) return false;
    _trashPaths(List<String>.of(_selectedPaths));
    return true;
  }

  Future<void> _trashPaths(List<String> paths) async {
    if (paths.isEmpty) return;
    final trashed = <String>[];
    final savedPositions = <String, IconPosition>{};
    try {
      for (final path in paths) {
        await DesktopIconsService.trash(path);
        trashed.add(path);
        final saved = _savedPositions.remove(path);
        final position = _lastPositions[path] ?? saved;
        if (position != null) savedPositions[path] = position;
      }
    } catch (error) {
      debugPrint('Move to trash failed: $error');
      if (mounted) await _showError(_errorMessage(error));
    }
    if (trashed.isEmpty || !mounted) return;
    await _savePositions();
    setState(() {
      _selectedPaths.removeAll(trashed);
    });
    DesktopUndo.push(() async {
      for (final path in trashed) {
        await DesktopFiles.restoreFromTrash(path);
        final saved = savedPositions[path];
        if (saved != null) _savedPositions[path] = saved;
      }
      await DesktopIconPositions.save(_savedPositions);
      DesktopIconsService.refresh();
    });
    DesktopIconsService.refresh();
  }

  void _handlePlacement(IconPlacement placement) {
    if (!mounted || DesktopViewSettings.instance.autoArrange) return;
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final columns = _columnsFor(box.size.width);
    final rows = _rowsFor(box.size.height);
    final column = math.min(
      columns - 1,
      math.max(0, ((placement.position.dx - _padding) / _cellWidth).floor()),
    );
    final row = math.min(
      rows - 1,
      math.max(0, ((placement.position.dy - _padding) / _cellHeight).floor()),
    );
    final target = (column: column, row: row);
    final positions = _resolvePositions(_icons, columns, rows);
    final occupied = positions.entries.any(
      (entry) => entry.key != placement.path && entry.value == target,
    );
    if (occupied) return;
    setState(() {
      _savedPositions[placement.path] = target;
      _lastPositions[placement.path] = target;
    });
    DesktopIconPositions.save(_savedPositions);
  }

  Future<void> _showContextMenu(
    DesktopIcon icon,
    Offset globalPosition,
  ) async {
    setState(() {
      _selectedPaths
        ..clear()
        ..add(icon.path);
    });
    final l10n = AppLocalizations.of(context);
    final isFolder = DesktopFiles.isDirectory(icon.path);

    Widget item(_FileMenuAction action, IconData iconData, String label) =>
        MenuItemButton(
          leadingIcon: Icon(iconData),
          onPressed: () => Navigator.of(context).pop(action),
          child: Text(label),
        );

    final action = await showDesktopMenu<_FileMenuAction>(
      context: context,
      position: globalPosition,
      children: [
        item(_FileMenuAction.open, Icons.file_open, l10n.open),
        item(
          _FileMenuAction.openWith,
          Icons.apps,
          l10n.openWithOtherApp,
        ),
        const Divider(height: 1),
        item(_FileMenuAction.cut, Icons.content_cut, l10n.cut),
        item(_FileMenuAction.copy, Icons.content_copy, l10n.copy),
        item(
          _FileMenuAction.rename,
          Icons.drive_file_rename_outline,
          l10n.rename,
        ),
        const Divider(height: 1),
        item(
          _FileMenuAction.moveToTrash,
          Icons.delete_outline,
          l10n.moveToTrash,
        ),
        const Divider(height: 1),
        item(
          _FileMenuAction.compress,
          Icons.folder_zip,
          isFolder ? l10n.compressFolder : l10n.compressFile,
        ),
        item(
          _FileMenuAction.newFolderWithItems,
          Icons.create_new_folder_outlined,
          l10n.newFolderWithItems,
        ),
        const Divider(height: 1),
        item(_FileMenuAction.properties, Icons.info_outline, l10n.properties),
        const Divider(height: 1),
        item(
          _FileMenuAction.showInFiles,
          Icons.folder_open,
          l10n.showInFiles,
        ),
        item(
          _FileMenuAction.openInTerminal,
          Icons.terminal,
          l10n.openInTerminal,
        ),
      ],
    );
    if (!mounted) return;
    if (action == null) {
      widget.focusNode?.requestFocus();
      return;
    }
    await _runAction(action, icon, isFolder);
  }

  Future<void> _runAction(
    _FileMenuAction action,
    DesktopIcon icon,
    bool isFolder,
  ) async {
    final l10n = AppLocalizations.of(context);
    try {
      switch (action) {
        case _FileMenuAction.open:
          await _openIcon(icon);
          break;
        case _FileMenuAction.openWith:
          await _openWith(icon);
          break;
        case _FileMenuAction.cut:
          DesktopClipboard.cut([icon.path]);
          break;
        case _FileMenuAction.copy:
          DesktopClipboard.copy([icon.path]);
          break;
        case _FileMenuAction.rename:
          await _rename(icon);
          break;
        case _FileMenuAction.moveToTrash:
          await _trashPaths([icon.path]);
          break;
        case _FileMenuAction.compress:
          final archive = await DesktopFiles.compress(
            path: icon.path,
            directory: DesktopFiles.parentDir(icon.path),
            archiveName: DesktopFiles.archiveNameFor(
              icon.path,
              isDirectory: isFolder,
            ),
          );
          DesktopUndo.push(() async {
            await DesktopFiles.deleteEntity(archive);
            DesktopIconsService.refresh();
          });
          DesktopIconsService.refresh();
          break;
        case _FileMenuAction.newFolderWithItems:
          final result = await DesktopFiles.newFolderWithItems(
            directory: DesktopFiles.parentDir(icon.path),
            folderName: l10n.newFolder,
            itemPaths: [icon.path],
          );
          final folderSaved = _savedPositions.remove(icon.path);
          await _savePositions();
          DesktopUndo.push(() async {
            await DesktopFiles.undoNewFolderWithItems(
              result.folder,
              result.moves,
            );
            if (folderSaved != null) {
              _savedPositions[icon.path] = folderSaved;
              await DesktopIconPositions.save(_savedPositions);
            }
            DesktopIconsService.refresh();
          });
          DesktopIconsService.refresh();
          break;
        case _FileMenuAction.properties:
          await _showProperties(icon);
          break;
        case _FileMenuAction.showInFiles:
          await DesktopIconsService.openFile(DesktopFiles.parentDir(icon.path));
          break;
        case _FileMenuAction.openInTerminal:
          await TerminalService.openTerminal(
            directory: isFolder ? icon.path : DesktopFiles.parentDir(icon.path),
          );
          break;
      }
    } catch (error) {
      debugPrint('Desktop icon action failed: $error');
      if (!mounted) return;
      await _showError(_errorMessage(error));
    } finally {
      if (mounted) widget.focusNode?.requestFocus();
    }
  }

  Future<void> _openWith(DesktopIcon icon) async {
    final apps = await DesktopIconsService.getApps(icon.path);
    if (!mounted || apps.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    final selected = await showDialog<AppInfo>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.openWithOtherApp),
        children: [
          for (final app in apps)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, app),
              child: Row(
                children: [
                  const Icon(Icons.apps, size: 20),
                  const SizedBox(width: 12),
                  Expanded(child: Text(app.name)),
                ],
              ),
            ),
        ],
      ),
    );
    if (selected != null) {
      await DesktopIconsService.openWith(icon.path, selected.id);
    }
  }

  Future<void> _rename(DesktopIcon icon) async {
    final currentName = DesktopFiles.baseName(icon.path);
    final newName = await showDialog<String>(
      context: context,
      builder: (context) => _RenameDialog(initialName: currentName),
    );
    if (newName == null || !mounted) return;
    final trimmed = newName.trim();
    if (trimmed.isEmpty || trimmed == currentName) return;
    final oldPath = icon.path;
    final newPath = await DesktopFiles.rename(oldPath, trimmed);
    if (_selectedPaths.remove(oldPath)) _selectedPaths.add(newPath);
    final saved = _savedPositions.remove(oldPath);
    final position = _lastPositions[oldPath] ?? saved;
    if (position != null) {
      _savedPositions[newPath] = position;
      await _savePositions();
    }
    DesktopUndo.push(() async {
      final restored =
          await DesktopFiles.rename(newPath, DesktopFiles.baseName(oldPath));
      _savedPositions.remove(newPath);
      if (position != null) {
        _savedPositions[restored] = position;
      }
      await DesktopIconPositions.save(_savedPositions);
      DesktopIconsService.refresh();
    });
    DesktopIconsService.refresh();
  }

  Future<void> _showProperties(DesktopIcon icon) async {
    final properties = await DesktopIconsService.properties(icon.path);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => _PropertiesDialog(
        properties: properties,
        location: DesktopFiles.parentDir(icon.path),
      ),
    );
  }

  Future<void> _showError(String message) {
    return showDialog<void>(
      context: context,
      builder: (context) {
        final localizations = MaterialLocalizations.of(context);
        return AlertDialog(
          title: Text(AppLocalizations.of(context).operationFailed),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(localizations.okButtonLabel),
            ),
          ],
        );
      },
    );
  }

  void _handlePointerDown(PointerDownEvent event, DesktopIcon icon) {
    if ((event.buttons & kPrimaryButton) == 0) return;
    _dragPointer = event.pointer;
    _dragPath = icon.path;
    _dragStart = event.position;
    _dragStarted = false;
    _dragDropped = false;
  }

  void _handlePointerMove(PointerMoveEvent event, DesktopIcon icon) {
    if (_dragPointer != event.pointer ||
        _dragPath != icon.path ||
        _dragStarted ||
        (event.buttons & kPrimaryButton) == 0) {
      return;
    }
    final start = _dragStart;
    if (start == null) return;
    if ((event.position - start).distance < 8) return;
    _dragStarted = true;
    setState(() => _draggingPath = icon.path);
    _startNativeDrag(icon, event.position);
  }

  Future<void> _startNativeDrag(DesktopIcon icon, Offset position) async {
    final started = await DesktopIconsService.startIconDrag(
      icon.path,
      position.dx,
      position.dy,
    );
    if (!started && mounted) {
      setState(() => _draggingPath = null);
      _dragStarted = false;
    }
  }

  void _handlePointerEnd(PointerEvent event) {
    if (_dragPointer == event.pointer) {
      _dragPointer = null;
      _dragPath = null;
      _dragStart = null;
    }
  }

  Widget _buildIcon(DesktopIcon icon, IconPosition position) {
    return AnimatedPositioned(
      key: ValueKey('cell-${icon.path}'),
      left: _padding + position.column * _cellWidth,
      top: _padding + position.row * _cellHeight,
      width: _cellWidth,
      height: _cellHeight,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      child: Listener(
        onPointerDown: (event) => _handlePointerDown(event, icon),
        onPointerMove: (event) => _handlePointerMove(event, icon),
        onPointerUp: _handlePointerEnd,
        onPointerCancel: _handlePointerEnd,
        child: AnimatedOpacity(
          opacity: _draggingPath == icon.path ? 0.35 : 1,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: _IconAppear(
            child: _DesktopIconItem(
              key: ValueKey(icon.path),
              icon: icon,
              isSelected: _selectedPaths.contains(icon.path),
              onTap: () => _handleTap(icon),
              onDoubleTap: () => _handleDoubleTap(icon),
              onSecondaryTap: (globalPosition) =>
                  _showContextMenu(icon, globalPosition),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (DesktopViewSettings.instance.hiddenIcons) {
      return const SizedBox.expand();
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = _columnsFor(constraints.maxWidth);
        final rows = _rowsFor(constraints.maxHeight);
        final positions = _resolvePositions(_icons, columns, rows);
        _lastPositions = positions;
        if (!_reportedView) {
          _reportedView = true;
          final viewId = widget.viewId;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            DesktopIconsService.setIconLayout(viewId);
          });
        }

        return SizedBox.expand(
          child: Stack(
            key: _gridKey,
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _handleBackgroundPointerDown,
                  onPointerMove: _handleBackgroundPointerMove,
                  onPointerUp: _handleBackgroundPointerEnd,
                  onPointerCancel: _handleBackgroundPointerEnd,
                ),
              ),
              for (final icon in _icons)
                _buildIcon(icon, positions[icon.path]!),
              for (final ghost in _exitingIcons.values)
                Positioned(
                  key: ValueKey('exiting-${ghost.icon.path}'),
                  left: _padding + ghost.position.column * _cellWidth,
                  top: _padding + ghost.position.row * _cellHeight,
                  width: _cellWidth,
                  height: _cellHeight,
                  child: IgnorePointer(
                    child: _ExitingIcon(
                      key: ValueKey('exiting-icon-${ghost.icon.path}'),
                      icon: ghost.icon,
                      onDone: () {
                        if (!mounted) return;
                        setState(() {
                          _exitingIcons.remove(ghost.icon.path);
                        });
                      },
                    ),
                  ),
                ),
              if (_marqueeRect != null)
                Positioned.fromRect(
                  rect: _marqueeRect!,
                  child: IgnorePointer(
                    child: FadeTransition(
                      opacity: _marqueeCurve,
                      child: ScaleTransition(
                        scale: _marqueeScale,
                        child: DecoratedBox(
                          key: const ValueKey('marquee-selection'),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.7),
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _DesktopIconTile extends StatelessWidget {
  final DesktopIcon icon;
  final bool isSelected;
  final bool isHovered;

  const _DesktopIconTile({
    required this.icon,
    required this.isSelected,
    this.isHovered = false,
  });

  @override
  Widget build(BuildContext context) {
    final size = DesktopViewSettings.instance.iconSize;
    final iconSize = size.iconSize;
    final cellWidth = size.cellSize;
    final cellHeight = size.cellSize;

    Widget iconWidget;
    if (icon.iconData != null && icon.iconData!.isNotEmpty) {
      iconWidget = Image.memory(
        icon.iconData!,
        width: iconSize,
        height: iconSize,
        fit: BoxFit.contain,
        gaplessPlayback: true,
      );
    } else {
      iconWidget = Icon(
        icon.isDesktopFile ? Icons.apps : Icons.insert_drive_file,
        size: iconSize,
        color: Colors.white,
      );
    }

    return Padding(
      padding: const EdgeInsets.all(3),
      child: AnimatedContainer(
        width: cellWidth - 6,
        height: cellHeight - 6,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: isSelected
              ? Colors.white.withValues(alpha: 0.25)
              : isHovered
              ? Colors.white.withValues(alpha: 0.12)
              : null,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            iconWidget,
            const SizedBox(height: 2),
            Flexible(
              child: Text(
                icon.name,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: size.labelSize,
                  height: 1.1,
                  shadows: const [
                    Shadow(
                      color: Colors.black87,
                      blurRadius: 4,
                      offset: Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopIconItem extends StatefulWidget {
  final DesktopIcon icon;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;
  final ValueChanged<Offset> onSecondaryTap;

  const _DesktopIconItem({
    super.key,
    required this.icon,
    required this.isSelected,
    required this.onTap,
    required this.onDoubleTap,
    required this.onSecondaryTap,
  });

  @override
  State<_DesktopIconItem> createState() => _DesktopIconItemState();
}

class _DesktopIconItemState extends State<_DesktopIconItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final scale = widget.isSelected ? 1.04 : (_hovered ? 1.02 : 1.0);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        onSecondaryTapUp: (details) =>
            widget.onSecondaryTap(details.globalPosition),
        child: AnimatedScale(
          scale: scale,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
          child: _DesktopIconTile(
            icon: widget.icon,
            isSelected: widget.isSelected,
            isHovered: _hovered,
          ),
        ),
      ),
    );
  }
}

class _IconAppear extends StatefulWidget {
  final Widget child;

  const _IconAppear({required this.child});

  @override
  State<_IconAppear> createState() => _IconAppearState();
}

class _IconAppearState extends State<_IconAppear>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  late final Animation<double> _scale = Tween<double>(
    begin: 0.86,
    end: 1.0,
  ).animate(_curve);

  @override
  void initState() {
    super.initState();
    _controller.forward();
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curve,
      child: ScaleTransition(scale: _scale, child: widget.child),
    );
  }
}

class _ExitingIcon extends StatefulWidget {
  final DesktopIcon icon;
  final VoidCallback onDone;

  const _ExitingIcon({super.key, required this.icon, required this.onDone});

  @override
  State<_ExitingIcon> createState() => _ExitingIconState();
}

class _ExitingIconState extends State<_ExitingIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeInCubic,
  );
  late final Animation<double> _opacity = Tween<double>(
    begin: 1.0,
    end: 0.0,
  ).animate(_curve);
  late final Animation<double> _scale = Tween<double>(
    begin: 1.0,
    end: 0.86,
  ).animate(_curve);

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) widget.onDone();
    });
    _controller.forward();
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: ScaleTransition(
        scale: _scale,
        child: _DesktopIconTile(icon: widget.icon, isSelected: false),
      ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  final String initialName;

  const _RenameDialog({required this.initialName});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  )..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initialName.length,
    );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final localizations = MaterialLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.rename),
      content: TextField(
        controller: _controller,
        autofocus: true,
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(localizations.cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(l10n.rename),
        ),
      ],
    );
  }
}

class _PropertiesDialog extends StatelessWidget {
  final DesktopProperties properties;
  final String location;

  const _PropertiesDialog({required this.properties, required this.location});

  static String _formatSize(int bytes) {
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var size = bytes.toDouble();
    var unit = 0;
    while (size >= 1024 && unit < units.length - 1) {
      size /= 1024;
      unit++;
    }
    final value = unit == 0 ? size.toStringAsFixed(0) : size.toStringAsFixed(1);
    return '$value ${units[unit]}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final localizations = MaterialLocalizations.of(context);
    final theme = Theme.of(context);
    final modified = properties.modified;
    final time = localizations.formatTimeOfDay(
      TimeOfDay.fromDateTime(modified),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final rows = <(String, String)>[
      (l10n.propertiesName, properties.name),
      (l10n.propertiesLocation, location),
      (l10n.propertiesType, properties.type),
      if (!properties.isDirectory)
        (l10n.propertiesSize, _formatSize(properties.size)),
      (
        l10n.propertiesModified,
        '${localizations.formatMediumDate(modified)} $time',
      ),
    ];

    return AlertDialog(
      title: Text(l10n.properties),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 100,
                    child: Text(
                      label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(child: Text(value)),
                ],
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(localizations.okButtonLabel),
        ),
      ],
    );
  }
}
