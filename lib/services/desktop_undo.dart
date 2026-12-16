/// A stack of undoable desktop actions.
class DesktopUndo {
  static final List<Future<void> Function()> _actions = [];
  static const int _maxActions = 50;

  static bool get canUndo => _actions.isNotEmpty;

  static void push(Future<void> Function() action) {
    _actions.add(action);
    if (_actions.length > _maxActions) _actions.removeAt(0);
  }

  static Future<void> undo() async {
    if (_actions.isEmpty) return;
    final action = _actions.removeLast();
    await action();
  }

  static void clear() {
    _actions.clear();
  }
}
