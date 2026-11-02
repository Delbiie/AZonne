// The few TMDB calls recognition needs, on their own (an injectable HTTP
// client for tests): search in the app language with English as the
// fallback, a movie's runtime, a season's episodes.
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../constants/api_constants.dart';
import '../sources/language_policy.dart' show AppLanguage;

class TmdbCandidate {
  const TmdbCandidate({
    required this.id,
    required this.type,
    required this.title,
    this.originalTitle,
    this.year,
    this.posterPath,
    this.overview,
    this.popularity = 0,
  });
  final int id;

  /// 'movie' or 'tv'.
  final String type;
  final String title;
  final String? originalTitle;
  final int? year;
  final String? posterPath;
  final String? overview;
  final double popularity;
}

class TmdbEpisode {
  const TmdbEpisode(this.season, this.episode, this.name,
      {this.runtimeMinutes, this.overview});
  final int season;
  final int episode;
  final String name;
  final int? runtimeMinutes;
  final String? overview;
}

abstract class TmdbLookup {
  Future<List<TmdbCandidate>> search(String type, String query, {int? year});

  /// Minutes; null when TMDB has none.
  Future<int?> movieRuntime(int id);
  Future<List<TmdbEpisode>> season(int seriesId, int season);

  /// The series' typical episode length (minutes), when a season lacks it.
  Future<int?> seriesEpisodeRuntime(int seriesId);

  /// How many (regular) seasons a series has; null when unknown.
  Future<int?> seasonCount(int seriesId);

  /// The IMDb id of a movie or series ('tt…'), for add-on ids.
  Future<String?> imdbId(String type, int id);

  /// TMDB id for an IMDb id (the /find endpoint): (type, id) or null.
  Future<(String, int)?> findByImdb(String imdbId);
}

/// 4.8.1: what the renamer and the .nfo need about a title (app language,
/// English where TMDB has no translation).
class TitleDetails {
  const TitleDetails({
    required this.title,
    this.year,
    this.overview,
    this.imdbId,
    this.episodeTitle,
    this.episodeOverview,
  });
  final String title;
  final int? year;
  final String? overview;
  final String? imdbId;
  final String? episodeTitle;
  final String? episodeOverview;
}

/// A placeholder episode name TMDB returns without a translation
/// ("Episode 3", "Folge 3", "Épisode 3").
bool genericEpisodeName(String? n) =>
    n == null ||
    n.trim().isEmpty ||
    RegExp(r'^(episode|folge|épisode|episodio|aflevering|odcinek)\s*\d+$',
            caseSensitive: false)
        .hasMatch(n.trim());

abstract class TmdbDetails {
  /// The title (and with [season]/[episode] the episode) in the app
  /// language, English filling the gaps. Null when TMDB has nothing.
  Future<TitleDetails?> details(String type, int id,
      {int? season, int? episode});
}

/// "de" → "de-DE" (TMDB's form); English is "en-US".
String tmdbLanguage(String app) => switch (app) {
      'de' => 'de-DE',
      'en' => 'en-US',
      _ => app.contains('-') ? app : '$app-${app.toUpperCase()}',
    };

class HttpTmdbLookup implements TmdbLookup, TmdbDetails {
  HttpTmdbLookup({http.Client? client, String? apiKey, String? language})
      : _client = client ?? http.Client(),
        _key = apiKey,
        _lang = language;

  final http.Client _client;
  final String? _key;
  final String? _lang;
  final Map<String, Object?> _cache = <String, Object?>{};

  String get _language => tmdbLanguage(_lang ?? AppLanguage.current);

  Future<Map<String, Object?>?> _get(String path, Map<String, String> q) async {
    final params = <String, String>{
      'api_key': _key ?? TMDB_API_KEY,
      ...q,
    };
    final uri =
        Uri.parse('$TMDB_API_BASE_URL$path').replace(queryParameters: params);
    final ck = uri.toString();
    if (_cache.containsKey(ck)) return _cache[ck] as Map<String, Object?>?;
    final r = await _client.get(uri).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) {
      if (r.statusCode == 404) return _cache[ck] = null;
      throw Exception('TMDB ${r.statusCode}');
    }
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    return _cache[ck] = j is Map<String, Object?> ? j : null;
  }

  @override
  Future<List<TmdbCandidate>> search(String type, String query,
      {int? year}) async {
    final t = type == 'tv' ? 'tv' : 'movie';
    Future<List<TmdbCandidate>> run(String lang, int? y) async {
      final j = await _get('/search/$t', <String, String>{
        'query': query,
        'language': lang,
        'include_adult': 'false',
        if (y != null) (t == 'tv' ? 'first_air_date_year' : 'year'): '$y',
      });
      return <TmdbCandidate>[
        for (final r in (j?['results'] as List?) ?? const <Object?>[])
          if (r is Map && r['id'] is int)
            TmdbCandidate(
              id: r['id'] as int,
              type: t,
              title: ((t == 'tv' ? r['name'] : r['title']) as String?) ?? '',
              originalTitle: (t == 'tv'
                  ? r['original_name']
                  : r['original_title']) as String?,
              year: _year((t == 'tv' ? r['first_air_date'] : r['release_date'])
                  as String?),
              posterPath: r['poster_path'] as String?,
              overview: r['overview'] as String?,
              popularity: ((r['popularity'] as num?) ?? 0).toDouble(),
            ),
      ];
    }

    var out = await run(_language, year);
    if (out.isEmpty && _language != 'en-US') out = await run('en-US', year);
    // A wrong year in the name: once more without it.
    if (out.isEmpty && year != null) out = await run(_language, null);
    return out;
  }

  static int? _year(String? d) =>
      d == null || d.length < 4 ? null : int.tryParse(d.substring(0, 4));

  @override
  Future<TitleDetails?> details(String type, int id,
      {int? season, int? episode}) async {
    final t = type == 'tv' ? 'tv' : 'movie';
    Future<Map<String, Object?>?> get(String path, String lang) async {
      try {
        return await _get(path, <String, String>{'language': lang});
      } catch (_) {
        return null;
      }
    }

    String? str(Map<String, Object?>? j, String k) {
      final v = j?[k];
      return v is String && v.trim().isNotEmpty ? v.trim() : null;
    }

    final lang = _language;
    final en = lang == 'en-US';
    final main = await get('/$t/$id', lang);
    Map<String, Object?>? mainEn;
    Future<Map<String, Object?>?> english() async =>
        en ? main : (mainEn ??= await get('/$t/$id', 'en-US'));
    final tk = t == 'tv' ? 'name' : 'title';
    var title = str(main, tk) ?? str(await english(), tk);
    if (title == null) return null;
    var overview = str(main, 'overview') ?? str(await english(), 'overview');
    final date = str(main, t == 'tv' ? 'first_air_date' : 'release_date') ??
        str(await english(), t == 'tv' ? 'first_air_date' : 'release_date');
    String? epTitle, epOverview;
    if (t == 'tv' && season != null && episode != null) {
      final p = '/tv/$id/season/$season/episode/$episode';
      final e = await get(p, lang);
      epTitle = str(e, 'name');
      epOverview = str(e, 'overview');
      if (!en && (genericEpisodeName(epTitle) || epOverview == null)) {
        final ee = await get(p, 'en-US');
        if (genericEpisodeName(epTitle)) {
          final n = str(ee, 'name');
          if (!genericEpisodeName(n)) epTitle = n;
        }
        epOverview ??= str(ee, 'overview');
      }
      if (genericEpisodeName(epTitle)) epTitle = null;
    }
    String? imdb;
    try {
      imdb = await imdbId(t, id);
    } catch (_) {}
    return TitleDetails(
      title: title,
      year: _year(date),
      overview: overview,
      imdbId: imdb,
      episodeTitle: epTitle,
      episodeOverview: epOverview,
    );
  }

  @override
  Future<int?> movieRuntime(int id) async {
    final j = await _get('/movie/$id', <String, String>{'language': _language});
    final r = j?['runtime'];
    return r is int && r > 0 ? r : null;
  }

  @override
  Future<List<TmdbEpisode>> season(int seriesId, int season) async {
    final j = await _get('/tv/$seriesId/season/$season',
        <String, String>{'language': _language});
    return <TmdbEpisode>[
      for (final e in (j?['episodes'] as List?) ?? const <Object?>[])
        if (e is Map && e['episode_number'] is int)
          TmdbEpisode(
            season,
            e['episode_number'] as int,
            (e['name'] as String?) ?? '',
            runtimeMinutes: e['runtime'] as int?,
            overview: e['overview'] as String?,
          ),
    ];
  }

  @override
  Future<String?> imdbId(String type, int id) async {
    final t = type == 'tv' ? 'tv' : 'movie';
    final j = await _get('/$t/$id/external_ids', const <String, String>{});
    final v = j?['imdb_id'];
    return v is String && v.startsWith('tt') ? v : null;
  }

  @override
  Future<(String, int)?> findByImdb(String imdbId) async {
    final j = await _get(
        '/find/$imdbId', const <String, String>{'external_source': 'imdb_id'});
    for (final (key, type) in const <(String, String)>[
      ('movie_results', 'movie'),
      ('tv_results', 'tv'),
    ]) {
      final l = j?[key];
      if (l is List && l.isNotEmpty && l.first is Map) {
        final id = (l.first as Map)['id'];
        if (id is int) return (type, id);
      }
    }
    return null;
  }

  @override
  Future<int?> seasonCount(int seriesId) async {
    final j =
        await _get('/tv/$seriesId', <String, String>{'language': _language});
    final n = j?['number_of_seasons'];
    return n is int && n > 0 ? n : null;
  }

  @override
  Future<int?> seriesEpisodeRuntime(int seriesId) async {
    final j =
        await _get('/tv/$seriesId', <String, String>{'language': _language});
    final l = j?['episode_run_time'];
    if (l is List && l.isNotEmpty && l.first is int) return l.first as int;
    return null;
  }
}
