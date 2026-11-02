// Files on the PC: the download folder (chosen in Settings › PC, default
// "Downloads\AZonne"), saving images and opening folders.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'desktop_settings.dart';

class DesktopFiles {
  DesktopFiles._();

  /// Overridden by tests.
  @visibleForTesting
  static Future<Directory?> Function() systemDownloads = getDownloadsDirectory;

  /// The folder downloads go to, created on demand.
  static Future<Directory> downloadFolder({String? sub}) async {
    final chosen = DesktopSettings.instance.downloadFolder;
    Directory base;
    if (chosen.isNotEmpty) {
      base = Directory(chosen);
    } else {
      final sys = await systemDownloads();
      base =
          Directory('${(sys ?? await getApplicationDocumentsDirectory()).path}'
              '${Platform.pathSeparator}AZonne');
    }
    final dir = sub == null
        ? base
        : Directory('${base.path}${Platform.pathSeparator}$sub');
    await dir.create(recursive: true);
    return dir;
  }

  /// A name Windows accepts (no \ / : * ? " < > |, no trailing dot/space).
  static String safeName(String name, {int max = 120}) {
    var s = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').trim();
    // Cut first, then trim: a cut may end on a dot or space again.
    if (s.length > max) s = s.substring(0, max);
    s = s.replaceAll(RegExp(r'[. ]+$'), '');
    if (s.isEmpty) s = 'file';
    // CON, PRN, AUX, NUL, COM1-9, LPT1-9, with or without an extension.
    if (RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$', caseSensitive: false)
        .hasMatch(s.split('.').first.trim())) {
      s = '_$s';
    }
    return s;
  }

  /// Downloads [url] into the download folder ([sub] below it) and returns
  /// the file.
  static Future<File> saveUrl(String url, String fileName,
      {String? sub, http.Client? client}) async {
    final dir = await downloadFolder(sub: sub);
    final c = client ?? http.Client();
    try {
      final r = await c.get(Uri.parse(url));
      if (r.statusCode != 200) {
        throw HttpException('HTTP ${r.statusCode}', uri: Uri.parse(url));
      }
      final f =
          File('${dir.path}${Platform.pathSeparator}${safeName(fileName)}');
      await f.writeAsBytes(r.bodyBytes, flush: true);
      return f;
    } finally {
      if (client == null) c.close();
    }
  }

  /// Opens [path] (a file or folder) in Explorer, selecting a file.
  static Future<void> reveal(String path) async {
    try {
      if (Platform.isWindows) {
        final isFile = FileSystemEntity.isFileSync(path);
        await Process.start(
            'explorer.exe', isFile ? ['/select,', path] : [path]);
      } else if (Platform.isLinux) {
        final dir =
            FileSystemEntity.isFileSync(path) ? File(path).parent.path : path;
        await Process.start('xdg-open', [dir]);
      }
    } catch (e) {
      debugPrint('[files] reveal failed: $e');
    }
  }

  /// Opens [path] with its default app.
  static Future<void> open(String path) async {
    try {
      if (Platform.isWindows) {
        await Process.start('cmd', ['/c', 'start', '', path],
            runInShell: false);
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [path]);
      }
    } catch (e) {
      debugPrint('[files] open failed: $e');
    }
  }
}
