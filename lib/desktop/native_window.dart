// 4.8.1: the Windows runner owns start placement, full screen and restore
// (windows/runner/window_state.h, channel "flixquest/window").
//
// Before, every start ran setBounds -> setFullScreen(true) (the "start in
// full screen" switch defaulted to on) -> show -> focus through
// window_manager, five WM_SIZE rounds each waiting for a frame, and
// window_manager's full screen lost its state after a minimise, so the
// restored window stayed in the background at the wrong size.
//
// Now: ONE native SetWindowPlacement (saved normal rect + maximised flag, in
// physical pixels) that also shows the window and brings it to the front.
// Full screen and minimised are never saved: the runner reports the
// pre-full-screen / normal rect as the placement.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

/// A saved window: the normal (restored) rect in physical pixels, screen
/// coordinates, plus whether it was maximised. Never full screen, never
/// minimised.
@immutable
class SavedPlacement {
  const SavedPlacement(this.rect, {this.maximized = false});
  final Rect? rect;
  final bool maximized;

  static const minWidth = 200.0;
  static const minHeight = 150.0;

  /// A rect Windows gives a minimised window (-32000, -32000) or garbage.
  static bool usable(Rect r) =>
      r.left.isFinite &&
      r.top.isFinite &&
      r.width.isFinite &&
      r.height.isFinite &&
      r.left > -30000 &&
      r.top > -30000 &&
      r.width >= minWidth &&
      r.height >= minHeight &&
      r.width < 100000 &&
      r.height < 100000;

  Map<String, Object?> toJson() => <String, Object?>{
        if (rect != null) ...<String, Object?>{
          'x': rect!.left,
          'y': rect!.top,
          'w': rect!.width,
          'h': rect!.height,
        },
        'max': maximized,
      };

  static SavedPlacement? fromJson(Object? j) {
    if (j is! Map) return null;
    Rect? r;
    final x = j['x'], y = j['y'], w = j['w'], h = j['h'];
    if (x is num && y is num && w is num && h is num) {
      final c =
          Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble());
      if (usable(c)) r = c;
    }
    final max = j['max'] == true || j['maximized'] == true;
    if (r == null && !max) return null;
    return SavedPlacement(r, maximized: max);
  }

  @override
  bool operator ==(Object other) =>
      other is SavedPlacement &&
      other.rect == rect &&
      other.maximized == maximized;
  @override
  int get hashCode => Object.hash(rect, maximized);
  @override
  String toString() => 'SavedPlacement($rect, maximized: $maximized)';
}

/// What the runner reports for the current window.
@immutable
class LivePlacement {
  const LivePlacement(this.saved,
      {this.minimized = false, this.fullScreen = false});
  final SavedPlacement saved;
  final bool minimized;
  final bool fullScreen;
}

/// The window calls the runner answers; tests use a fake.
abstract class NativeWindowApi {
  /// Moves, sizes and shows the window in one go (null rect: the default
  /// size centred on the monitor under the cursor).
  Future<bool> place(SavedPlacement p);
  Future<LivePlacement?> placement();
  Future<bool> setFullScreen(bool value);
  Future<bool> isFullScreen();

  /// Restores a minimised window and brings it to the front.
  Future<void> foreground();

  /// The rect unit of [place] / [placement]: physical pixels (Windows
  /// runner) or logical ones (window_manager fallback).
  bool get physicalPixels;
}

/// The Windows runner.
class ChannelNativeWindow implements NativeWindowApi {
  ChannelNativeWindow([MethodChannel? channel])
      : _ch = channel ?? const MethodChannel('flixquest/window');
  final MethodChannel _ch;

  @override
  bool get physicalPixels => true;

  @override
  Future<bool> place(SavedPlacement p) async {
    final r = p.rect;
    return await _ch.invokeMethod<bool>('place', <String, Object?>{
          if (r != null) ...<String, Object?>{
            'x': r.left,
            'y': r.top,
            'w': r.width,
            'h': r.height,
          },
          'maximized': p.maximized,
        }) ??
        false;
  }

  @override
  Future<LivePlacement?> placement() async {
    final m = await _ch.invokeMapMethod<String, Object?>('placement');
    if (m == null) return null;
    final saved = SavedPlacement.fromJson(m) ?? const SavedPlacement(null);
    return LivePlacement(saved,
        minimized: m['minimized'] == true, fullScreen: m['fullScreen'] == true);
  }

  @override
  Future<bool> setFullScreen(bool value) async =>
      await _ch.invokeMethod<bool>(
          'setFullScreen', <String, Object?>{'value': value}) ??
      false;

  @override
  Future<bool> isFullScreen() async =>
      await _ch.invokeMethod<bool>('isFullScreen') ?? false;

  @override
  Future<void> foreground() => _ch.invokeMethod<bool>('foreground');
}

/// Other desktops (and an old runner): window_manager, logical pixels.
class WindowManagerApi implements NativeWindowApi {
  @override
  bool get physicalPixels => false;

  @override
  Future<bool> place(SavedPlacement p) async {
    if (p.rect != null) {
      await windowManager.setBounds(p.rect);
    } else {
      await windowManager.center();
    }
    if (p.maximized) await windowManager.maximize();
    await windowManager.show();
    await windowManager.focus();
    return true;
  }

  @override
  Future<LivePlacement?> placement() async {
    final min = await windowManager.isMinimized();
    final full = await windowManager.isFullScreen();
    final max = await windowManager.isMaximized();
    if (min || full) return null; // window_manager cannot tell the normal rect
    return LivePlacement(SavedPlacement(
        max ? null : await windowManager.getBounds(),
        maximized: max));
  }

  @override
  Future<bool> setFullScreen(bool value) async {
    await windowManager.setFullScreen(value);
    return value;
  }

  @override
  Future<bool> isFullScreen() => windowManager.isFullScreen();

  @override
  Future<void> foreground() async {
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    await windowManager.focus();
  }
}

/// The saved placement in prefs (small; written only after a move / resize
/// settled, never while minimised or in full screen).
class PlacementStore {
  static const key = 'desktop_window_placement_v2';

  /// 4.8.0 and older: logical pixels of the window's monitor + "max".
  static const legacyKey = 'desktop_window_bounds_v1';

  /// The saved placement, migrating the 4.8.0 one ([dpr] = the scale of the
  /// monitor the window opens on) when there is no new one yet.
  static Future<SavedPlacement?> load(SharedPreferences p,
      {required double dpr, required bool physical}) async {
    try {
      final raw = p.getString(key);
      if (raw != null) {
        final s = SavedPlacement.fromJson(jsonDecode(raw));
        if (s != null) return s;
      }
      final old = p.getString(legacyKey);
      if (old == null) return null;
      final s = migrateLegacy(jsonDecode(old), physical ? dpr : 1.0);
      await p.remove(legacyKey);
      if (s != null) await p.setString(key, jsonEncode(s.toJson()));
      return s;
    } catch (_) {
      return null;
    }
  }

  static SavedPlacement? migrateLegacy(Object? j, double scale) {
    if (j is! Map) return null;
    final x = j['x'], y = j['y'], w = j['w'], h = j['h'];
    Rect? r;
    if (x is num && y is num && w is num && h is num) {
      final c = Rect.fromLTWH(x * scale, y * scale, w * scale, h * scale);
      if (SavedPlacement.usable(c)) r = c;
    }
    final max = j['max'] == true;
    if (r == null && !max) return null;
    return SavedPlacement(r, maximized: max);
  }

  static Future<void> save(SharedPreferences p, SavedPlacement s) async {
    final raw = jsonEncode(s.toJson());
    final old = p.getString(key);
    if (old == raw) return;
    if (old != null) {
      try {
        final o = jsonDecode(old);
        if (o is Map &&
            SavedPlacement.fromJson(o.cast<String, Object?>()) == s) {
          return;
        }
      } catch (_) {}
    }
    await p.setString(key, raw);
  }
}

/// Start-up: one placement, then (only when the user asked for it in
/// Settings › PC) full screen once the window is up.
class WindowStartup {
  /// 4.8.1: the "start in full screen" switch got a new key with default OFF
  /// (the old one defaulted to on, so every start went through full screen).
  static const startFullScreenKey = 'desktop_app_start_fullscreen_v2';

  static Future<StartResult> run(NativeWindowApi api, SharedPreferences p,
      {required double dpr, void Function(String)? log}) async {
    final saved =
        await PlacementStore.load(p, dpr: dpr, physical: api.physicalPixels) ??
            const SavedPlacement(null);
    final startFull = p.getBool(startFullScreenKey) ?? false;
    log?.call('init: placement ${saved.rect ?? 'default'}, maximized '
        '${saved.maximized}, full screen after start $startFull');
    final ok = await api.place(saved);
    var full = false;
    if (startFull) full = await api.setFullScreen(true);
    log?.call('shown (place ok $ok${full ? ', full screen' : ''})');
    return StartResult(saved, fullScreen: full);
  }
}

@immutable
class StartResult {
  const StartResult(this.placement, {required this.fullScreen});
  final SavedPlacement placement;
  final bool fullScreen;
}

/// The API for this platform.
NativeWindowApi defaultNativeWindow() =>
    !kIsWeb && Platform.isWindows ? ChannelNativeWindow() : WindowManagerApi();
