// The local files library (4.8.0, Windows): what is known about each video
// file in the watch folders and which movie or episode it is.

/// Where a file's assignment stands.
enum MatchStatus {
  /// Recognised with at least the auto-assign confidence.
  auto,

  /// A guess below the threshold: the user should confirm it.
  needsReview,

  /// Set by hand; recognition never overwrites it.
  manual,

  /// The user chose to leave it out of the library.
  ignored,

  /// Nothing found yet.
  unmatched;

  static MatchStatus parse(String? s) => MatchStatus.values
      .firstWhere((v) => v.name == s, orElse: () => MatchStatus.unmatched);

  /// Shown in the library ("matched" covers auto and manual).
  bool get matched => this == auto || this == manual;
}

/// What decided the assignment (the strongest evidence used).
enum MatchMethod {
  filename,
  duration,
  ai,
  manual,

  /// 4.8.1: ids from an .nfo next to the file (100 %, no AI).
  nfo;

  static MatchMethod parse(String? s) => MatchMethod.values
      .firstWhere((v) => v.name == s, orElse: () => MatchMethod.filename);
}

/// One movie or episode a file is assigned to.
class LocalMatch {
  const LocalMatch({
    required this.tmdbId,
    required this.type,
    this.imdbId,
    this.season,
    this.episode,
    required this.title,
    this.episodeTitle,
    this.year,
    this.posterPath,
    required this.confidence,
    required this.method,
  });

  final int tmdbId;

  /// 'movie' or 'tv'.
  final String type;

  /// The movie's or series' IMDb id ("tt0295297"), so add-on items and
  /// Stremio-style ids find the file too.
  final String? imdbId;
  final int? season;
  final int? episode;
  final String title;
  final String? episodeTitle;
  final int? year;
  final String? posterPath;

  /// 0..1.
  final double confidence;
  final MatchMethod method;

  bool get isEpisode => type == 'tv';

  /// The same title (and episode) as [o].
  bool sameTarget(LocalMatch o) =>
      tmdbId == o.tmdbId &&
      type == o.type &&
      (type != 'tv' || (season == o.season && episode == o.episode));

  /// "S02E03" for an episode, else ''.
  String get episodeCode => isEpisode && season != null && episode != null
      ? 'S${season.toString().padLeft(2, '0')}'
          'E${episode.toString().padLeft(2, '0')}'
      : '';

  LocalMatch copyWith(
          {double? confidence, MatchMethod? method, String? imdbId}) =>
      LocalMatch(
        tmdbId: tmdbId,
        type: type,
        imdbId: imdbId ?? this.imdbId,
        season: season,
        episode: episode,
        title: title,
        episodeTitle: episodeTitle,
        year: year,
        posterPath: posterPath,
        confidence: confidence ?? this.confidence,
        method: method ?? this.method,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'tmdb_id': tmdbId,
        'type': type,
        if (imdbId != null) 'imdb_id': imdbId,
        if (season != null) 'season': season,
        if (episode != null) 'episode': episode,
        'title': title,
        if (episodeTitle != null) 'episode_title': episodeTitle,
        if (year != null) 'year': year,
        if (posterPath != null) 'poster': posterPath,
        'confidence': confidence,
        'method': method.name,
      };

  static LocalMatch? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['tmdb_id'];
    if (id is! int) return null;
    return LocalMatch(
      tmdbId: id,
      type: j['type'] == 'tv' ? 'tv' : 'movie',
      imdbId: j['imdb_id'] as String?,
      season: j['season'] as int?,
      episode: j['episode'] as int?,
      title: (j['title'] as String?) ?? '',
      episodeTitle: j['episode_title'] as String?,
      year: j['year'] as int?,
      posterPath: j['poster'] as String?,
      confidence: ((j['confidence'] as num?) ?? 0).toDouble(),
      method: MatchMethod.parse(j['method'] as String?),
    );
  }
}

/// One video file in the library.
class LocalFile {
  LocalFile({
    required this.path,
    required this.size,
    required this.mtimeMs,
    this.fingerprint,
    this.durationMs,
    this.width,
    this.height,
    this.videoCodec,
    this.audioLanguages = const <String>[],
    this.match,
    this.status = MatchStatus.unmatched,
    this.missing = false,
    this.manualAdd = false,
    this.aiCalls = 0,
    this.note,
    this.keepName = false,
    DateTime? added,
  }) : added = added ?? DateTime.now();

  final String path;
  int size;
  int mtimeMs;

  /// size + mtime + a hash of the first and last 64 KiB: recognition is
  /// reused while it is unchanged (and follows a renamed or moved file).
  String? fingerprint;
  int? durationMs;
  int? width;
  int? height;
  String? videoCodec;
  List<String> audioLanguages;
  LocalMatch? match;
  MatchStatus status;

  /// Not found on disk at the last scan or play.
  bool missing;

  /// Added on its own with the file picker (kept outside watch folders).
  bool manualAdd;

  /// AI requests spent on it (all providers).
  int aiCalls;

  /// Why recognition stopped where it did (shown in the editor).
  String? note;

  /// 4.8.1: the user undid an automatic rename: never rename it again.
  bool keepName;
  final DateTime added;

  /// The same file under [newPath] (a rename or move): everything known
  /// about it stays.
  LocalFile movedTo(String newPath) => LocalFile(
        path: newPath,
        size: size,
        mtimeMs: mtimeMs,
        fingerprint: fingerprint,
        durationMs: durationMs,
        width: width,
        height: height,
        videoCodec: videoCodec,
        audioLanguages: audioLanguages,
        match: match,
        status: status,
        missing: missing,
        manualAdd: manualAdd,
        aiCalls: aiCalls,
        note: note,
        keepName: keepName,
        added: added,
      );

  Duration? get duration =>
      durationMs == null ? null : Duration(milliseconds: durationMs!);

  /// "2160p", "1080p", … from the height.
  String? get resolutionLabel {
    final h = height, w = width;
    if (h == null) return null;
    if (h >= 2000 || (w ?? 0) >= 3800) return '2160p';
    if (h >= 1000 || (w ?? 0) >= 1900) return '1080p';
    if (h >= 700 || (w ?? 0) >= 1270) return '720p';
    return '${h}p';
  }

  String get fileName {
    final i = path.lastIndexOf(RegExp(r'[\\/]'));
    return i < 0 ? path : path.substring(i + 1);
  }

  /// Playable as [match] (assigned and not left out).
  bool get assigned =>
      match != null &&
      (status == MatchStatus.auto || status == MatchStatus.manual);

  Map<String, Object?> toJson() => <String, Object?>{
        'path': path,
        'size': size,
        'mtime': mtimeMs,
        if (fingerprint != null) 'fp': fingerprint,
        if (durationMs != null) 'duration_ms': durationMs,
        if (width != null) 'width': width,
        if (height != null) 'height': height,
        if (videoCodec != null) 'codec': videoCodec,
        if (audioLanguages.isNotEmpty) 'audio': audioLanguages,
        if (match != null) 'match': match!.toJson(),
        'status': status.name,
        if (missing) 'missing': true,
        if (manualAdd) 'manual_add': true,
        if (aiCalls > 0) 'ai_calls': aiCalls,
        if (note != null) 'note': note,
        if (keepName) 'keep_name': true,
        'added': added.millisecondsSinceEpoch,
      };

  static LocalFile? fromJson(Object? j) {
    if (j is! Map || j['path'] is! String) return null;
    return LocalFile(
      path: j['path'] as String,
      size: (j['size'] as int?) ?? 0,
      mtimeMs: (j['mtime'] as int?) ?? 0,
      fingerprint: j['fp'] as String?,
      durationMs: j['duration_ms'] as int?,
      width: j['width'] as int?,
      height: j['height'] as int?,
      videoCodec: j['codec'] as String?,
      audioLanguages: <String>[
        for (final a in (j['audio'] as List?) ?? const <Object?>[])
          if (a is String) a,
      ],
      match: LocalMatch.fromJson(j['match']),
      status: MatchStatus.parse(j['status'] as String?),
      missing: j['missing'] == true,
      manualAdd: j['manual_add'] == true,
      aiCalls: (j['ai_calls'] as int?) ?? 0,
      note: j['note'] as String?,
      keepName: j['keep_name'] == true,
      added: DateTime.fromMillisecondsSinceEpoch(
          (j['added'] as int?) ?? DateTime.now().millisecondsSinceEpoch),
    );
  }
}
