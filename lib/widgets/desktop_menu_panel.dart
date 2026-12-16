import 'package:material_ui/material_ui.dart';

/// The shared animated surface used by desktop context menus.
class DesktopMenuPanel extends StatelessWidget {
  final Animation<double> expansion;
  final List<Widget> children;

  const DesktopMenuPanel({
    super.key,
    required this.expansion,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FadeTransition(
      opacity: expansion,
      // The Material 3 menu container.
      child: Material(
        color: colors.surfaceContainer,
        shadowColor: colors.shadow,
        elevation: 3,
        borderRadius: BorderRadius.circular(4),
        clipBehavior: Clip.hardEdge,
        child: SizeTransition(
          sizeFactor: expansion,
          alignment: Alignment.topCenter,
          fixedCrossAxisSizeFactor: 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 112),
              child: IntrinsicWidth(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: children,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows a context menu at [position] with the desktop menu style.
Future<T?> showDesktopMenu<T>({
  required BuildContext context,
  required Offset position,
  required List<Widget> children,
}) {
  return Navigator.of(context).push(
    _DesktopMenuRoute<T>(position: position, children: children),
  );
}

class _DesktopMenuRoute<T> extends PopupRoute<T> {
  _DesktopMenuRoute({required this.position, required this.children});

  final Offset position;
  final List<Widget> children;

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Dismiss';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 120);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 75);

  @override
  bool get maintainState => false;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Easing.standardDecelerate,
      reverseCurve: Easing.standardAccelerate,
    );
    return CustomSingleChildLayout(
      // Keeps the menu on the screen.
      delegate: DesktopTextSelectionToolbarLayoutDelegate(anchor: position),
      child: DesktopMenuPanel(expansion: curved, children: children),
    );
  }
}
