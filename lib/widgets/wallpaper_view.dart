import 'dart:io';
import 'package:material_ui/material_ui.dart';

/// Widget to display wallpaper image
class WallpaperView extends StatelessWidget {
  final String? wallpaperPath;

  const WallpaperView({super.key, this.wallpaperPath});

  @override
  Widget build(BuildContext context) {
    // If no wallpaper path provided, show gradient background
    if (wallpaperPath == null || !File(wallpaperPath!).existsSync()) {
      return Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF1a1a2e),
              Color(0xFF16213e),
              Color(0xFF0f3460),
            ],
          ),
        ),
      );
    }

    return Image.file(
      File(wallpaperPath!),
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      errorBuilder: (context, error, stackTrace) {
        return Container(
          color: Colors.black,
          child: const Center(
            child: Text(
              'Failed to load wallpaper',
              style: TextStyle(color: Colors.white70),
            ),
          ),
        );
      },
    );
  }
}
