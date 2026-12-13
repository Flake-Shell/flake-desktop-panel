import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'l10n/app_localizations.dart';
import 'services/monitor_service.dart';
import 'services/wallpaper_service.dart';
import 'widgets/desktop_menu.dart';
import 'widgets/wallpaper_view.dart';

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final monitorIndex = MonitorService.getMonitorIndexFromArgs(args);
  print('Starting FlakeShell for monitor $monitorIndex');

  final wallpaperPath = await WallpaperService.getWallpaper();
  runApp(FlakeShellApp(wallpaperPath: wallpaperPath));
}

class FlakeShellApp extends StatelessWidget {
  /// The wallpaper to start with.
  final String? wallpaperPath;

  const FlakeShellApp({super.key, this.wallpaperPath});

  static ThemeData _theme(Brightness brightness) => ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: Colors.deepPurple,
      brightness: brightness,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FlakeShell Desktop Panel',
      debugShowCheckedModeBanner: false,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      // The system setting picks one of them.
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: WallpaperScreen(wallpaperPath: wallpaperPath),
    );
  }
}

class WallpaperScreen extends StatefulWidget {
  /// The wallpaper to start with.
  final String? wallpaperPath;

  const WallpaperScreen({super.key, this.wallpaperPath});

  @override
  State<WallpaperScreen> createState() => _WallpaperScreenState();
}

class _WallpaperScreenState extends State<WallpaperScreen> {
  late String? _wallpaperPath = widget.wallpaperPath;
  int _revision = 0;
  StreamSubscription<String?>? _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = WallpaperService.watch().listen((path) {
      if (mounted) {
        setState(() {
          _wallpaperPath = path;
          _revision++;
        });
      }
    });
  }

  void _changeWallpaper() {
    final l10n = AppLocalizations.of(context);
    WallpaperService.pickWallpaper(
      title: l10n.chooseWallpaper,
      filterName: l10n.images,
    );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: DesktopMenu(
        onChangeWallpaper: _changeWallpaper,
        child: WallpaperView(
          wallpaperPath: _wallpaperPath,
          revision: _revision,
        ),
      ),
    );
  }
}
