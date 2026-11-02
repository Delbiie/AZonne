// Hands a stream to mpv or VLC (Settings › PC › External player), with its
// request headers, the start position and a subtitle.
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'desktop_settings.dart';

class ExternalLaunch {
  const ExternalLaunch({
    required this.url,
    this.headers = const <String, String>{},
    this.title,
    this.start,
    this.subtitleUrl,
  });
  final String url;
  final Map<String, String> headers;
  final String? title;
  final Duration? start;
  final String? subtitleUrl;
}

class ExternalPlayerLauncher {
  /// Typical install folders, looked at when no path is set.
  static List<String> candidates(ExternalPlayer p) {
    if (!Platform.isWindows) {
      return p == ExternalPlayer.vlc ? ['vlc'] : ['mpv'];
    }
    final pf = Platform.environment['ProgramFiles'] ?? r'C:\Program Files';
    final pf86 =
        Platform.environment['ProgramFiles(x86)'] ?? r'C:\Program Files (x86)';
    final local = Platform.environment['LOCALAPPDATA'] ?? '';
    final home = Platform.environment['USERPROFILE'] ?? '';
    return switch (p) {
      ExternalPlayer.vlc => [
          '$pf\\VideoLAN\\VLC\\vlc.exe',
          '$pf86\\VideoLAN\\VLC\\vlc.exe',
          'vlc.exe'
        ],
      ExternalPlayer.mpv => [
          '$local\\Programs\\mpv\\mpv.exe',
          '$home\\scoop\\apps\\mpv\\current\\mpv.exe',
          '$pf\\mpv\\mpv.exe',
          'mpv.exe'
        ],
      _ => const [],
    };
  }

  static String? resolve(DesktopSettings s, ExternalPlayer p) {
    if (s.externalPlayerPath.isNotEmpty) return s.externalPlayerPath;
    for (final c in candidates(p)) {
      if (!c.contains(Platform.pathSeparator) || File(c).existsSync()) return c;
    }
    return null;
  }

  /// The command line for [p] (pure, tested).
  static List<String> arguments(ExternalPlayer p, ExternalLaunch l) {
    final ua = l.headers.entries
        .where((e) => e.key.toLowerCase() == 'user-agent')
        .map((e) => e.value)
        .firstOrNull;
    final referer = l.headers.entries
        .where((e) => e.key.toLowerCase() == 'referer')
        .map((e) => e.value)
        .firstOrNull;
    if (p == ExternalPlayer.vlc) {
      return [
        if (l.title != null) '--meta-title=${l.title}',
        if (l.start != null && l.start! > Duration.zero)
          '--start-time=${l.start!.inSeconds}',
        if (l.subtitleUrl != null) '--input-slave=${l.subtitleUrl}',
        l.url,
        // Item options follow the link they belong to.
        if (ua != null) ':http-user-agent=$ua',
        if (referer != null) ':http-referrer=$referer',
      ];
    }
    final other = l.headers.entries
        .where((e) =>
            !const {'user-agent', 'referer'}.contains(e.key.toLowerCase()))
        .map((e) => '${e.key}: ${e.value.replaceAll(',', r'\,')}')
        .toList();
    return [
      '--force-window=immediate',
      if (l.title != null) '--force-media-title=${l.title}',
      if (ua != null) '--user-agent=$ua',
      if (referer != null) '--referrer=$referer',
      if (other.isNotEmpty) '--http-header-fields=${other.join(',')}',
      if (l.start != null && l.start! > Duration.zero)
        '--start=${l.start!.inSeconds}',
      if (l.subtitleUrl != null) '--sub-file=${l.subtitleUrl}',
      l.url,
    ];
  }

  /// Starts the player; false when none is configured or found.
  static Future<bool> launch(ExternalLaunch l,
      {DesktopSettings? settings, ExternalPlayer? player}) async {
    final s = settings ?? DesktopSettings.instance;
    var p = player ?? s.externalPlayer;
    if (p == ExternalPlayer.none) p = ExternalPlayer.mpv;
    final exe = resolve(s, p);
    if (exe == null) return false;
    // A custom path is treated like mpv unless it is VLC.
    final kind = p == ExternalPlayer.custom
        ? (exe.toLowerCase().contains('vlc')
            ? ExternalPlayer.vlc
            : ExternalPlayer.mpv)
        : p;
    try {
      await Process.start(exe, arguments(kind, l),
          mode: ProcessStartMode.detached);
      return true;
    } catch (e) {
      debugPrint('[external] $exe: $e');
      return false;
    }
  }
}
