// 4.8.1 S4: names for recognised files, Plex/Jellyfin/Kodi style:
//   Movies:   "Title (Year).ext"
//   Episodes: "Show Title (Year) - S02E03 - Episode Title.ext"
// optionally in "Movies\Title (Year)\" / "Series\Show (Year)\Season 02\"
// below the watch folder. Windows rules: no <>:"/\|?* or control
// characters, no trailing dot or blank, no reserved device names, and the
// whole path within MAX_PATH (the episode title is shortened first).

/// Windows' MAX_PATH (260) minus the terminating NUL.
const int maxWindowsPath = 259;

const Set<String> _reserved = <String>{
  'CON', 'PRN', 'AUX', 'NUL', //
  'COM1', 'COM2', 'COM3', 'COM4', 'COM5', 'COM6', 'COM7', 'COM8', 'COM9',
  'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9',
};

/// One name part (title, episode title) made safe for a Windows file or
/// folder name. "Mission: Impossible" → "Mission - Impossible",
/// "AC/DC" → "AC-DC", "What If...?" → "What If...", umlauts stay.
String sanitizeNamePart(String s) {
  var v = s
      .replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ')
      .replaceAll(RegExp(r'\s*:\s*'), ' - ')
      .replaceAll(RegExp(r'[/\\|]'), '-')
      .replaceAll('"', "'")
      .replaceAll('<', '(')
      .replaceAll('>', ')')
      .replaceAll(RegExp(r'[?*]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'( - )+'), ' - ')
      .trim();
  v = v.replaceAll(RegExp(r'^(- )+|( -)+$'), '').trim();
  v = v.replaceAll(RegExp(r'[. ]+$'), '');
  return v;
}

/// A whole file or folder name: [sanitizeNamePart] plus the reserved
/// device names ("CON", "nul.txt" → "CON_", "nul_.txt").
String sanitizeFileName(String name) {
  var v = sanitizeNamePart(name);
  if (v.isEmpty) v = '_';
  final dot = v.indexOf('.');
  final stem = dot < 0 ? v : v.substring(0, dot);
  if (_reserved.contains(stem.toUpperCase().trim())) {
    v = dot < 0 ? '${stem}_' : '${stem}_${v.substring(dot)}';
  }
  return v;
}

String _two(int n) => n.toString().padLeft(2, '0');

String _withYear(String title, int? year) =>
    year == null ? title : '$title ($year)';

/// "Title (Year)" (no extension).
String movieBaseName(String title, int? year) =>
    sanitizeFileName(_withYear(sanitizeNamePart(title), year));

/// "Show (Year) - S02E03 - Episode Title" (no extension). An empty
/// episode title is left out.
String episodeBaseName(String show, int? year, int season, int episode,
    [String? episodeTitle]) {
  final et = sanitizeNamePart(episodeTitle ?? '');
  final head =
      '${_withYear(sanitizeNamePart(show), year)} - S${_two(season)}E${_two(episode)}';
  return sanitizeFileName(et.isEmpty ? head : '$head - $et');
}

/// The extension of [path] with its dot ("" when there is none).
String extensionOf(String path) {
  final name = baseNameOf(path);
  final i = name.lastIndexOf('.');
  return i <= 0 ? '' : name.substring(i);
}

/// The file name of [path] (either separator).
String baseNameOf(String path) {
  final i = path.lastIndexOf(RegExp(r'[\\/]'));
  return i < 0 ? path : path.substring(i + 1);
}

/// The folder of [path] (without the trailing separator).
String dirNameOf(String path) {
  final i = path.lastIndexOf(RegExp(r'[\\/]'));
  return i < 0 ? '' : path.substring(0, i);
}

/// The separator [path] uses.
String separatorOf(String path) => path.contains(r'\') ? r'\' : '/';

/// Where a recognised file should go and how it should be called.
class NamingInput {
  const NamingInput({
    required this.isEpisode,
    required this.title,
    this.year,
    this.season,
    this.episode,
    this.episodeTitle,
  });
  final bool isEpisode;

  /// The movie's or show's title (app language, English fallback).
  final String title;
  final int? year;
  final int? season;
  final int? episode;
  final String? episodeTitle;

  bool get complete =>
      title.trim().isNotEmpty &&
      (!isEpisode || (season != null && episode != null));
}

/// The target path for [currentPath] named after [n]; null when [n] is
/// not enough for a name. With [folders], the file goes into
/// "Movies\Title (Year)\" or "Series\Show (Year)\Season 02\" under
/// [root] (its watch folder; the file's folder when null). The result
/// stays within [maxPath]: the episode title is shortened first, then
/// left out, then the title itself is shortened.
String? targetPath(String currentPath, NamingInput n,
    {bool folders = false, String? root, int maxPath = maxWindowsPath}) {
  if (!n.complete) return null;
  final sep = separatorOf(currentPath);
  final ext = extensionOf(currentPath).toLowerCase();
  var base = root ?? dirNameOf(currentPath);
  while (base.length > 3 && (base.endsWith(r'\') || base.endsWith('/'))) {
    base = base.substring(0, base.length - 1);
  }
  String dirFor(String title) {
    if (!folders) return dirNameOf(currentPath);
    if (!n.isEpisode) {
      return '$base${sep}Movies$sep${movieBaseName(title, n.year)}';
    }
    return '$base${sep}Series$sep${movieBaseName(title, n.year)}'
        '${sep}Season ${_two(n.season!)}';
  }

  String nameFor(String title, String? epTitle) => n.isEpisode
      ? episodeBaseName(title, n.year, n.season!, n.episode!, epTitle)
      : movieBaseName(title, n.year);

  // Room for " (99)" (collisions) and the longest sidecar ending.
  const reserve = 5 + 12;
  String build(String title, String? epTitle) =>
      '${dirFor(title)}$sep${nameFor(title, epTitle)}$ext';
  bool fits(String p) => p.length + reserve <= maxPath;

  var title = n.title;
  var ep = n.episodeTitle;
  var p = build(title, ep);
  if (fits(p)) return p;
  if (n.isEpisode && ep != null && ep.isNotEmpty) {
    final over = p.length + reserve - maxPath;
    final keep = sanitizeNamePart(ep).length - over - 1; // + the ellipsis
    if (keep >= 8) {
      final short = '${sanitizeNamePart(ep).substring(0, keep).trimRight()}…';
      p = build(title, short);
      if (fits(p)) return p;
    }
    ep = null;
    p = build(title, null);
    if (fits(p)) return p;
  }
  // Still too long (a very deep folder): shorten the title.
  while (title.length > 12 && !fits(p)) {
    title = '${title.substring(0, title.length - 6).trimRight()}…';
    p = build(title, ep);
  }
  return fits(p) ? p : null;
}

/// [path] with " (2)", " (3)", … before the extension until [exists]
/// says it is free (never overwrites).
Future<String> freePath(String path, Future<bool> Function(String) exists,
    {int max = 99}) async {
  if (!await exists(path)) return path;
  final ext = extensionOf(path);
  final stem = path.substring(0, path.length - ext.length);
  for (var i = 2; i <= max; i++) {
    final c = '$stem ($i)$ext';
    if (!await exists(c)) return c;
  }
  throw StateError('no free name for $path');
}

/// The endings a file's companions use: "Name.srt", "Name.de.forced.srt",
/// "Name-poster.jpg", "Name.nfo".
const List<String> sidecarExtensions = <String>[
  '.srt', '.ass', '.ssa', '.sub', '.idx', '.sup', '.vtt', '.nfo', //
];
const List<String> sidecarSuffixes = <String>[
  '-poster.jpg', '-poster.png', '-fanart.jpg', '-thumb.jpg', '-landscape.jpg',
];

/// Whether [fileName] belongs to the video called [videoStem] (its name
/// without the extension); returns the part after the stem (".de.srt",
/// "-poster.jpg") or null.
String? sidecarTail(String fileName, String videoStem) {
  final f = fileName.toLowerCase();
  final s = videoStem.toLowerCase();
  if (!f.startsWith(s) || f.length == s.length) return null;
  final tail = fileName.substring(videoStem.length);
  final tl = tail.toLowerCase();
  for (final x in sidecarSuffixes) {
    if (tl == x) return tail;
  }
  if (!tl.startsWith('.')) return null;
  for (final x in sidecarExtensions) {
    if (!tl.endsWith(x)) continue;
    // ".srt", or a short language / "forced" / "sdh" part before it.
    final mid = tl.substring(0, tl.length - x.length);
    if (mid.isEmpty ||
        RegExp(r'^(\.[a-z0-9_-]{1,12}){1,3}$').hasMatch(mid)) {
      return tail;
    }
  }
  return null;
}

/// The two name templates as an example (the settings preview).
({String movie, String episode}) namingPreview({bool folders = false}) {
  const root = r'D:\Filme';
  final m = targetPath(
      r'D:\Filme\x.mkv',
      const NamingInput(
          isEpisode: false, title: 'Die Verurteilten', year: 1994),
      folders: folders,
      root: root)!;
  final e = targetPath(
      r'D:\Filme\x.mkv',
      const NamingInput(
          isEpisode: true,
          title: 'Breaking Bad',
          year: 2008,
          season: 2,
          episode: 3,
          episodeTitle: 'Bit by a Dead Bee'),
      folders: folders,
      root: root)!;
  String rel(String p) => p.substring(root.length + 1);
  return (movie: rel(m), episode: rel(e));
}
