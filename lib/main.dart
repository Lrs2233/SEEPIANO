import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'app/settings.dart';
import 'core/hand_assign/hand_data_store.dart';
import 'core/library/song_library.dart';
import 'core/midi/smf_types.dart';
import 'core/song_loader.dart';
import 'ui/file_drop.dart';
import 'ui/android_files.dart';
import 'ui/home_screen.dart';
import 'ui/launch_screen.dart';
import 'ui/motion.dart';
import 'ui/player_screen.dart';
import 'ui/theme/app_theme.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<ScaffoldMessengerState> appMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// 记录最顶层路由（拖入新 MIDI 时用于直接舍弃当前页面/播放）。
class AppRouteObserver extends NavigatorObserver {
  Route<dynamic>? current;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    current = route;
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    current = previousRoute;
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    current = previousRoute;
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    current = newRoute;
  }
}

final AppRouteObserver appRouteObserver = AppRouteObserver();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Android 全面屏：edge-to-edge，内容可延伸到状态栏 / 挖孔区域下面
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarContrastEnforced: false,
  ));
  var settingsPath = SettingsController.defaultFile();
  if (Platform.isAndroid) {
    // Android：settings.json 存 app 私有目录 filesDir（没有 exe 根目录）。
    final dir = await AndroidFileChannel.filesDir();
    if (dir != null && dir.isNotEmpty) {
      settingsPath = '$dir${Platform.pathSeparator}settings.json';
    }
  }
  final settings = SettingsController(filePath: settingsPath);
  await settings.load();
  if (!settings.value.seedChosen) {
    // 用户没主动选过配色：每次启动在配色池中随机挑一个（默认浅色）。
    final idx = Random().nextInt(kPaletteSeeds.length);
    await settings.update(settings.value.copyWith(seedIndex: idx));
  }
  runApp(MidiWaterfallApp(settings: settings));
}

class MidiWaterfallApp extends StatefulWidget {
  const MidiWaterfallApp(
      {super.key, required this.settings, this.showLaunch = true});

  final SettingsController settings;

  /// 测试里可以关掉启动动画直接进首页。
  final bool showLaunch;

  @override
  State<MidiWaterfallApp> createState() => _MidiWaterfallAppState();
}

class _MidiWaterfallAppState extends State<MidiWaterfallApp> {
  @override
  void initState() {
    super.initState();
    FileDropChannel.install(_onGlobalDrop);
    if (Platform.isAndroid) {
      AndroidFileChannel.installOpenHandler((path) {
        unawaited(_openDroppedMidi(path));
      });
      unawaited(_consumePendingOpen());
      // 请求文件访问权限（Android 11+ 跳转"所有文件访问"；低版本弹存储权限）
      unawaited(AndroidFileChannel.requestFilePermission());
    }
  }

  Future<void> _consumePendingOpen() async {
    final path = await AndroidFileChannel.takePendingOpen();
    if (path != null && path.isNotEmpty) await _openDroppedMidi(path);
  }

  @override
  void dispose() {
    FileDropChannel.uninstall(_onGlobalDrop);
    super.dispose();
  }

  /// 应用级拖入：不在文件浏览器页面时，拖入 .mid/.midi → 丢弃当前播放并直接播放新曲。
  bool _onGlobalDrop(List<String> paths) {
    String? midi;
    for (final p in paths) {
      final lower = p.toLowerCase();
      if (lower.endsWith('.mid') || lower.endsWith('.midi')) {
        midi = p;
        break;
      }
    }
    if (midi == null) return false;
    final target = midi;
    Future<void>.microtask(() => _openDroppedMidi(target));
    return true;
  }

  Future<void> _openDroppedMidi(String path) async {
    final nav = appNavigatorKey.currentState;
    if (nav == null) return;

    // 1) 直接舍弃当前页面：若在播放 midi A，其 State.dispose → 引擎 shutdown，
    //    进行中的播放进程立即终结（不走"未保存编辑"询问）。
    final cur = appRouteObserver.current;
    if (cur != null && !cur.isFirst) {
      nav.removeRoute(cur);
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }

    try {
      final bytes = await File(path).readAsBytes();
      final song = await loadSongAsync(bytes);
      // 拖入的歌也进曲库（app 管理副本），并迁移旧 sidecar
      final lib = await SongLibrary.forApp();
      final entry = await lib.addBytes(name: p.basename(path), bytes: bytes);
      final libPath = lib.filePathFor(entry);
      try {
        final store = await HandDataStore.forApp();
        await store.migrateLegacyFor(song, path, libPath);
      } catch (_) {}
      final settings = widget.settings;
      final recent = <String>[
        libPath,
        ...settings.value.recentMidis.where((e) => e != libPath && e != path),
      ];
      await settings.update(
          settings.value.copyWith(recentMidis: recent.take(8).toList()));
      if (!mounted) return;
      final route = sharedAxisRoute<void>(
          builder: (_) => PlayerScreen(song: song, sourcePath: libPath));
      await nav.push(route);
    } on MidiFormatException catch (e) {
      appMessengerKey.currentState
          ?.showSnackBar(SnackBar(content: Text('MIDI 解析失败：${e.message}')));
    } catch (e) {
      appMessengerKey.currentState
          ?.showSnackBar(SnackBar(content: Text('读取文件失败：$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final v = settings.value;
        final seed =
            kPaletteSeeds[v.seedIndex.clamp(0, kPaletteSeeds.length - 1)].seed;
        return SettingsScope(
          notifier: settings,
          child: MaterialApp(
            title: 'SEEPIANO',
            debugShowCheckedModeBanner: false,
            navigatorKey: appNavigatorKey,
            scaffoldMessengerKey: appMessengerKey,
            navigatorObservers: <NavigatorObserver>[appRouteObserver],
            theme: buildAppTheme(seed: seed, brightness: Brightness.light),
            darkTheme: buildAppTheme(seed: seed, brightness: Brightness.dark),
            themeMode: v.themeMode,
            home: widget.showLaunch ? const LaunchScreen() : const HomeScreen(),
          ),
        );
      },
    );
  }
}
