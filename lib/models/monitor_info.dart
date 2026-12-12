/// Represents a display monitor
class MonitorInfo {
  final int index;
  final String name;
  final int x;
  final int y;
  final int width;
  final int height;
  final bool isPrimary;

  const MonitorInfo({
    required this.index,
    required this.name,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.isPrimary,
  });

  @override
  String toString() {
    return 'MonitorInfo(index: $index, name: $name, pos: ($x, $y), size: ${width}x$height, primary: $isPrimary)';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MonitorInfo && other.index == index;
  }

  @override
  int get hashCode => index.hashCode;
}
