import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../services/desktop_files.dart';
import '../services/desktop_icons_service.dart';
import '../services/terminal_service.dart';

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
  const DesktopIcons({super.key});

  @override
  State<DesktopIcons> createState() => _DesktopIconsState();
}

class _DesktopIconsState extends State<DesktopIcons> {
  static const double _padding = 16;
  static const double _cellWidth = 100;
  static const double _cellHeight = 100;

  List<DesktopIcon> _icons = [];
  DesktopIcon? _selectedIcon;

  @override
  void initState() {
    super.initState();
    DesktopIconsService.revision.addListener(_handleRevision);
    _loadIcons();
  }

  @override
  void dispose() {
    DesktopIconsService.revision.removeListener(_handleRevision);
    super.dispose();
  }

  void _handleRevision() {
    _loadIcons();
  }

  Future<void> _loadIcons() async {
    final icons = await DesktopIconsService.getIcons();
    if (!mounted) return;
    final selectedPath = _selectedIcon?.path;
    DesktopIcon? selected;
    if (selectedPath != null) {
      for (final icon in icons) {
        if (icon.path == selectedPath) {
          selected = icon;
          break;
        }
      }
    }
    setState(() {
      _icons = icons;
      _selectedIcon = selected;
    });
  }

  void _handleTap(DesktopIcon icon) {
    setState(() => _selectedIcon = icon);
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
      setState(() => _selectedIcon = null);
    }
  }

  Future<void> _showContextMenu(
    DesktopIcon icon,
    Offset globalPosition,
  ) async {
    setState(() => _selectedIcon = icon);
    final l10n = AppLocalizations.of(context);
    final isFolder = DesktopFiles.isDirectory(icon.path);
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;

    PopupMenuEntry<_FileMenuAction> item(
      _FileMenuAction action,
      IconData iconData,
      String label,
    ) => PopupMenuItem(
      value: action,
      height: 40,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(iconData, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );

    final action = await showMenu<_FileMenuAction>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
        Offset.zero & overlay.size,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      items: [
        item(_FileMenuAction.open, Icons.file_open, l10n.open),
        item(
          _FileMenuAction.openWith,
          Icons.apps,
          l10n.openWithOtherApp,
        ),
        const PopupMenuDivider(),
        item(_FileMenuAction.cut, Icons.content_cut, l10n.cut),
        item(_FileMenuAction.copy, Icons.content_copy, l10n.copy),
        item(
          _FileMenuAction.rename,
          Icons.drive_file_rename_outline,
          l10n.rename,
        ),
        const PopupMenuDivider(),
        item(
          _FileMenuAction.moveToTrash,
          Icons.delete_outline,
          l10n.moveToTrash,
        ),
        const PopupMenuDivider(),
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
        const PopupMenuDivider(),
        item(_FileMenuAction.properties, Icons.info_outline, l10n.properties),
        const PopupMenuDivider(),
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
    if (!mounted || action == null) return;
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
          await DesktopIconsService.trash(icon.path);
          DesktopIconsService.refresh();
          break;
        case _FileMenuAction.compress:
          await DesktopFiles.compress(
            path: icon.path,
            directory: DesktopFiles.parentDir(icon.path),
            archiveName: DesktopFiles.archiveNameFor(
              icon.path,
              isDirectory: isFolder,
            ),
          );
          DesktopIconsService.refresh();
          break;
        case _FileMenuAction.newFolderWithItems:
          await DesktopFiles.newFolderWithItems(
            directory: DesktopFiles.parentDir(icon.path),
            folderName: l10n.newFolder,
            itemPaths: [icon.path],
          );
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
      final message = error is PlatformException
          ? (error.message ?? error.code)
          : error is FileSystemException
          ? (error.osError?.message ?? error.message)
          : error.toString();
      await _showError(message);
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
    await DesktopFiles.rename(icon.path, trimmed);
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

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxHeight - _padding * 2;
        // Fill columns from top to bottom, like a traditional desktop.
        final perColumn = math.max(1, (available / _cellHeight).floor());
        final columns = <List<DesktopIcon>>[];
        for (var i = 0; i < _icons.length; i += perColumn) {
          columns.add(
            _icons.sublist(i, math.min(i + perColumn, _icons.length)),
          );
        }

        return Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.all(_padding),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final column in columns)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final icon in column)
                        _DesktopIconItem(
                          key: ValueKey(icon.path),
                          icon: icon,
                          isSelected: _selectedIcon == icon,
                          onTap: () => _handleTap(icon),
                          onDoubleTap: () => _handleDoubleTap(icon),
                          onSecondaryTap: (position) =>
                              _showContextMenu(icon, position),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DesktopIconItem extends StatelessWidget {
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
  Widget build(BuildContext context) {
    const iconSize = 64.0;
    const cellWidth = _DesktopIconsState._cellWidth;
    const cellHeight = _DesktopIconsState._cellHeight;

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

    return GestureDetector(
      onTap: onTap,
      onDoubleTap: onDoubleTap,
      onSecondaryTapUp: (details) => onSecondaryTap(details.globalPosition),
      child: Container(
        width: cellWidth,
        height: cellHeight,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: isSelected ? Colors.white.withValues(alpha: 0.25) : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            iconWidget,
            const SizedBox(height: 4),
            Flexible(
              child: Text(
                icon.name,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  shadows: [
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
