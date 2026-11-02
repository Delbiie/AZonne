// Reads title, year, season and episode out of a video file's name and its
// folders: "Show.S02E03.1080p", "Show 2x03", "Staffel 2 Folge 3",
// "Season 02\Episode 3", "Movie (1999)", "Film.2010.German.DL.mkv".

/// What a file name says.
class ParsedName {
  const ParsedName({
    required this.title,
    this.year,
    this.season,
    this.episode,
    this.episodeEnd,
    this.fromFolder = false,
  });

  /// The cleaned title ("The Office", "Der Pate"); may be empty.
  final String title;
  final int? year;
  final int? season;
  final int? episode;

  /// The last episode of a double episode ("S01E01E02" → 2).
  final int? episodeEnd;

  /// The title came from a folder rather than the file name.
  final bool fromFolder;

  bool get isEpisode => episode != null;

  /// How much the name alone says, 0..1: the prior's strength.
  double get strength {
    if (title.isEmpty) return 0.1;
    if (isEpisode) return season != null ? 0.7 : 0.45;
    return year != null ? 0.6 : 0.4;
  }

  @override
  String toString() => 'ParsedName($title, y=$year, s=$season, e=$episode)';
}

const _junk = <String>{
  '480p',
  '540p',
  '576p',
  '720p',
  '1080p',
  '1080i',
  '2160p',
  '4k',
  'uhd',
  'hdr',
  'hdr10',
  'dv',
  'dovi',
  'sdr',
  'bluray',
  'blu',
  'bdrip',
  'brrip',
  'bd',
  'remux',
  'web',
  'webrip',
  'webdl',
  'dl',
  'hdtv',
  'dvdrip',
  'dvd',
  'x264',
  'x265',
  'h264',
  'h265',
  'hevc',
  'avc',
  'xvid',
  'divx',
  'av1',
  'aac',
  'ac3',
  'eac3',
  'dd',
  'dd5',
  'ddp',
  'ddp5',
  'dts',
  'dtshd',
  'truehd',
  'atmos',
  'flac',
  'mp3',
  'german',
  'deutsch',
  'english',
  'eng',
  'ger',
  'multi',
  'dual',
  'subbed',
  'dubbed',
  'proper',
  'repack',
  'extended',
  'unrated',
  'uncut',
  'directors',
  'remastered',
  'internal',
  'complete',
  'imax',
  'hybrid',
  '10bit',
  '8bit',
  'nf',
  'amzn',
  'dsnp',
  'atvp',
  'hmax',
  'limited',
  'retail',
};

final _sxe = RegExp(
    r'(?:^|[^a-z0-9])s(\d{1,2})[ ._-]*e(\d{1,3})(?:[ ._-]*-?e?(\d{1,3}))?(?=[^0-9]|$)',
    caseSensitive: false);
final _nxn = RegExp(r'(?:^|[^a-z0-9])(\d{1,2})x(\d{2,3})(?=[^0-9]|$)',
    caseSensitive: false);
final _staffelFolge = RegExp(
    r'(?:staffel|season|st\.?)[ ._-]*(\d{1,2})[ ._,-]*(?:folge|episode|episoden|ep\.?|e|teil)[ ._-]*(\d{1,3})',
    caseSensitive: false);
final _episodeOnly = RegExp(
    r'(?:^|[^a-z])(?:folge|episode|ep\.?|e)[ ._-]*(\d{1,3})(?=[^0-9]|$)',
    caseSensitive: false);
final _seasonFolder = RegExp(
    r'^(?:staffel|season|series|serie|st\.?|s)[ ._-]*(\d{1,2})(?:\b|$)',
    caseSensitive: false);
final _year = RegExp(r'(?:^|[^0-9])((?:19|20)\d{2})(?=[^0-9]|$)');

/// [path]: the file path (either separator). The parent folders give the
/// season ("Staffel 2") and the series title when the file name has none.
ParsedName parseMediaName(String path) {
  final parts =
      path.split(RegExp(r'[\\/]+')).where((p) => p.isNotEmpty).toList();
  final file = parts.isEmpty ? path : parts.last;
  final dot = file.lastIndexOf('.');
  final stem =
      dot > 0 && file.length - dot <= 5 ? file.substring(0, dot) : file;
  final folders =
      parts.length > 1 ? parts.sublist(0, parts.length - 1) : <String>[];

  int? season, episode, end;
  int cut = -1; // where the title ends in the stem
  var m = _sxe.firstMatch(stem);
  if (m != null) {
    season = int.parse(m.group(1)!);
    episode = int.parse(m.group(2)!);
    final e2 = m.group(3);
    if (e2 != null) end = int.parse(e2);
    cut = m.start;
  } else if ((m = _staffelFolge.firstMatch(stem)) != null) {
    season = int.parse(m!.group(1)!);
    episode = int.parse(m.group(2)!);
    cut = m.start;
  } else if ((m = _nxn.firstMatch(stem)) != null &&
      !_looksLikeResolution(stem, m!)) {
    season = int.parse(m.group(1)!);
    episode = int.parse(m.group(2)!);
    cut = m.start;
  }

  // Season from a folder ("Staffel 2", "Season 02", "S2").
  int? folderSeason;
  var seasonFolderIndex = -1;
  for (var i = folders.length - 1; i >= 0 && i >= folders.length - 2; i--) {
    final f = _seasonFolder.firstMatch(_spaced(folders[i]).trim());
    if (f != null) {
      folderSeason = int.parse(f.group(1)!);
      seasonFolderIndex = i;
      break;
    }
  }
  if (episode == null) {
    final e = _episodeOnly.firstMatch(stem);
    if (e != null && (folderSeason != null || _wordy(stem, e))) {
      episode = int.parse(e.group(1)!);
      season = folderSeason;
      cut = e.start;
    }
  }
  season ??= episode != null ? folderSeason : null;

  // Year: the last plausible one that isn't the whole title.
  int? year;
  var yearAt = -1;
  for (final y in _year.allMatches(stem)) {
    final v = int.parse(y.group(1)!);
    if (v < 1900 || v > DateTime.now().year + 1) continue;
    final at = y.start + (y.group(0)!.length - 4);
    // "2012.mkv" is a title; "2001 A Space Odyssey 1968" keeps 1968.
    if (at == 0) continue;
    year = v;
    yearAt = at;
  }

  var titleEnd = stem.length;
  if (cut >= 0) titleEnd = cut;
  if (yearAt > 0 && yearAt < titleEnd) titleEnd = yearAt;
  var title = _clean(stem.substring(0, titleEnd));

  var fromFolder = false;
  if (title.isEmpty || (episode != null && _onlyNumbers(title))) {
    // "S01E02.mkv" in "Dark\Staffel 1\": the series folder names it.
    final idx = seasonFolderIndex > 0
        ? seasonFolderIndex - 1
        : (seasonFolderIndex == 0 ? -1 : folders.length - 1);
    if (idx >= 0) {
      final f = folders[idx];
      final fy = _year.firstMatch(f);
      title = _clean(fy != null && fy.start > 0 ? f.substring(0, fy.start) : f);
      year ??= fy != null && fy.start > 0 ? int.parse(fy.group(1)!) : null;
      fromFolder = title.isNotEmpty;
    }
  }
  return ParsedName(
    title: title,
    year: year,
    season: season,
    episode: episode,
    episodeEnd: end != null && episode != null && end > episode ? end : null,
    fromFolder: fromFolder,
  );
}

bool _looksLikeResolution(String s, RegExpMatch m) {
  final v = m.group(0)!.toLowerCase();
  return v.contains('1920x') || v.contains('1280x') || v.contains('3840x');
}

/// "Folge 3" / "Episode 3" spelled out (a bare "E3" needs a season folder).
bool _wordy(String stem, RegExpMatch e) {
  final w = e.group(0)!.toLowerCase();
  return w.contains('folge') || w.contains('episode');
}

bool _onlyNumbers(String s) => RegExp(r'^[\d\s]+$').hasMatch(s);

String _spaced(String s) => s.replaceAll(RegExp(r'[._]+'), ' ');

String _clean(String raw) {
  var s = raw
      .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
      .replaceAll(RegExp(r'\{[^}]*\}'), ' ');
  s = _spaced(s).replaceAll(RegExp(r'[()]'), ' ');
  final words = <String>[];
  for (final w in s.split(RegExp(r'\s+'))) {
    if (w.isEmpty) continue;
    final k = w.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (_junk.contains(k)) break; // the release tags start here
    words.add(w);
  }
  return words.join(' ').replaceAll(RegExp(r'^[\s\-–]+|[\s\-–,]+$'), '').trim();
}
