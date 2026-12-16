import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../services/desktop_files.dart';
import '../services/desktop_view_settings.dart';
import 'desktop_menu_panel.dart';

/// Opens the desktop context menu where [child] is right-clicked.
class DesktopMenu extends StatefulWidget {
  final VoidCallback onChangeWallpaper;
  final VoidCallback onOpenTerminal;
  final VoidCallback onPaste;
  final void Function(Offset position) onNewFolder;
  final void Function(String baseName, String extension, Offset position)
  onNewDocument;
  final VoidCallback onRefresh;
  final FocusNode? focusNode;
  final Widget child;

  const DesktopMenu({
    super.key,
    required this.onChangeWallpaper,
    required this.onOpenTerminal,
    required this.onPaste,
    required this.onNewFolder,
    required this.onNewDocument,
    required this.onRefresh,
    this.focusNode,
    required this.child,
  });

  @override
  State<DesktopMenu> createState() => _DesktopMenuState();
}

class _DesktopMenuState extends State<DesktopMenu>
    with SingleTickerProviderStateMixin {
  final _menu = MenuController();
  final _internalFocus = FocusNode();
  FocusNode get _focus => widget.focusNode ?? _internalFocus;
  late final AppLifecycleListener _lifecycle;

  // MenuAnchor can animate too, but its 500 ms are fixed.
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 120),
    reverseDuration: const Duration(milliseconds: 75),
  );
  late final _expansion = CurvedAnimation(
    parent: _animation,
    curve: Easing.standardDecelerate,
    reverseCurve: Easing.standardAccelerate,
  );

  @override
  void initState() {
    super.initState();
    // The desktop loses the focus when another window is clicked.
    _lifecycle = AppLifecycleListener(onInactive: _menu.close);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    if (widget.focusNode == null) _internalFocus.dispose();
    _expansion.dispose();
    _animation.dispose();
    super.dispose();
  }

  void _handleOpen(Offset? position, VoidCallback showOverlay) {
    void expand() {
      // For Escape: the focus may be on another screen.
      _focus.requestFocus();
      showOverlay();
      _animation.forward(from: 0);
    }

    if (_menu.isOpen) {
      // Collapse at the old position first. A later request cancels this one.
      _animation.reverse().whenComplete(expand);
    } else {
      expand();
    }
  }

  void _handleClose(VoidCallback hideOverlay) {
    _animation.reverse().whenComplete(hideOverlay);
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _menu.close},
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        child: RawMenuAnchor(
          controller: _menu,
          onOpenRequested: _handleOpen,
          onCloseRequested: _handleClose,
          overlayBuilder: _buildMenu,
          child: Listener(
            onPointerDown: (_) => _focus.requestFocus(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _menu.close,
              onSecondaryTapUp: (details) =>
                  _menu.open(position: details.localPosition),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }

  Future<T?> _showSubmenu<T>(
    BuildContext itemContext,
    List<PopupMenuEntry<T>> items,
  ) {
    final box = itemContext.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return Future.value(null);
    final offset = box.localToGlobal(Offset.zero, ancestor: overlay);
    return showMenu<T>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(offset.dx + box.size.width, offset.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      color: Theme.of(context).colorScheme.surfaceContainer,
      elevation: 3,
      items: items,
    );
  }

  PopupMenuItem<T> _choiceItem<T>(T value, String label, bool checked) {
    return PopupMenuItem<T>(
      value: value,
      height: 40,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 18,
            child: checked ? const Icon(Icons.check, size: 18) : null,
          ),
          const SizedBox(width: 8),
          Text(label),
        ],
      ),
    );
  }

  PopupMenuItem<String> _actionItem(String value, String label) {
    return PopupMenuItem<String>(
      value: value,
      height: 40,
      child: Text(label),
    );
  }

  Widget _submenuButton({
    required IconData icon,
    required String label,
    required Future<void> Function(BuildContext itemContext) onPressed,
  }) {
    return Builder(
      builder: (itemContext) => MenuItemButton(
        leadingIcon: Icon(icon),
        trailingIcon: const Icon(Icons.chevron_right),
        onPressed: () => onPressed(itemContext),
        child: Text(label),
      ),
    );
  }

  Widget _buildMenu(BuildContext context, RawMenuOverlayInfo info) {
    final l10n = AppLocalizations.of(context);
    final settings = DesktopViewSettings.instance;
    final menuPosition = info.anchorRect.topLeft + (info.position ?? Offset.zero);
    return CustomSingleChildLayout(
      // Keeps the menu on the screen.
      delegate: DesktopTextSelectionToolbarLayoutDelegate(
        anchor: menuPosition,
      ),
      child: TapRegion(
        groupId: info.tapRegionGroupId,
        onTapOutside: (_) => _menu.close(),
        child: DesktopMenuPanel(
          expansion: _expansion,
          children: [
            MenuItemButton(
              leadingIcon: const Icon(Icons.create_new_folder_outlined),
              onPressed: () {
                _menu.close();
                widget.onNewFolder(menuPosition);
              },
              child: Text(l10n.newFolder),
            ),
            _submenuButton(
              icon: Icons.note_add_outlined,
              label: l10n.newDocument,
              onPressed: (itemContext) async {
                final choice = await _showSubmenu<String>(
                  itemContext,
                  [
                    _actionItem('txt', l10n.newTextDocument),
                    _actionItem('md', l10n.newMarkdownDocument),
                  ],
                );
                _menu.close();
                if (choice == 'txt') {
                  widget.onNewDocument(
                    l10n.newTextDocument,
                    'txt',
                    menuPosition,
                  );
                } else if (choice == 'md') {
                  widget.onNewDocument(
                    l10n.newMarkdownDocument,
                    'md',
                    menuPosition,
                  );
                }
              },
            ),
            _submenuButton(
              icon: Icons.sort,
              label: l10n.sortBy,
              onPressed: (itemContext) async {
                final choice = await _showSubmenu<DesktopSortMode>(
                  itemContext,
                  [
                    _choiceItem(
                      DesktopSortMode.name,
                      l10n.sortByName,
                      settings.sortMode == DesktopSortMode.name,
                    ),
                    _choiceItem(
                      DesktopSortMode.size,
                      l10n.sortBySize,
                      settings.sortMode == DesktopSortMode.size,
                    ),
                    _choiceItem(
                      DesktopSortMode.type,
                      l10n.sortByType,
                      settings.sortMode == DesktopSortMode.type,
                    ),
                    _choiceItem(
                      DesktopSortMode.modified,
                      l10n.sortByModified,
                      settings.sortMode == DesktopSortMode.modified,
                    ),
                  ],
                );
                _menu.close();
                if (choice != null) settings.setSortMode(choice);
              },
            ),
            _submenuButton(
              icon: Icons.grid_view,
              label: l10n.iconSize,
              onPressed: (itemContext) async {
                final choice = await _showSubmenu<DesktopIconSize>(
                  itemContext,
                  [
                    _choiceItem(
                      DesktopIconSize.small,
                      l10n.iconSizeSmall,
                      settings.iconSize == DesktopIconSize.small,
                    ),
                    _choiceItem(
                      DesktopIconSize.medium,
                      l10n.iconSizeMedium,
                      settings.iconSize == DesktopIconSize.medium,
                    ),
                    _choiceItem(
                      DesktopIconSize.large,
                      l10n.iconSizeLarge,
                      settings.iconSize == DesktopIconSize.large,
                    ),
                  ],
                );
                _menu.close();
                if (choice != null) settings.setIconSize(choice);
              },
            ),
            MenuItemButton(
              leadingIcon: const Icon(Icons.grid_on),
              trailingIcon: settings.autoArrange
                  ? const Icon(Icons.check, size: 18)
                  : null,
              onPressed: () {
                _menu.close();
                settings.setAutoArrange(!settings.autoArrange);
              },
              child: Text(l10n.autoArrange),
            ),
            MenuItemButton(
              leadingIcon: Icon(
                settings.hiddenIcons
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
              onPressed: () {
                _menu.close();
                settings.setHiddenIcons(!settings.hiddenIcons);
              },
              child: Text(
                settings.hiddenIcons
                    ? l10n.showDesktopIcons
                    : l10n.hideDesktopIcons,
              ),
            ),
            const Divider(height: 1),
            MenuItemButton(
              leadingIcon: const Icon(Icons.refresh),
              onPressed: () {
                _menu.close();
                widget.onRefresh();
              },
              child: Text(l10n.refresh),
            ),
            const Divider(height: 1),
            MenuItemButton(
              leadingIcon: const Icon(Icons.paste),
              onPressed: DesktopClipboard.hasItems
                  ? () {
                      _menu.close();
                      widget.onPaste();
                    }
                  : null,
              child: Text(l10n.paste),
            ),
            MenuItemButton(
              leadingIcon: const Icon(Icons.terminal),
              onPressed: () {
                _menu.close();
                widget.onOpenTerminal();
              },
              child: Text(l10n.openInTerminal),
            ),
            const Divider(height: 1),
            MenuItemButton(
              leadingIcon: const Icon(Icons.wallpaper),
              onPressed: () {
                _menu.close();
                widget.onChangeWallpaper();
              },
              child: Text(l10n.changeWallpaper),
            ),
          ],
        ),
      ),
    );
  }
}
