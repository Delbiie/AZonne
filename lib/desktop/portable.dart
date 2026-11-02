// Portable mode for the Windows build: everything the app stores (settings,
// databases, the account session, add-on keys, torrent and resume caches)
// lives in a "userdata" folder next to AZonne.exe (Flutter's own
// files are in "data"), so the folder can be
// moved or run from a USB stick. If that folder is not writable (for example
// under C:\Program Files) the app falls back to %APPDATA% like a normal app.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider_linux/path_provider_linux.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:shared_preferences_linux/shared_preferences_linux.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_windows/shared_preferences_windows.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'platform.dart';

/// The folders of a portable installation.
class PortableDirs {
  PortableDirs(this.root)
      : support = _join(root, 'support'),
        documents = _join(root, 'documents'),
        cache = _join(root, 'cache'),
        temp = _join(root, 'temp'),
        databases = _join(_join(root, 'support'), 'databases');

  final String root;
  final String support;
  final String documents;
  final String cache;
  final String temp;
  final String databases;

  static String _join(String a, String b) => '$a${Platform.pathSeparator}$b';

  /// The active portable folders, or null when the app stores its data in
  /// the user profile.
  static PortableDirs? current;

  /// Name of a file next to the exe that turns portable mode off.
  static const installedMarker = 'AZonne.installed';

  /// Picks the data folder. Windows: `<exe dir>\userdata` unless
  /// [installedMarker] exists or the folder cannot be written. Linux (the
  /// development stand-in): only when FQ_PORTABLE_DIR is set or a file named
  /// "portable" sits next to the executable.
  static PortableDirs? resolve({
    String? exeDir,
    Map<String, String>? environment,
    bool? windows,
  }) {
    final env = environment ?? Platform.environment;
    final dir = exeDir ?? executableDir;
    final win = windows ?? Platform.isWindows;
    final forced = env['AZONNE_PORTABLE_DIR'] ?? env['FQ_PORTABLE_DIR'];
    String? root;
    if (forced != null && forced.isNotEmpty) {
      root = forced;
    } else if (win) {
      if (File(_join(dir, installedMarker)).existsSync()) return null;
      root = _join(dir, 'userdata');
    } else if (File(_join(dir, 'portable')).existsSync()) {
      root = _join(dir, 'userdata');
    }
    if (root == null) return null;
    final p = PortableDirs(root);
    return p._prepare() ? p : null;
  }

  bool _prepare() {
    try {
      for (final d in [support, documents, cache, temp, databases]) {
        Directory(d).createSync(recursive: true);
      }
      final probe = File(_join(root, '.write-test'));
      probe.writeAsStringSync('ok');
      probe.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Points path_provider, shared_preferences and sqflite at [dirs].
/// Downloads keep the system folder. Call before anything reads them.
void installPortableDirs(PortableDirs dirs) {
  PortableDirs.current = dirs;
  if (Platform.isWindows) {
    final p = _PortableWindowsPaths(dirs);
    PathProviderPlatform.instance = p;
    final store = SharedPreferencesStorePlatform.instance;
    // The plugins expose no other way to move their file.
    // ignore: invalid_use_of_visible_for_testing_member
    if (store is SharedPreferencesWindows) store.pathProvider = p;
    final async = SharedPreferencesAsyncPlatform.instance;
    // The plugins expose no other way to move their file.
    // ignore: invalid_use_of_visible_for_testing_member
    if (async is SharedPreferencesAsyncWindows) async.pathProvider = p;
  } else if (Platform.isLinux) {
    final p = _PortableLinuxPaths(dirs);
    PathProviderPlatform.instance = p;
    final store = SharedPreferencesStorePlatform.instance;
    // The plugins expose no other way to move their file.
    // ignore: invalid_use_of_visible_for_testing_member
    if (store is SharedPreferencesLinux) store.pathProvider = p;
    final async = SharedPreferencesAsyncPlatform.instance;
    // The plugins expose no other way to move their file.
    // ignore: invalid_use_of_visible_for_testing_member
    if (async is SharedPreferencesAsyncLinux) async.pathProvider = p;
  }
}

/// sqflite on desktop goes through sqlite3 FFI (sqlite3.dll is bundled by
/// sqlite3_flutter_libs). Databases go to the portable folder or the app
/// support folder, never the working directory.
Future<void> installDesktopSqlite({String? databasesPath}) async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  final path = databasesPath ?? PortableDirs.current?.databases;
  if (path != null) {
    await databaseFactoryFfi.setDatabasesPath(path);
    return;
  }
  final support =
      await PathProviderPlatform.instance.getApplicationSupportPath();
  if (support != null) {
    final dir = Directory('$support${Platform.pathSeparator}databases')
      ..createSync(recursive: true);
    await databaseFactoryFfi.setDatabasesPath(dir.path);
  }
}

class _PortableWindowsPaths extends PathProviderWindows {
  _PortableWindowsPaths(this.dirs);
  final PortableDirs dirs;
  @override
  Future<String?> getApplicationSupportPath() async => dirs.support;
  @override
  Future<String?> getApplicationDocumentsPath() async => dirs.documents;
  @override
  Future<String?> getApplicationCachePath() async => dirs.cache;
  @override
  Future<String?> getTemporaryPath() async => dirs.temp;
}

class _PortableLinuxPaths extends PathProviderLinux {
  _PortableLinuxPaths(this.dirs);
  final PortableDirs dirs;
  @override
  Future<String?> getApplicationSupportPath() async => dirs.support;
  @override
  Future<String?> getApplicationDocumentsPath() async => dirs.documents;
  @override
  Future<String?> getApplicationCachePath() async => dirs.cache;
  @override
  Future<String?> getTemporaryPath() async => dirs.temp;
}

@visibleForTesting
PathProviderPlatform portablePathProviderFor(PortableDirs dirs) =>
    Platform.isWindows
        ? _PortableWindowsPaths(dirs)
        : _PortableLinuxPaths(dirs);
