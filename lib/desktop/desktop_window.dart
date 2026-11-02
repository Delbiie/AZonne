// The main window on desktop: size/position memory, fullscreen, compact
// always-on-top mini player mode, title.
import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'package:flutter/services.dart';

import 'diag_log.dart';
import 'mini_window.dart';
import 'native_window.dart';
import 'platform.dart';
import 'experience/desktop_experience.dart';

class DesktopWindow with WindowListener {
  DesktopWindow._();
  static final DesktopWindow instance = DesktopWindow._();

  /// 4.7.7: 800 x 500 (was 960 x 600, which kept Windows from snapping the
  /// window into a quarter of a 1080p screen). Every page lays out there.
  static const minSize = Size(800, 500);
  static const defaultSize = Size(1440, 900);
  static const compactSize = Size(480, 270);

  bool _ready = false;
  bool get ready => _ready;

  /// [ready] as a listenable, so the title bar appears without waiting for
  /// some other rebuild.
  final ValueNotifier<bool> readyListenable = ValueNotifier(false);

  /// Fullscreen (F / double-click on the video).
  final ValueNotifier<bool> fullScreen = ValueNotifier(false);

  /// Maximised (the custom title bar's restore / maximise button).
  final ValueNotifier<bool> maximized = ValueNotifier(false);

  /// The window title, also drawn by the custom title bar.
  final ValueNotifier<String> title = ValueNotifier('AZonne');

  /// 4.7.0: the native frame is hidden; the app draws a slim title bar
  /// (drag area, minimise / maximise / close) while windowed and nothing at
  /// all in full screen. Off in compact mode, which keeps the native frame
  /// for moving the mini player around.
  bool get customFrame => _ready && !compact.value && !fullScreen.value;

  /// Compact mode: a small, resizable, always-on-top window that only shows
  /// the player (the PC mini player).
  final ValueNotifier<bool> compact = ValueNotifier(false);

  /// Whether the app window has the keyboard focus. A controller only steers
  /// the app while it does (the user may be gaming in another window).
  final ValueNotifier<bool> focused = ValueNotifier(true);
  Timer? _saveBounds;

  /// 4.8.1: start placement, full screen and restore go through the
  /// runner on Windows (native_window.dart); tests swap in a fake.
  NativeWindowApi native = defaultNativeWindow();

  Future<void> init() async {
    if (!isDesktop || _ready) return;
    try {
      await windowManager.ensureInitialized();
      // No size / centre here: the one native placement below does it.
      const options = WindowOptions(
        title: 'AZonne',
        minimumSize: minSize,
        backgroundColor: Colors.black,
        titleBarStyle: TitleBarStyle.hidden,
        windowButtonVisibility: false,
      );
      final views = PlatformDispatcher.instance.views;
      final dpr = views.isEmpty ? 1.0 : views.first.devicePixelRatio;
      final prefs = await SharedPreferences.getInstance();
      StartResult? started;
      await windowManager.waitUntilReadyToShow(options, () async {
        try {
          started = await WindowStartup.run(
            native,
            prefs,
            dpr: dpr,
            log: DiagLog.instance.window,
          );
        } on MissingPluginException {
          // A runner without the 4.8.1 channel: window_manager.
          native = WindowManagerApi();
          started = await WindowStartup.run(
            native,
            prefs,
            dpr: dpr,
            log: DiagLog.instance.window,
          );
        }
      });
      fullScreen.value = started?.fullScreen ?? false;
      try {
        maximized.value = await windowManager.isMaximized();
      } catch (_) {}
      await windowManager.setPreventClose(true);
      windowManager.addListener(this);
      _ready = true;
      readyListenable.value = true;
    } catch (e) {
      debugPrint('[window] init failed: $e');
      DiagLog.instance.log('window: init failed: $e');
      // Never leave the window hidden.
      try {
        await windowManager.show();
      } catch (_) {}
    }
  }

  /// Called before the window closes (tray "close to tray" can veto it).
  Future<bool> Function()? onCloseRequested;

  @override
  void onWindowClose() async {
    final veto = onCloseRequested;
    if (veto != null && !(await veto())) return;
    await _storeBounds();
    await windowManager.setPreventClose(false);
    await windowManager.close();
  }

  // 4.7.9: diagnostics only (WM_SIZING, many per drag: the first is logged).
  bool _resizing = false;

  @override
  void onWindowResize() {
    if (_resizing) return;
    _resizing = true;
    DiagLog.instance.window('resize started');
  }

  @override
  void onWindowResized() {
    _resizing = false;
    DiagLog.instance.window('resized');
    _miniMoved();
    _scheduleSave();
  }

  @override
  void onWindowMoved() {
    _miniMoved();
    _scheduleSave();
  }

  @override
  void onWindowFocus() => focused.value = true;

  @override
  void onWindowBlur() => focused.value = false;

  @override
  void onWindowMaximize() {
    DiagLog.instance.window('maximized');
    maximized.value = true;
    unawaited(_storeMaximized(true));
  }

  @override
  void onWindowUnmaximize() {
    DiagLog.instance.window('unmaximized');
    maximized.value = false;
    unawaited(_storeMaximized(false));
  }

  @override
  void onWindowEnterFullScreen() {
    DiagLog.instance.window('entered full screen');
    fullScreen.value = true;
  }

  @override
  void onWindowLeaveFullScreen() {
    DiagLog.instance.window('left full screen');
    fullScreen.value = false;
  }

  @override
  void onWindowMinimize() => DiagLog.instance.window('minimized');

  @override
  void onWindowRestore() => DiagLog.instance.window('restored');

  void _scheduleSave() {
    if (compact.value) return;
    _saveBounds?.cancel();
    _saveBounds = Timer(const Duration(milliseconds: 600), _storeBounds);
  }

  /// Saves the normal rect + maximised flag. The runner reports the
  /// pre-full-screen / restored rect while in full screen or minimised, so
  /// neither state is ever saved.
  Future<void> _storeBounds() async {
    if (!_ready || compact.value) return;
    try {
      final live = await native.placement();
      if (live == null) return;
      final p = await SharedPreferences.getInstance();
      await PlacementStore.save(p, live.saved);
    } catch (_) {}
  }

  Future<void> _storeMaximized(bool value) => _storeBounds();

  Future<void> setFullScreen(bool value) async {
    if (!_ready) return;
    if (value && compact.value) await setCompact(false);
    if (fullScreen.value == value) return;
    DiagLog.instance.window('full screen ${value ? 'on' : 'off'}');
    fullScreen.value = await native.setFullScreen(value);
  }

  Future<void> toggleFullScreen() async {
    if (DesktopExperience.instance.isTv && fullScreen.value) {
      await DesktopExperience.instance.select(DesktopMode.pc);
    } else {
      await setFullScreen(!fullScreen.value);
    }
  }

  /// Window calls for the mini player; tests swap in a fake.
  MiniWindowOps miniOps = NativeMiniWindowOps();
  late final MiniWindowController _mini = MiniWindowController(miniOps);
  bool _switching = false;

  /// The PC picture-in-picture mini player (4.7.0 P): the app window
  /// becomes a small borderless always-on-top 16:9 window in the corner of
  /// the monitor's work area; leaving it restores exactly the previous
  /// state (bounds, maximised, borderless full screen). Same player, so
  /// playback never restarts.
  Future<void> setCompact(bool value) async {
    if (!_ready || compact.value == value || _switching) return;
    // A small always-on-top window is explicitly a desktop interaction.
    if (value && DesktopExperience.instance.isTv) {
      await DesktopExperience.instance.select(DesktopMode.pc);
    }
    _switching = true;
    try {
      if (value) {
        compact.value = true;
        await _mini.enter(normalMin: minSize);
        fullScreen.value = false;
        maximized.value = false;
        WidgetsBinding.instance.addObserver(_metrics);
      } else {
        WidgetsBinding.instance.removeObserver(_metrics);
        _saveMini?.cancel();
        await _mini.leave(normalMin: minSize);
        compact.value = false;
        try {
          fullScreen.value = await native.isFullScreen();
          maximized.value = await windowManager.isMaximized();
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[window] mini player: $e');
      DiagLog.instance.window('mini player switch failed: $e');
      // 4.8.1: never leave the normal window always on top.
      if (!value) {
        try {
          await miniOps.setAlwaysOnTop(false);
        } catch (_) {}
      }
    } finally {
      _switching = false;
    }
  }

  Timer? _saveMini;
  Timer? _screenCheck;
  late final _MetricsObserver _metrics = _MetricsObserver(() {
    // A monitor went away or the DPI changed: keep the mini window visible.
    _screenCheck?.cancel();
    _screenCheck = Timer(const Duration(milliseconds: 500), () {
      if (compact.value) unawaited(_mini.keepOnScreen());
    });
  });

  void _miniMoved() {
    if (!compact.value || _switching) return;
    _saveMini?.cancel();
    _saveMini = Timer(const Duration(milliseconds: 600), () async {
      try {
        if (compact.value) {
          await MiniBoundsStore.save(await windowManager.getBounds());
        }
      } catch (_) {}
    });
  }

  Future<void> setTitle(String? subtitle) async {
    final t =
        subtitle == null || subtitle.isEmpty ? 'AZonne' : '$subtitle · AZonne';
    title.value = t;
    if (!_ready) return;
    await windowManager.setTitle(t);
  }

  Future<void> minimize() async {
    if (_ready) await windowManager.minimize();
  }

  Future<void> toggleMaximize() async {
    if (!_ready) return;
    // The title bar is hidden in full screen; a double-click / shortcut
    // there leaves full screen instead of fighting it.
    if (fullScreen.value) {
      await setFullScreen(false);
      return;
    }
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  Future<void> startDragging() async {
    if (_ready) await windowManager.startDragging();
  }

  /// The close button: the same path as the native one (close to tray).
  Future<void> requestClose() async {
    if (_ready) await windowManager.close();
  }

  @visibleForTesting
  set debugReady(bool v) {
    _ready = v;
    readyListenable.value = v;
  }

  Future<void> showAndFocus() async {
    if (!_ready) return;
    await native.foreground();
  }

  Future<void> hideToTray() async {
    if (!_ready) return;
    await windowManager.hide();
  }

  bool get isWindows => Platform.isWindows;
}

class _MetricsObserver with WidgetsBindingObserver {
  _MetricsObserver(this.onChange);
  final VoidCallback onChange;
  @override
  void didChangeMetrics() => onChange();
}
