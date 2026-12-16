import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../services/desktop_files.dart';

/// Opens the desktop context menu where [child] is right-clicked.
class DesktopMenu extends StatefulWidget {
  final VoidCallback onChangeWallpaper;
  final VoidCallback onOpenTerminal;
  final VoidCallback onPaste;
  final FocusNode? focusNode;
  final Widget child;

  const DesktopMenu({
    super.key,
    required this.onChangeWallpaper,
    required this.onOpenTerminal,
    required this.onPaste,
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

  Widget _buildMenu(BuildContext context, RawMenuOverlayInfo info) {
    final colors = Theme.of(context).colorScheme;
    return CustomSingleChildLayout(
      // Keeps the menu on the screen.
      delegate: DesktopTextSelectionToolbarLayoutDelegate(
        anchor: info.anchorRect.topLeft + (info.position ?? Offset.zero),
      ),
      child: TapRegion(
        groupId: info.tapRegionGroupId,
        onTapOutside: (_) => _menu.close(),
        child: FadeTransition(
          opacity: _expansion,
          // The Material 3 menu container.
          child: Material(
            color: colors.surfaceContainer,
            shadowColor: colors.shadow,
            elevation: 3,
            borderRadius: BorderRadius.circular(4),
            clipBehavior: Clip.hardEdge,
            child: SizeTransition(
              sizeFactor: _expansion,
              alignment: Alignment.topCenter,
              fixedCrossAxisSizeFactor: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 112),
                    child: IntrinsicWidth(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MenuItemButton(
                          leadingIcon: const Icon(Icons.paste),
                          onPressed: DesktopClipboard.hasItems
                              ? () {
                                  _menu.close();
                                  widget.onPaste();
                                }
                              : null,
                          child: Text(AppLocalizations.of(context).paste),
                        ),
                        const Divider(height: 1),
                        MenuItemButton(
                          leadingIcon: const Icon(Icons.terminal),
                          onPressed: () {
                            _menu.close();
                            widget.onOpenTerminal();
                          },
                          child: Text(AppLocalizations.of(context).openTerminal),
                        ),
                        MenuItemButton(
                          leadingIcon: const Icon(Icons.wallpaper),
                          onPressed: () {
                            _menu.close();
                            widget.onChangeWallpaper();
                          },
                          child: Text(AppLocalizations.of(context).changeWallpaper),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
