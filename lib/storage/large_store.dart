// 4.8.1: large caches (add-on discovery, Live TV channel lists and EPGs,
// add-on checks) no longer live in shared_preferences on the PC.
//
// shared_preferences_windows keeps every key in ONE JSON file and rewrites
// the whole file (jsonEncode on the UI isolate) on every setX, so a 1 MB
// discovery cache made each tiny settings change, window-bounds save
// included, encode and write ~2 MB on the UI thread, during a resize too.
//
// Each key is now its own file `<app support>/cache/<key>.json`, encoded and
// written atomically (tmp + rename) on a background isolate. Reads go through
// an in-memory copy. The first read of a key migrates the old prefs value
// into the file and removes it from prefs. Android (and anything not desktop)
// keeps using shared_preferences exactly as before.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../desktop/platform.dart';

class LargeStore {
  LargeStore._();
  static final LargeStore instance = LargeStore._();

  /// Tests: the folder for the files (null = app support/cache).
  @visibleForTesting
  static Directory? debugDir;

  /// Tests: forces the file store on (true) / off (false) regardless of
  /// the platform.
  @visibleForTesting
  static bool? debugEnabled;

  final Map<String, String?> _mem = <String, String?>{};
  final Map<String, Future<void>> _writes = <String, Future<void>>{};
  Directory? _dir;

  bool get enabled => debugEnabled ?? isDesktop;

  @visibleForTesting
  void debugReset() {
    _mem.clear();
    _writes.clear();
    _dir = null;
    _noFolder = false;
  }

  static String fileNameFor(String key) =>
      '${key.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')}.json';

  bool _noFolder = false;

  /// The cache folder; null when there is none (then prefs are used).
  Future<Directory?> _folder() async {
    if (_noFolder) return null;
    try {
      final d = _dir ??= debugDir ??
          Directory(
              '${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}cache');
      if (!d.existsSync()) await d.create(recursive: true);
      return d;
    } catch (e) {
      debugPrint('LargeStore: no cache folder ($e), using prefs');
      _noFolder = true;
      return null;
    }
  }

  Future<File> _file(String key) async =>
      File('${(await _folder())!.path}${Platform.pathSeparator}${fileNameFor(key)}');

  Future<bool> _useFiles() async => enabled && await _folder() != null;

  /// The value of [key]; on the PC from its file (migrated from prefs on
  /// first use), elsewhere from prefs.
  Future<String?> getString(String key, [SharedPreferences? prefs]) async {
    if (!await _useFiles()) {
      final p = prefs ?? await SharedPreferences.getInstance();
      return p.getString(key);
    }
    if (_mem.containsKey(key)) return _mem[key];
    await _writes[key];
    String? value;
    try {
      final f = await _file(key);
      if (await f.exists()) value = await f.readAsString();
    } catch (_) {}
    if (value == null) {
      // Migration: move the old prefs value into the file.
      try {
        final p = prefs ?? await SharedPreferences.getInstance();
        final old = p.getString(key);
        if (old != null) {
          value = old;
          _mem[key] = old;
          await _write(key, old);
          await p.remove(key);
          debugPrint('LargeStore: moved $key (${old.length} chars) from '
              'prefs to a file');
        }
      } catch (_) {}
    }
    _mem[key] = value;
    return value;
  }

  /// Sets [key]. The returned future completes when the file is written.
  Future<void> setString(String key, String value) async {
    if (!await _useFiles()) {
      final p = await SharedPreferences.getInstance();
      await p.setString(key, value);
      return;
    }
    _mem[key] = value;
    await _write(key, value);
    // A stale prefs copy would otherwise migrate back over a newer file.
    try {
      final p = await SharedPreferences.getInstance();
      if (p.containsKey(key)) await p.remove(key);
    } catch (_) {}
  }

  Future<void> remove(String key) async {
    if (!await _useFiles()) {
      final p = await SharedPreferences.getInstance();
      await p.remove(key);
      return;
    }
    _mem[key] = null;
    final prev = _writes[key] ?? Future<void>.value();
    final next = prev.then((_) async {
      try {
        final f = await _file(key);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    });
    _writes[key] = next;
    await next;
    try {
      final p = await SharedPreferences.getInstance();
      if (p.containsKey(key)) await p.remove(key);
    } catch (_) {}
  }

  /// Writes are chained per key (last one wins) and run on another isolate.
  Future<void> _write(String key, String value) {
    final prev = _writes[key] ?? Future<void>.value();
    final next = prev.catchError((_) {}).then((_) async {
      try {
        final path = (await _file(key)).path;
        // A top-level task: a closure here would capture `this` (with its
        // pending futures), which cannot be sent to another isolate.
        await Isolate.run(_writeTask(path, value));
      } catch (e) {
        debugPrint('LargeStore: writing $key failed: $e');
      }
    });
    _writes[key] = next;
    return next;
  }

  /// Waits for every pending write (tests, app exit).
  Future<void> flush() async {
    for (final f in List<Future<void>>.of(_writes.values)) {
      try {
        await f;
      } catch (_) {}
    }
  }
}

void Function() _writeTask(String path, String value) =>
    () => _writeAtomic(path, value);

void _writeAtomic(String path, String value) {
  final tmp = File('$path.tmp');
  tmp.writeAsStringSync(value, flush: true);
  final target = File(path);
  try {
    tmp.renameSync(target.path);
  } on FileSystemException {
    // Windows: rename over an existing file can fail when it is open.
    if (target.existsSync()) target.deleteSync();
    tmp.renameSync(target.path);
  }
}
