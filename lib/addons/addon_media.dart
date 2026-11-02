import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../catalog/media_item.dart';
import '../constants/api_constants.dart';
import '../services/tmdb_response.dart';
import 'stremio_models.dart';

/// An add-on title as a [MediaItem], so it is drawn by the same design
/// cards as the app's own titles. Artwork is kept as absolute URLs in
/// [MediaItem.posterPath]/[MediaItem.backdropPath]; `MediaArt` draws those
/// directly. A TMDB id the add-on already gives makes it a native title.
MediaItem mediaItemForMeta(StremioMeta meta) {
  final series = meta.type == 'series' ||
      meta.type == 'anime' && meta.videos.length > 1 ||
      meta.type == 'tv' && meta.videos.isNotEmpty;
  final year = RegExp(r'\d{4}').firstMatch(meta.releaseInfo ?? '')?.group(0);
  final rating = num.tryParse(meta.imdbRating ?? '');
  return MediaItem(
    kind: series ? MediaKind.series : MediaKind.movie,
    id: meta.tmdbId ?? -1,
    title: meta.name,
    overview: meta.description ?? '',
    posterPath: _abs(meta.poster),
    backdropPath: _abs(meta.background) ?? _abs(meta.poster),
    rating: rating,
    releaseDate: year,
    stableKey: 'addon:${meta.type}:${meta.id}',
    externalId: meta.imdbId ?? meta.id,
    addonMeta: meta,
  );
}

String? _abs(String? url) =>
    url != null && (url.startsWith('http://') || url.startsWith('https://'))
        ? url
        : null;

/// What an add-on id resolved to on TMDB.
class TmdbMatch {
  const TmdbMatch(this.kind, this.id, {this.posterPath, this.backdropPath});
  final MediaKind kind;
  final int id;
  final String? posterPath;
  final String? backdropPath;

  String encode() =>
      '${kind.name}:$id:${posterPath ?? ''}:${backdropPath ?? ''}';

  static TmdbMatch? decode(String? s) {
    if (s == null) return null;
    final p = s.split(':');
    if (p.length < 2 || !{'movie', 'series'}.contains(p.first)) return null;
    final id = int.tryParse(p[1]);
    if (id == null || id <= 0) return null;
    String? opt(int i) => p.length > i && p[i].isNotEmpty ? p[i] : null;
    return TmdbMatch(
      p[0] == 'series' ? MediaKind.series : MediaKind.movie,
      id,
      posterPath: opt(2),
      backdropPath: opt(3),
    );
  }
}

typedef JsonFetch = Future<Object?> Function(Uri uri);

/// Resolves add-on ids (IMDb `tt…`, `tmdb:…`, `kitsu:…`, `mal:…`, `tvdb:…`)
/// to TMDB titles, so add-on items open in the native details page.
/// Successful mappings are cached; confirmed misses expire after ten minutes.
/// Failed requests never become a persistent "title not found" result;
/// lookups for the same id share one request.
class TmdbIdResolver {
  TmdbIdResolver(
      {JsonFetch? fetch,
      this.prefs,
      String Function()? apiKey,
      DateTime Function()? now})
      : _fetch = fetch ?? _httpFetch,
        _apiKey = apiKey ?? (() => TMDB_API_KEY),
        _now = now ?? DateTime.now;

  static TmdbIdResolver instance = TmdbIdResolver();

  final JsonFetch _fetch;
  final String Function() _apiKey;
  final DateTime Function() _now;
  SharedPreferences? prefs;

  static const _prefsKey = 'pro.addons.tmdbmap.v1';
  static const _miss = '-';
  final Map<String, String> _cache = <String, String>{};
  final Map<String, Future<TmdbMatch?>> _inflight =
      <String, Future<TmdbMatch?>>{};
  bool _loaded = false;

  static Future<Object?> _httpFetch(Uri uri) async {
    final res = await http.get(uri).timeout(const Duration(seconds: 6));
    if (uri.host == 'api.themoviedb.org') return decodeTmdbResponse(res);
    if (res.statusCode != 200) throw StateError('Metadata lookup unavailable');
    return jsonDecode(res.body);
  }

  void _load() {
    if (_loaded) return;
    _loaded = true;
    final raw = prefs?.getString(_prefsKey);
    if (raw == null) return;
    try {
      final m = jsonDecode(raw);
      if (m is Map) {
        // Older versions also persisted HTTP 401/offline failures as '-'.
        // Retain valid matches, but retry those ambiguous negative entries.
        m.forEach((k, v) {
          if (v != _miss) _cache['$k'] = '$v';
        });
      }
    } catch (_) {}
  }

  void _store(String key, String value) {
    _cache[key] = value;
    final p = prefs;
    if (p == null) return;
    // Keep the newest 3000.
    while (_cache.length > 3000) {
      _cache.remove(_cache.keys.first);
    }
    unawaited(p.setString(_prefsKey, jsonEncode(_cache)));
  }

  /// The cached answer, without a request; null if unknown or a miss.
  TmdbMatch? cached(String id, String type) {
    _load();
    return TmdbMatch.decode(_cache[_key(id, type)]);
  }

  static String _key(String id, String type) =>
      '${{'series', 'anime', 'tv'}.contains(type) ? 's' : 'm'}|${baseId(id)}';

  /// [id] without its `:season:episode` suffix.
  static String baseId(String id) {
    if (id.startsWith('tt')) return id.split(':').first;
    final parts = id.split(':');
    return parts.length >= 2 ? '${parts[0]}:${parts[1]}' : id;
  }

  Future<TmdbMatch?> resolve(StremioMeta meta) =>
      resolveId(meta.imdbId ?? meta.id, meta.type,
          name: meta.name, releaseInfo: meta.releaseInfo, tmdbId: meta.tmdbId);

  Future<TmdbMatch?> resolveId(
    String id,
    String type, {
    String? name,
    String? releaseInfo,
    int? tmdbId,
  }) {
    final series = type == 'series' || type == 'anime' || type == 'tv';
    final kind = series ? MediaKind.series : MediaKind.movie;
    if (tmdbId != null && tmdbId > 0) {
      return Future<TmdbMatch?>.value(TmdbMatch(kind, tmdbId));
    }
    _load();
    final key = _key(id, series ? 'series' : 'movie');
    final hit = _cache[key];
    if (hit != null) {
      if (hit.startsWith('$_miss:')) {
        final until = int.tryParse(hit.substring(2)) ?? 0;
        if (_now().millisecondsSinceEpoch < until) {
          return Future<TmdbMatch?>.value();
        }
        _cache.remove(key);
      } else {
        final match = TmdbMatch.decode(hit);
        if (match != null) return Future<TmdbMatch?>.value(match);
        _cache.remove(key);
      }
    }
    return _inflight.putIfAbsent(key, () async {
      try {
        final m = await _lookup(baseId(id), kind, name, releaseInfo);
        _store(
            key,
            m?.encode() ??
                '$_miss:${_now().add(const Duration(minutes: 10)).millisecondsSinceEpoch}');
        return m;
      } catch (_) {
        return null; // a failure is not cached
      } finally {
        _inflight.remove(key);
      }
    });
  }

  Uri _tmdb(String path, Map<String, String> q) =>
      Uri.parse('$TMDB_API_BASE_URL$path').replace(
          queryParameters: <String, String>{'api_key': _apiKey(), ...q});

  Future<TmdbMatch?> _find(String extId, String source, MediaKind kind) async {
    final j = await _fetch(_tmdb('/find/${Uri.encodeComponent(extId)}',
        <String, String>{'external_source': source}));
    if (j is! Map) return null;
    TmdbMatch? first(String field, MediaKind k) {
      final list = j[field];
      if (list is! List || list.isEmpty || list.first is! Map) return null;
      final row = list.first as Map;
      final id = row['id'];
      if (id is! int) return null;
      return TmdbMatch(k, id,
          posterPath: row['poster_path'] as String?,
          backdropPath: row['backdrop_path'] as String?);
    }

    final movie = first('movie_results', MediaKind.movie);
    final tv = first('tv_results', MediaKind.series);
    final ep = j['tv_episode_results'];
    TmdbMatch? episodeShow;
    if (ep is List && ep.isNotEmpty && ep.first is Map) {
      final sid = (ep.first as Map)['show_id'];
      if (sid is int) episodeShow = TmdbMatch(MediaKind.series, sid);
    }
    return kind == MediaKind.series
        ? tv ?? episodeShow ?? movie
        : movie ?? tv ?? episodeShow;
  }

  Future<TmdbMatch?> _search(
      String name, String? releaseInfo, MediaKind kind) async {
    final year = RegExp(r'\d{4}').firstMatch(releaseInfo ?? '')?.group(0);
    final series = kind == MediaKind.series;
    final j = await _fetch(
        _tmdb(series ? '/search/tv' : '/search/movie', <String, String>{
      'query': name,
      if (year != null) (series ? 'first_air_date_year' : 'year'): year,
    }));
    if (j is! Map || j['results'] is! List) return null;
    final results = (j['results'] as List).whereType<Map>().toList();
    if (results.isEmpty) return null;
    final norm = _norm(name);
    final exact = results.where((r) =>
        _norm('${r[series ? 'name' : 'title']}') == norm ||
        _norm('${r[series ? 'original_name' : 'original_title']}') == norm);
    final row = exact.isNotEmpty ? exact.first : results.first;
    // Only trust a fuzzy hit when the year matched in the query.
    if (exact.isEmpty && year == null) return null;
    final id = row['id'];
    if (id is! int) return null;
    return TmdbMatch(kind, id,
        posterPath: row['poster_path'] as String?,
        backdropPath: row['backdrop_path'] as String?);
  }

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9äöüß]+'), '');

  Future<TmdbMatch?> _lookup(
      String id, MediaKind kind, String? name, String? releaseInfo) async {
    if (id.startsWith('tt')) return _find(id, 'imdb_id', kind);
    if (id.startsWith('tmdb:')) {
      final n = int.tryParse(id.substring(5));
      return n == null ? null : TmdbMatch(kind, n);
    }
    if (id.startsWith('tvdb:')) return _find(id.substring(5), 'tvdb_id', kind);
    if (id.startsWith('kitsu:')) {
      final kid = id.substring(6);
      Object? j;
      try {
        j = await _fetch(Uri.parse(
            'https://kitsu.io/api/edge/anime/$kid/mappings?page%5Blimit%5D=20'));
      } catch (_) {
        // Mapping is optional: an unavailable Kitsu endpoint must not prevent
        // a title/year lookup. Without a title, propagate the transient failure
        // so it never becomes a cached, confirmed absence.
        if (name == null || name.trim().isEmpty) rethrow;
      }
      if (j is Map && j['data'] is List) {
        for (final m in (j['data'] as List).whereType<Map>()) {
          final a = m['attributes'];
          if (a is! Map) continue;
          final site = '${a['externalSite']}';
          final ext = '${a['externalId']}';
          if (site.startsWith('thetvdb') && int.tryParse(ext) != null) {
            final hit = await _find(ext, 'tvdb_id', kind);
            if (hit != null) return hit;
          }
        }
      }
    }
    if (name != null && name.trim().isNotEmpty) {
      return _search(name.trim(), releaseInfo, kind);
    }
    return null;
  }
}

/// [item] (from an add-on) as a native TMDB title, or null if it can't be
/// resolved. Items that already have a TMDB id are returned as they are.
Future<MediaItem?> nativeItemFor(MediaItem item,
    {TmdbIdResolver? resolver}) async {
  if (item.hasTmdbId) return item;
  final meta = item.addonMeta;
  if (meta is! StremioMeta) return null;
  final m = await (resolver ?? TmdbIdResolver.instance).resolve(meta);
  if (m == null) return null;
  return MediaItem(
    kind: m.kind,
    id: m.id,
    title: item.title,
    overview: item.overview,
    posterPath: m.posterPath ?? item.posterPath,
    backdropPath: m.backdropPath ?? item.backdropPath,
    rating: item.rating,
    releaseDate: item.releaseDate,
    externalId: item.externalId,
  );
}
