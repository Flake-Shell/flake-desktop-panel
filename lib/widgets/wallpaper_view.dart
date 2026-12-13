import 'dart:io';

import 'package:material_ui/material_ui.dart';

/// Displays the wallpaper, fading from the previous one whenever it changes.
class WallpaperView extends StatefulWidget {
  /// The image to show, or null for the default background.
  final String? wallpaperPath;

  /// Changes with every wallpaper change, even if the path stays the same: a
  /// new image may have replaced the file.
  final int revision;

  const WallpaperView({super.key, this.wallpaperPath, this.revision = 0});

  static const fadeDuration = Duration(milliseconds: 800);

  @override
  State<WallpaperView> createState() => _WallpaperViewState();
}

class _WallpaperViewState extends State<WallpaperView> {
  /// Bottom to top. A wallpaper stays until the one above has faded in.
  final List<_Layer> _layers = [];

  @override
  void initState() {
    super.initState();
    _push();
  }

  @override
  void didUpdateWidget(WallpaperView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.wallpaperPath != oldWidget.wallpaperPath ||
        widget.revision != oldWidget.revision) {
      _push();
    }
  }

  void _push() {
    final path = widget.wallpaperPath;
    FileImage? image;
    if (path != null) {
      image = FileImage(File(path));
      // Read the file again: it may have been replaced.
      PaintingBinding.instance.imageCache.evict(image);
    }
    _layers.add(_Layer(image));
  }

  void _dropBelow(_Layer layer) {
    final index = _layers.indexOf(layer);
    if (index > 0) {
      setState(() => _layers.removeRange(0, index));
    }
  }

  Widget _buildLayer(_Layer layer) {
    Widget fadeIn(Widget child) =>
        _FadeIn(onEnd: () => _dropBelow(layer), child: child);

    final image = layer.image;
    if (image == null) return fadeIn(const _DefaultBackground());
    return Image(
      image: image,
      fit: BoxFit.cover,
      // Invisible until the image is decoded.
      frameBuilder: (context, child, frame, _) =>
          frame == null ? const SizedBox.expand() : fadeIn(child),
      errorBuilder: (context, error, stackTrace) {
        debugPrint('Failed to load the wallpaper: $error');
        return fadeIn(const _DefaultBackground());
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final layer in _layers)
          KeyedSubtree(key: ObjectKey(layer), child: _buildLayer(layer)),
      ],
    );
  }
}

class _Layer {
  final FileImage? image;

  _Layer(this.image);
}

class _FadeIn extends StatelessWidget {
  final VoidCallback onEnd;
  final Widget child;

  const _FadeIn({required this.onEnd, required this.child});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: WallpaperView.fadeDuration,
      curve: Curves.easeInOut,
      onEnd: onEnd,
      builder: (context, opacity, child) =>
          Opacity(opacity: opacity, child: child),
      child: SizedBox.expand(child: child),
    );
  }
}

class _DefaultBackground extends StatelessWidget {
  const _DefaultBackground();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1a1a2e), Color(0xFF16213e), Color(0xFF0f3460)],
        ),
      ),
    );
  }
}
