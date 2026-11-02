// The one place every Play goes through to ask "is this on the PC?"
// (4.8.0): home rows and the hero, search, add-on catalogs (IMDb or other
// ids), details pages, episode lists, Continue Watching, the watchlist and
// direct Play buttons all end in the source search, which asks here first.
// A hit plays the file at once; anything else uses the normal sources.
import 'dart:io';

import '../desktop/platform.dart';
import 'local_library.dart';
import 'local_models.dart';
import 'tmdb_lookup.dart';

/// A title (or an episode) as a play path knows it.
class LocalQuery {
  const LocalQuery({
    required this.type,
    this.tmdbId,
    this.imdbId,
    this.season,
    this.episode,
    this.ids = const <String>[],
  });

  /// 'movie', or 'tv' / 'series'.
  final String type;
  final int? tmdbId;
  final String? imdbId;
  final int? season;
  final int? episode;

  /// Stremio-style ids from add-ons: "tt0295297", "tt0903747:2:3",
  /// "tmdb:1396:2:3", "tmdb:672".
  final List<String> ids;

  bool get isEpisode => type == 'tv' || type == 'series';
}

/// The parts of a Stremio-style id: (imdb, tmdb, season, episode).
({String? imdb, int? tmdb, int? season, int? episode}) parseStremioId(
    String id) {
  final p = id.split(':');
  String? imdb;
  int? tmdb;
  var rest = <String>[];
  if (p.first.startsWith('tt') && RegExp(r'^tt\d+$').hasMatch(p.first)) {
    imdb = p.first;
    rest = p.sublist(1);
  } else if (p.first == 'tmdb' && p.length > 1) {
    tmdb = int.tryParse(p[1]);
    rest = p.sublist(2);
  }
  return (
    imdb: imdb,
    tmdb: tmdb,
    season: rest.isNotEmpty ? int.tryParse(rest[0]) : null,
    episode: rest.length > 1 ? int.tryParse(rest[1]) : null,
  );
}

class LocalResolver {
  LocalResolver(this.library, {this.exists, this.tmdb});

  static LocalResolver instance = LocalResolver(LocalLibrary.instance);

  final LocalLibrary library;

  /// File presence check (tests stub it).
  final Future<bool> Function(String path)? exists;

  /// Maps an IMDb id to TMDB (the /find endpoint) when a file was matched
  /// before its IMDb id was known. Null: no lookup.
  TmdbLookup? tmdb;

  final Map<String, (String, int)?> _found = <String, (String, int)?>{};

  /// Whether any present, assigned file of this kind exists (cheap gate
  /// before waiting for ids).
  bool hasAssigned(String type) {
    final t = type == 'tv' || type == 'series' ? 'tv' : 'movie';
    return library.files
        .any((f) => f.assigned && !f.missing && f.match?.type == t);
  }

  /// The local file to play for [q], or null (not local, not on the PC,
  /// or the file is gone: then it is marked missing and the normal sources
  /// play).
  Future<LocalFile?> resolve(LocalQuery q) async {
    if (!isDesktop) return null;
    await library.ensureLoaded();
    if (!hasAssigned(q.type)) return null;
    var f = lookup(q);
    f ??= await _viaFind(q);
    if (f == null) return null;
    final ok = await (exists ?? (p) => File(p).exists())(f.path);
    if (!ok) {
      library.markMissing(f.path);
      // Another copy of the same title may still be there.
      return lookup(q);
    }
    return f;
  }

  Future<LocalFile?> _viaFind(LocalQuery q) async {
    final t = tmdb;
    if (t == null || q.tmdbId != null) return null;
    final imdb = q.imdbId ??
        q.ids
            .map((i) => parseStremioId(i).imdb)
            .whereType<String>()
            .firstOrNull;
    if (imdb == null) return null;
    final hit = _found.containsKey(imdb)
        ? _found[imdb]
        : _found[imdb] = await t
            .findByImdb(imdb)
            .timeout(const Duration(seconds: 4), onTimeout: () => null)
            .catchError((Object _) => null);
    if (hit == null) return null;
    return lookup(LocalQuery(
        type: q.type,
        tmdbId: hit.$2,
        imdbId: imdb,
        season: q.season,
        episode: q.episode,
        ids: q.ids));
  }

  /// [resolve] without touching the disk (badges, menus).
  LocalFile? lookup(LocalQuery q) {
    var tmdb = q.tmdbId;
    var imdb = q.imdbId;
    var season = q.season;
    var episode = q.episode;
    for (final id in q.ids) {
      final s = parseStremioId(id);
      tmdb ??= s.tmdb;
      imdb ??= s.imdb;
      season ??= s.season;
      episode ??= s.episode;
    }
    if (q.isEpisode && (season == null || episode == null)) return null;
    return library.fileFor(
        tmdbId: tmdb,
        imdbId: imdb,
        type: q.isEpisode ? 'tv' : 'movie',
        season: season,
        episode: episode);
  }
}

/// Whether [tmdbId] (with [season]/[episode] for an episode, or any file
/// of the series when they are null) is on this PC: Play then works
/// offline, so the connection check is skipped.
bool playableOffline(
    {required String type, int? tmdbId, int? season, int? episode}) {
  if (!isDesktop || tmdbId == null) return false;
  final r = LocalResolver.instance;
  if (!r.library.loaded) return false;
  final tv = type == 'tv' || type == 'series';
  if (tv && (season == null || episode == null)) {
    return r.library.filesForTitle(tmdbId, 'tv').any((f) => !f.missing);
  }
  return r.lookup(LocalQuery(
          type: tv ? 'tv' : 'movie',
          tmdbId: tmdbId,
          season: season,
          episode: episode)) !=
      null;
}
