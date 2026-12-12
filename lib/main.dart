import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_layer_shell/flutter_layer_shell.dart';
import 'services/monitor_service.dart';
import 'services/wallpaper_service.dart';
import 'widgets/wallpaper_view.dart';

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final monitorIndex = MonitorService.getMonitorIndexFromArgs(args);
  print('Starting FlakeShell for monitor $monitorIndex');

  FlutterLayerShell.configure(edge: LayerShellEdge.TOP, size: 1080);

  runApp(FlakeShellApp(monitorIndex: monitorIndex));
}

class FlakeShellApp extends StatelessWidget {
  final int monitorIndex;

  const FlakeShellApp({super.key, required this.monitorIndex});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FlakeShell Desktop Panel',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: WallpaperScreen(monitorIndex: monitorIndex),
    );
  }
}

class WallpaperScreen extends StatefulWidget {
  final int monitorIndex;

  const WallpaperScreen({super.key, required this.monitorIndex});

  @override
  State<WallpaperScreen> createState() => _WallpaperScreenState();
}

class _WallpaperScreenState extends State<WallpaperScreen> {
  String? _wallpaperPath;
  StreamSubscription<String?>? _subscription;

  @override
  void initState() {
    super.initState();
    _loadWallpaper();
    _subscription = WallpaperService.watch().listen((path) {
      if (mounted) {
        setState(() => _wallpaperPath = path);
      }
    });
  }

  Future<void> _loadWallpaper() async {
    final path = await WallpaperService.getWallpaper();
    if (mounted) {
      setState(() => _wallpaperPath = path);
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: WallpaperView(wallpaperPath: _wallpaperPath),
    );
  }
}
