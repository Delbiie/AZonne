import 'dart:convert';

import 'package:http/http.dart' as http;

import '../api/endpoints.dart';

final Map<String, String?> _cache = <String, String?>{};

/// Remembers an IMDb id already known (the details page's external links),
/// so Play's add-on search does not look it up again.
void seedImdbId({required bool movie, required int tmdbId, String? imdbId}) {
  if (imdbId != null && imdbId.startsWith('tt')) {
    _cache['${movie ? 'm' : 't'}$tmdbId'] = imdbId;
  }
}

/// The IMDb id of a TMDB title (stream add-ons key on it), or null.
Future<String?> imdbIdFor({
  required bool movie,
  required int tmdbId,
  bool proxyEnabled = false,
  String proxyUrl = '',
  http.Client? client,
}) async {
  final key = '${movie ? 'm' : 't'}$tmdbId';
  if (_cache.containsKey(key)) return _cache[key];
  var url = movie
      ? Endpoints.getExternalLinksForMovie(tmdbId, 'en')
      : Endpoints.getExternalLinksForTV(tmdbId, 'en');
  if (proxyEnabled && proxyUrl.isNotEmpty) url = '$proxyUrl?destination=$url';
  try {
    final get = client?.get ?? http.get;
    final r = await get(Uri.parse(url)).timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) return null;
    final id = (jsonDecode(r.body) as Map)['imdb_id'];
    final v = id is String && id.startsWith('tt') ? id : null;
    _cache[key] = v;
    return v;
  } catch (_) {
    return null;
  }
}
