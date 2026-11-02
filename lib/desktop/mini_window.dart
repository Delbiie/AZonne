// 4.7.0 P: the PC picture-in-picture mini player. The app window itself
// shrinks into a small borderless always-on-top 16:9 window in the corner
// of the monitor's work area (above the taskbar) and goes back to exactly
// what it was before (windowed bounds, maximised or borderless full screen).
// The player widget and its media_kit instance never change, so playback
// just continues.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';
import 'desktop_window.dart';

/// What the window looked like before it became the mini player.
@immutable
class WindowSnapshot {
  const WindowSnapshot(
      {required this.bounds, this.maximized = false, this.fullScreen = false});

  /// The normal (restored) bounds.
  final Rect bounds;
  final bool maximized;
  final bool fullScreen;

  @override
  String toString() =>
      'WindowSnapshot($bounds, max=$maximized, full=$fullScreen)';
}

/// The window calls the mini player needs; tests use a fake.
abstract class MiniWindowOps {
  Future<Rect> getBounds();
  Future<void> setBounds(Rect r);
  Future<bool> isMaximized();
  Future<void> maximize();
  Future<void> unmaximize();
  Future<bool> isFullScreen();
  Future<void> setFullScreen(bool v);
  Future<void> setAlwaysOnTop(bool v);
  Future<void> setAspectRatio(double r);
  Future<void> setMinimumSize(Size s);
  Future<void> setBorderless();

  /// Work areas (screen minus taskbar) of all monitors, in the window's
  /// logical coordinates.
  Future<List<Rect>> workAreas();
}

class MiniPlacement {
  static const size = Size(480, 270);
  static const minSize = Size(320, 180);
  static const margin = 16.0;
  static const aspect = 16 / 9;

  /// The work area the window is on (most overlap; else nearest centre).
  static Rect? areaFor(Rect window, List<Rect> areas) {
    if (areas.isEmpty) return null;
    Rect? best;
    var bestArea = 0.0;
    for (final a in areas) {
      final i = a.intersect(window);
      final v = i.width > 0 && i.height > 0 ? i.width * i.height : 0.0;
      if (v > bestArea) {
        bestArea = v;
        best = a;
      }
    }
    if (best != null) return best;
    final c = window.center;
    return areas.reduce((x, y) =>
        (x.center - c).distanceSquared <= (y.center - c).distanceSquared
            ? x
            : y);
  }

  /// Keeps 16:9 and the minimum, never bigger than half the work area.
  static Size fit(Size s, Rect area) {
    var w = s.width.isFinite && s.width > 0 ? s.width : size.width;
    w = w.clamp(minSize.width, math.max(minSize.width, area.width / 2));
    return Size(w.roundToDouble(), (w / aspect).roundToDouble());
  }

  /// Bottom-right of the work area, above the taskbar.
  static Rect corner(Rect area, [Size s = size]) {
    final f = fit(s, area);
    return Rect.fromLTWH(area.right - f.width - margin,
        area.bottom - f.height - margin, f.width, f.height);
  }

  /// Where the mini window goes: the remembered spot when it is still on
  /// one of the monitors (moved inside the work area if it sticks out),
  /// else the corner of the monitor the app is on.
  static Rect place(
      {required Rect window, required List<Rect> areas, Rect? saved}) {
    final area = areaFor(window, areas) ??
        Rect.fromLTWH(window.left, window.top, math.max(window.width, 640),
            math.max(window.height, 360));
    if (saved != null && saved.width > 0 && saved.height > 0) {
      final on = areaFor(saved, areas);
      if (on != null && on.overlaps(saved)) {
        final f = fit(saved.size, on);
        final left = saved.left.clamp(on.left, on.right - f.width).toDouble();
        final top = saved.top.clamp(on.top, on.bottom - f.height).toDouble();
        return Rect.fromLTWH(left, top, f.width, f.height);
      }
    }
    return corner(area);
  }
}

/// Remembers the mini window's last size and position (SharedPreferences,
/// which lives in the portable userdata folder on Windows).
class MiniBoundsStore {
  static const key = 'desktop_mini_bounds_v1';

  static Future<Rect?> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(key);
      if (raw == null) return null;
      final j = jsonDecode(raw) as Map;
      return Rect.fromLTWH(
          (j['x'] as num).toDouble(),
          (j['y'] as num).toDouble(),
          (j['w'] as num).toDouble(),
          (j['h'] as num).toDouble());
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(Rect r) async {
    if (r.width < MiniPlacement.minSize.width / 2) return;
    try {
      await (await SharedPreferences.getInstance()).setString(key,
          jsonEncode({'x': r.left, 'y': r.top, 'w': r.width, 'h': r.height}));
    } catch (_) {}
  }
}

/// Enter / leave the mini player on an [MiniWindowOps].
class MiniWindowController {
  MiniWindowController(this.ops);
  final MiniWindowOps ops;

  WindowSnapshot? _before;
  WindowSnapshot? get before => _before;

  /// Restores the app window on [leave].
  Future<Rect> enter({required Size normalMin}) async {
    final full = await _safe(ops.isFullScreen, false);
    if (full) {
      await ops.setFullScreen(false);
      // Windows animates out of full screen; the bounds settle a bit later.
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    final maxed = await _safe(ops.isMaximized, false);
    if (maxed) {
      await ops.unmaximize();
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    final normal = await ops.getBounds();
    _before =
        WindowSnapshot(bounds: normal, maximized: maxed, fullScreen: full);
    final areas = await _safe(ops.workAreas, const <Rect>[]);
    final target = MiniPlacement.place(
        window: normal, areas: areas, saved: await MiniBoundsStore.load());
    await ops.setBorderless();
    await ops.setMinimumSize(MiniPlacement.minSize);
    await ops.setBounds(target);
    await ops.setAspectRatio(MiniPlacement.aspect);
    await ops.setAlwaysOnTop(true);
    return target;
  }

  Future<void> leave({required Size normalMin}) async {
    try {
      final now = await ops.getBounds();
      await MiniBoundsStore.save(now);
    } catch (_) {}
    await ops.setAlwaysOnTop(false);
    await ops.setAspectRatio(0);
    await ops.setMinimumSize(normalMin);
    final b = _before;
    _before = null;
    if (b == null) return;
    await ops.setBounds(b.bounds);
    if (b.maximized) await ops.maximize();
    if (b.fullScreen) await ops.setFullScreen(true);
  }

  /// After a monitor or DPI change: a mini window that ended up off every
  /// monitor goes back into the corner.
  Future<void> keepOnScreen() async {
    final areas = await _safe(ops.workAreas, const <Rect>[]);
    if (areas.isEmpty) return;
    final r = await ops.getBounds();
    final visible = areas.any((a) {
      final i = a.intersect(r);
      return i.width >= 80 && i.height >= 45;
    });
    if (visible) return;
    await ops.setBounds(MiniPlacement.place(window: r, areas: areas));
  }

  static Future<T> _safe<T>(Future<T> Function() f, T fallback) async {
    try {
      return await f();
    } catch (_) {
      return fallback;
    }
  }
}

/// The real window (window_manager + screen_retriever).
class NativeMiniWindowOps implements MiniWindowOps {
  @override
  Future<Rect> getBounds() => windowManager.getBounds();
  @override
  Future<void> setBounds(Rect r) => windowManager.setBounds(r);
  @override
  Future<bool> isMaximized() => windowManager.isMaximized();
  @override
  Future<void> maximize() => windowManager.maximize();
  @override
  Future<void> unmaximize() => windowManager.unmaximize();
  @override
  Future<bool> isFullScreen() => DesktopWindow.instance.native.isFullScreen();
  @override
  Future<void> setFullScreen(bool v) =>
      DesktopWindow.instance.native.setFullScreen(v);
  @override
  Future<void> setAlwaysOnTop(bool v) => windowManager.setAlwaysOnTop(v);
  @override
  Future<void> setAspectRatio(double r) => windowManager.setAspectRatio(r);
  @override
  Future<void> setMinimumSize(Size s) => windowManager.setMinimumSize(s);
  @override
  Future<void> setBorderless() => windowManager
      .setTitleBarStyle(TitleBarStyle.hidden, windowButtonVisibility: false);

  @override
  Future<List<Rect>> workAreas() async {
    // screen_retriever gives each monitor in its own DPI; window_manager
    // works in the window's DPI. Go through physical pixels.
    final views = ui.PlatformDispatcher.instance.views;
    final dpr = views.isEmpty ? 1.0 : views.first.devicePixelRatio;
    final out = <Rect>[];
    for (final d in await screenRetriever.getAllDisplays()) {
      final s = (d.scaleFactor ?? 1).toDouble();
      final pos = d.visiblePosition ?? Offset.zero;
      final size = d.visibleSize ?? d.size;
      out.add(Rect.fromLTWH(pos.dx * s / dpr, pos.dy * s / dpr,
          size.width * s / dpr, size.height * s / dpr));
    }
    return out;
  }
}
