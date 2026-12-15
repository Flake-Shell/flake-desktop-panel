import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../services/desktop_icons_service.dart';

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
    _loadIcons();
  }

  Future<void> _loadIcons() async {
    final icons = await DesktopIconsService.getIcons();
    if (mounted) {
      setState(() => _icons = icons);
    }
  }

  void _handleTap(DesktopIcon icon) {
    setState(() => _selectedIcon = icon);
  }

  void _handleDoubleTap(DesktopIcon icon) async {
    if (icon.isDesktopFile) {
      await DesktopIconsService.launchApp(icon.path);
    } else {
      await DesktopIconsService.openFile(icon.path);
    }
    if (mounted) {
      setState(() => _selectedIcon = null);
    }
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

  const _DesktopIconItem({
    super.key,
    required this.icon,
    required this.isSelected,
    required this.onTap,
    required this.onDoubleTap,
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
