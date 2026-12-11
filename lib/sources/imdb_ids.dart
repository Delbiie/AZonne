import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../api/endpoints.dart';

class _ImdbCacheEntry {
  const _ImdbCacheEntry(this.id, this.expiresAt);
  final String? id;
  final DateTime? expiresAt;
}

final Map<String, _ImdbCacheEntry> _cache = <String, _ImdbCacheEntry>{};
final Map<String, Future<String?>> _inflight = <String, Future<String?>>{};

@visibleForTesting
void clearImdbIdCache() {
  _cache.clear();
  _inflight.clear();
}

/// Remembers an IMDb id already known (the details page's external links),
/// so Play's add-on search does not look it up again.
void seedImdbId({required bool movie, required int tmdbId, String? imdbId}) {
  if (imdbId != null && imdbId.startsWith('tt')) {
    _cache['${movie ? 'm' : 't'}$tmdbId'] = _ImdbCacheEntry(imdbId, null);
  }
}

/// The IMDb id of a TMDB title (stream add-ons key on it), or null.
Future<String?> imdbIdFor({
  required bool movie,
  required int tmdbId,
  bool proxyEnabled = false,
  String proxyUrl = '',
  http.Client? client,
}) {
  final key = '${movie ? 'm' : 't'}$tmdbId';
  final cached = _cache[key];
  if (cached != null) {
    final exp = cached.expiresAt;
    if (exp == null || DateTime.now().isBefore(exp)) {
      return Future<String?>.value(cached.id);
    }
    _cache.remove(key);
  }
  final running = _inflight[key];
  if (running != null && client == null) return running;

  final f = () async {
    var url = movie
        ? Endpoints.getExternalLinksForMovie(tmdbId, 'en')
        : Endpoints.getExternalLinksForTV(tmdbId, 'en');
    if (proxyEnabled && proxyUrl.isNotEmpty) {
      url = '$proxyUrl?destination=$url';
    }
    try {
      final get = client?.get ?? http.get;
      final r = await get(Uri.parse(url)).timeout(const Duration(seconds: 4));
      if (r.statusCode != 200) return null;
      final id = (jsonDecode(r.body) as Map)['imdb_id'];
      final v = id is String && id.startsWith('tt') ? id : null;
      _cache[key] = _ImdbCacheEntry(
        v,
        v == null ? DateTime.now().add(const Duration(seconds: 60)) : null,
      );
      return v;
    } catch (_) {
      return null;
    }
  }();

  if (client == null) {
    _inflight[key] = f;
    return f.whenComplete(() => _inflight.remove(key));
  }
  return f;
}
