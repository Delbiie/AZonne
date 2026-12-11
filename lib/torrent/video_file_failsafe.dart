/// AZonne 4.7.5 item F3: the torrent file-list failsafe.
///
/// Runs on the metadata alone (the engine holds the torrent, no payload
/// piece is wanted yet). Picks the one file worth streaming, validating
/// the add-on's fileIdx / behaviorHints.filename instead of trusting
/// them, or rejects the whole torrent before a byte of video downloads:
///
/// * only real video containers (mkv mp4 m4v avi webm mov ts m2ts wmv);
/// * no samples, trailers, extras, featurettes;
/// * archives (rar zip 7z), disc images (iso) and programs/shortcuts
///   (exe scr lnk ...) are never played; a torrent that ships a program
///   is rejected outright (the classic fake-movie + "codec.exe");
/// * the size must fit the runtime and resolution (a 30 MB "2 h 1080p
///   movie" is rejected);
/// * season packs: the file for SxxEyy / 1x02 / "Episode 2" / " - 02 ",
///   else the largest valid video.
library;

import 'dart:math' as math;

import 'torrent_engine.dart';

const Set<String> allowedVideoExtensions = <String>{
  'mkv', 'mp4', 'm4v', 'avi', 'webm', 'mov', 'ts', 'm2ts', 'wmv', //
};

/// Never streamed; [dangerousExtensions] also reject the whole torrent.
const Set<String> archiveExtensions = <String>{
  'rar', 'zip', '7z', 'iso', 'img', 'bin', 'r00', 'r01', 'tar', 'gz', //
};
const Set<String> incompleteExtensions = <String>{
  'part', '!qb', 'bc!', 'crdownload', 'tmp',
};
const Set<String> dangerousExtensions = <String>{
  'exe', 'scr', 'lnk', 'bat', 'cmd', 'com', 'msi', 'vbs', 'vbe', 'js', //
  'jse', 'ps1', 'pif', 'hta', 'jar', 'apk', 'cpl', 'wsf', 'reg', 'dll', //
};

/// Minimum believable average bitrate per resolution, kbit/s (a heavily
/// compressed but real encode stays above these).
int minKbpsFor(int? height) {
  final h = height ?? 0;
  if (h >= 2000) return 3000;
  if (h >= 1000) return 900;
  if (h >= 700) return 450;
  if (h >= 400) return 220;
  return 150;
}

/// Why a file was not taken.
enum FileRejection {
  notVideo,
  extra,
  archive,
  program,
  tooSmall,
  wrongEpisode,
}

class FileCheck {
  const FileCheck(this.file, this.rejection, [this.detail = '']);
  final TorrentFileInfo file;
  final FileRejection? rejection;
  final String detail;
  bool get ok => rejection == null;
}

/// The failsafe's answer for one torrent.
class FileVerdict {
  const FileVerdict._(
      this.file, this.reason, this.checks, this.hintUsed, this.hintRejected);

  /// The file to stream (null: reject the torrent).
  final TorrentFileInfo? file;

  /// Why the torrent was rejected, or why the hint was overruled.
  final String reason;
  final List<FileCheck> checks;

  /// The add-on's fileIdx/filename was valid and taken.
  final bool hintUsed;

  /// The add-on pointed at a file the failsafe refused (a sample, a
  /// wrong episode, a mislabelled file).
  final bool hintRejected;

  bool get ok => file != null;
  int? get index => file?.index;

  @override
  String toString() => ok
      ? 'file #${file!.index} ${file!.path}${hintRejected ? ' (hint overruled: $reason)' : ''}'
      : 'rejected: $reason';
}

String _ext(String path) {
  final base = path.split(RegExp(r'[\\/]')).last;
  final dot = base.lastIndexOf('.');
  return dot < 0 ? '' : base.substring(dot + 1).toLowerCase();
}

String _base(String path) => path.split(RegExp(r'[\\/]')).last;

final RegExp _extraWord = RegExp(
    r'(^|[^a-z0-9])(sample|trailer|teaser|extras?|featurettes?|bonus|'
    r'behind[ ._-]the[ ._-]scenes|deleted[ ._-]scenes?|making[ ._-]of|'
    r'interviews?|promo|bloopers?|gag[ ._-]reel|short[ ._-]films?|'
    r'specials?[ ._-]features?|proof|rarbg\.com)([^a-z0-9]|$)',
    caseSensitive: false);

final RegExp _extraDir = RegExp(
    r'^(samples?|trailers?|extras?|featurettes?|bonus|behind the scenes|'
    r'deleted scenes|interviews?|specials?|other|shorts?)$',
    caseSensitive: false);

/// (season, episode) numbers named in [name], or null.
List<(int?, int)> episodesIn(String name) {
  final out = <(int?, int)>[];
  final n = _base(name);
  for (final m in RegExp(r'[Ss](\d{1,2})[ ._-]?((?:[Ee]\d{1,3}[-]?)+)')
      .allMatches(n)) {
    final s = int.parse(m.group(1)!);
    for (final e in RegExp(r'\d{1,3}').allMatches(m.group(2)!)) {
      out.add((s, int.parse(e.group(0)!)));
    }
    // S01E01-E03: the range.
    final r = RegExp(r'[Ee](\d{1,3})-[Ee]?(\d{1,3})').firstMatch(m.group(2)!);
    if (r != null) {
      final a = int.parse(r.group(1)!), b = int.parse(r.group(2)!);
      for (var e = a + 1; e < b && b - a < 30; e++) {
        out.add((s, e));
      }
    }
  }
  if (out.isNotEmpty) return out;
  final deSeasonEp = RegExp(
          r'(?<![a-z0-9])(?:staffel|st\.?)[ ._-]?(\d{1,2})[ ._-]+(?:folge|episode|ep\.?)[ ._-]?(\d{1,3})(?![0-9])',
          caseSensitive: false)
      .firstMatch(n);
  if (deSeasonEp != null) {
    return <(int?, int)>[
      (int.parse(deSeasonEp.group(1)!), int.parse(deSeasonEp.group(2)!)),
    ];
  }
  final x = RegExp(r'(?<![0-9])(\d{1,2})x(\d{2,3})(?![0-9])').firstMatch(n);
  if (x != null) {
    return <(int?, int)>[(int.parse(x.group(1)!), int.parse(x.group(2)!))];
  }
  final ep = RegExp(
          r'(?<![a-z0-9])(?:episode|folge|ep|e)[ ._-]?(\d{1,3})(?![0-9])',
          caseSensitive: false)
      .firstMatch(n);
  if (ep != null) return <(int?, int)>[(null, int.parse(ep.group(1)!))];
  // Anime style "Show - 02 [1080p].mkv".
  final dash = RegExp(r' - (\d{2,3})(?:v\d)?[ ._\[(]').firstMatch(n);
  if (dash != null) return <(int?, int)>[(null, int.parse(dash.group(1)!))];
  return out;
}

/// The season named by a folder ("Season 2", "S02").
int? seasonOfPath(String path) {
  final parts = path.split(RegExp(r'[\\/]'));
  for (final p in parts.take(parts.length - 1)) {
    final m = RegExp(r'(?:season|staffel|s)[ ._-]?(\d{1,2})(?![0-9])',
            caseSensitive: false)
        .firstMatch(p);
    if (m != null) return int.parse(m.group(1)!);
  }
  return null;
}

int? _heightIn(String name) {
  final m = RegExp(r'(?<![0-9])(2160|1440|1080|720|576|480|360)[pi]',
          caseSensitive: false)
      .firstMatch(name);
  if (m != null) return int.parse(m.group(1)!);
  if (RegExp(r'\b(4k|uhd)\b', caseSensitive: false).hasMatch(name)) {
    return 2160;
  }
  return null;
}

/// Picks the file to stream from [files] (the torrent's metadata).
///
/// [fileIdxHint]/[fileNameHint] are the add-on's (Stremio fileIdx and
/// behaviorHints.filename); [season]/[episode] the wanted episode (null
/// for a movie); [runtime] the title's (or episode's) runtime; [height]
/// the resolution the stream claims. [minRuntime] stands in when the
/// runtime is unknown (episodes ~20 min, films ~70 min).
FileVerdict pickVideoFile(
  List<TorrentFileInfo> files, {
  int? fileIdxHint,
  String? fileNameHint,
  int? season,
  int? episode,
  Duration? runtime,
  int? height,
}) {
  if (files.isEmpty) {
    return const FileVerdict._(
        null, 'the torrent lists no files', <FileCheck>[], false, false);
  }
  final wantedRuntime = runtime ??
      (episode != null
          ? const Duration(minutes: 20)
          : const Duration(minutes: 70));
  final largestVideo = files
      .where((f) => allowedVideoExtensions.contains(_ext(f.path)))
      .fold<int>(0, (m, f) => math.max(m, f.size));

  FileCheck check(TorrentFileInfo f) {
    final ext = _ext(f.path);
    if (incompleteExtensions.contains(ext)) {
      return FileCheck(f, FileRejection.notVideo, ext);
    }
    if (archiveExtensions.contains(ext) ||
        RegExp(r'^r\d\d$').hasMatch(ext) ||
        RegExp(r'^\d{3}$').hasMatch(ext)) {
      return FileCheck(f, FileRejection.archive, ext);
    }
    if (!allowedVideoExtensions.contains(ext)) {
      return FileCheck(f, FileRejection.notVideo, ext);
    }
    final dirs = f.path.split(RegExp(r'[\\/]'));
    final inExtraDir =
        dirs.take(dirs.length - 1).any((d) => _extraDir.hasMatch(d.trim()));
    final named = _extraWord.hasMatch(_base(f.path));
    // A name hit alone is not enough for the main file of the torrent
    // (a film called "Trailer Park ..."): only a smaller file, or one in
    // an extras folder, is an extra.
    if (inExtraDir || (named && f.size < largestVideo * .6)) {
      return FileCheck(f, FileRejection.extra,
          inExtraDir ? 'in an extras folder' : 'named like an extra');
    }
    final h = height ?? _heightIn(f.path);
    final minBytes = minKbpsFor(h) * 1000 / 8 * wantedRuntime.inSeconds;
    if (f.size < minBytes) {
      return FileCheck(
          f,
          FileRejection.tooSmall,
          '${(f.size / 1048576).toStringAsFixed(0)} MB is too small for '
          '${wantedRuntime.inMinutes} min${h == null ? '' : ' at ${h}p'}');
    }
    return FileCheck(f, null);
  }

  // A program anywhere fails the whole torrent; the other files are still
  // checked so the list shows why each one would not have played.
  final programs =
      files.where((f) => dangerousExtensions.contains(_ext(f.path)));
  if (programs.isNotEmpty) {
    return FileVerdict._(
        null,
        'contains a program or shortcut (${_base(programs.first.path)})',
        <FileCheck>[
          for (final f in files)
            dangerousExtensions.contains(_ext(f.path))
                ? FileCheck(f, FileRejection.program)
                : check(f)
        ],
        false,
        false);
  }
  final passwordHint = files.where((f) {
    final b = _base(f.path).toLowerCase();
    return b.contains('password') && (b.endsWith('.txt') || b.endsWith('.url'));
  });
  if (passwordHint.isNotEmpty &&
      files.any((f) => archiveExtensions.contains(_ext(f.path)))) {
    return FileVerdict._(
        null,
        'password-protected archive (${_base(passwordHint.first.path)})',
        <FileCheck>[for (final f in files) check(f)],
        false,
        false);
  }

  var checks = <FileCheck>[for (final f in files) check(f)];
  var valid = <FileCheck>[
    for (final c in checks)
      if (c.ok) c
  ];

  // Episodes: mark files that name another episode.
  if (episode != null) {
    checks = <FileCheck>[
      for (final c in checks)
        if (c.ok &&
            !_isEpisode(c.file.path, season, episode) &&
            episodesIn(c.file.path).isNotEmpty)
          FileCheck(c.file, FileRejection.wrongEpisode,
              'names ${episodesIn(c.file.path).first}')
        else
          c
    ];
    valid = <FileCheck>[
      for (final c in checks)
        if (c.ok) c
    ];
  }

  TorrentFileInfo? hinted;
  if (fileIdxHint != null) {
    for (final f in files) {
      if (f.index == fileIdxHint) hinted = f;
    }
  }
  if (hinted == null && fileNameHint != null && fileNameHint.isNotEmpty) {
    final want = _base(fileNameHint).toLowerCase();
    for (final f in files) {
      if (_base(f.path).toLowerCase() == want) hinted = f;
    }
  }
  // The add-on's file, when it passes every check.
  if (hinted != null) {
    final hc = checks.firstWhere((c) => c.file.index == hinted!.index);
    // For an episode, a hinted file that names no episode is still taken
    // (the add-on knows the pack); one that names another is not.
    if (hc.ok) {
      return FileVerdict._(hinted, '', checks, true, false);
    }
  }
  final why = hinted == null
      ? ''
      : 'the add-on\'s file ${_base(hinted.path)} '
          '${checks.firstWhere((c) => c.file.index == hinted!.index).detail.isEmpty ? checks.firstWhere((c) => c.file.index == hinted!.index).rejection!.name : checks.firstWhere((c) => c.file.index == hinted!.index).detail}';

  TorrentFileInfo? pick;
  if (episode != null) {
    final exact = valid.where((c) => _isEpisode(c.file.path, season, episode));
    if (exact.isNotEmpty) {
      pick = exact.reduce((a, b) => a.file.size >= b.file.size ? a : b).file;
    }
  }
  if (pick == null && valid.isNotEmpty) {
    pick = valid.reduce((a, b) => a.file.size >= b.file.size ? a : b).file;
  }
  if (pick == null) {
    final counts = <FileRejection, int>{};
    for (final c in checks) {
      if (c.rejection != null) {
        counts[c.rejection!] = (counts[c.rejection!] ?? 0) + 1;
      }
    }
    final small = checks.where((c) => c.rejection == FileRejection.tooSmall);
    return FileVerdict._(
        null,
        small.isNotEmpty && counts.length == 1
            ? 'no valid video: ${small.first.detail}'
            : 'no valid video file (${counts.entries.map((e) => '${e.value} ${e.key.name}').join(', ')})',
        checks,
        false,
        hinted != null);
  }
  return FileVerdict._(pick, why, checks, false, hinted != null);
}

bool _isEpisode(String path, int? season, int episode) {
  final eps = episodesIn(path);
  final folderSeason = seasonOfPath(path);
  for (final (s, e) in eps) {
    if (e != episode) continue;
    final ss = s ?? folderSeason;
    if (season == null || ss == null || ss == season) return true;
  }
  return false;
}
