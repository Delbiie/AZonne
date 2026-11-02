import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../stremio_client.dart';

/// A request to a local add-on: `{resource}/{type}/{id}[/{extra}]`.
class LocalRequest {
  const LocalRequest(this.resource, this.type, this.id,
      [this.extra = const <String, String>{}]);
  final String resource;
  final String type;
  final String id;
  final Map<String, String> extra;

  int get skip => int.tryParse(extra['skip'] ?? '') ?? 0;
  String? get search {
    final s = extra['search']?.trim();
    return s == null || s.isEmpty ? null : s;
  }

  String? get genre {
    final g = extra['genre']?.trim();
    return g == null || g.isEmpty ? null : g;
  }
}

/// An add-on that runs inside the app and speaks the Stremio protocol, so
/// it installs, lists and plays like any other.
abstract class LocalAddon {
  const LocalAddon();

  /// The host part of its URL: `flixquest-local://{key}/manifest.json`.
  String get key;

  /// A Stremio manifest. `pro` carries hints for the classifier:
  /// `{"streams": "direct"|"torrent", "category": "..."}`.
  Map<String, Object?> get manifest;

  /// The response body for [r], e.g. `{"metas": [...]}`; null is a 404.
  Future<Object?> handle(LocalRequest r, LocalAddonHost host);
}

/// Routes `flixquest-local://` URLs to the built-in add-ons and gives them a
/// shared HTTP client with a small stale-while-revalidate cache.
class LocalAddonHost {
  LocalAddonHost({
    http.Client? client,
    String Function()? tmdbKey,
    List<LocalAddon>? addons,
  })  : _client = client ?? http.Client(),
        _tmdbKey = tmdbKey {
    for (final a in addons ?? const <LocalAddon>[]) {
      register(a);
    }
  }

  static const scheme = 'flixquest-local';
  static String manifestUrlOf(String key) => '$scheme://$key/manifest.json';
  static bool isLocal(String url) => url.startsWith('$scheme://');

  /// Set up in main() with every built-in add-on (see built_in_addons.dart).
  static LocalAddonHost instance = LocalAddonHost();

  final http.Client _client;
  final String Function()? _tmdbKey;
  final Map<String, LocalAddon> _addons = <String, LocalAddon>{};

  /// Requests made per host (tests and the audit).
  final Map<String, int> requests = <String, int>{};

  String get tmdbKey => _tmdbKey?.call() ?? '';

  void register(LocalAddon a) => _addons[a.key] = a;
  Iterable<LocalAddon> get addons => _addons.values;
  LocalAddon? addon(String key) => _addons[key];

  Future<Object?> getJson(String url) async {
    final uri = Uri.parse(url);
    final addon = _addons[uri.host];
    if (addon == null) throw AddonHttpException(url, 404, 'no such add-on');
    final segs = uri.pathSegments;
    if (segs.length == 1 && segs.first == 'manifest.json') {
      return addon.manifest;
    }
    if (segs.length < 3) throw AddonHttpException(url, 404);
    String strip(String s) =>
        s.endsWith('.json') ? s.substring(0, s.length - 5) : s;
    final resource = segs[0];
    final type = segs[1];
    final id = strip(segs.length == 3 ? segs[2] : segs[2]);
    final extra = segs.length >= 4
        ? Uri.splitQueryString(strip(segs.sublist(3).join('/')))
        : const <String, String>{};
    try {
      final body =
          await addon.handle(LocalRequest(resource, type, id, extra), this);
      if (body == null) throw AddonHttpException(url, 404);
      return body;
    } on AddonHttpException {
      rethrow;
    } catch (e) {
      throw AddonHttpException(url, 502, e.toString());
    }
  }

  final Map<String, (int, Object?)> _cache = <String, (int, Object?)>{};
  final Map<String, Future<Object?>> _pending = <String, Future<Object?>>{};

  /// GETs JSON (or text when [text]), cached for [ttl]; an older copy is
  /// served at once while a fresh one loads in the background (up to a day).
  Future<Object?> fetch(
    Uri uri, {
    Map<String, String> headers = const <String, String>{},
    Duration ttl = const Duration(hours: 6),
    bool text = false,
    bool isolate = false,
  }) async {
    final key = '${text ? 't' : 'j'}:$uri';
    final now = DateTime.now().millisecondsSinceEpoch;
    final hit = _cache[key];
    if (hit != null) {
      final age = now - hit.$1;
      if (age < ttl.inMilliseconds) return hit.$2;
      if (age < const Duration(days: 1).inMilliseconds) {
        unawaited(_load(key, uri, headers, text, isolate)
            .catchError((Object _) => null));
        return hit.$2;
      }
    }
    return _load(key, uri, headers, text, isolate);
  }

  Future<Object?> _load(String key, Uri uri, Map<String, String> headers,
      bool text, bool isolate) {
    return _pending[key] ??= () async {
      try {
        requests[uri.host] = (requests[uri.host] ?? 0) + 1;
        final res = await _client.get(uri, headers: <String, String>{
          'User-Agent': 'AZonne/4.3 (+local add-ons)',
          if (!text) 'Accept': 'application/json',
          ...headers,
        }).timeout(const Duration(seconds: 15));
        if (res.statusCode < 200 || res.statusCode >= 300) {
          throw AddonHttpException(uri.toString(), res.statusCode);
        }
        final body = utf8.decode(res.bodyBytes, allowMalformed: true);
        final Object? value = text
            ? body
            : isolate && body.length > 50000
                ? await compute(jsonDecode, body)
                : jsonDecode(body);
        _cache[key] = (DateTime.now().millisecondsSinceEpoch, value);
        if (_cache.length > 400) _cache.remove(_cache.keys.first);
        return value;
      } finally {
        _pending.remove(key);
      }
    }();
  }

  /// Raw bytes, uncached (torrent files).
  Future<List<int>> bytes(Uri uri) async {
    requests[uri.host] = (requests[uri.host] ?? 0) + 1;
    final res = await _client.get(uri, headers: const <String, String>{
      'User-Agent': 'AZonne/4.3 (+local add-ons)'
    }).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw AddonHttpException(uri.toString(), res.statusCode);
    }
    return res.bodyBytes;
  }

  /// TMDB v3 GET with the app's key.
  Future<Map<String, dynamic>> tmdb(String path,
      [Map<String, String> query = const <String, String>{}]) async {
    final key = tmdbKey;
    if (key.isEmpty) throw StateError('no TMDB key');
    final json = await fetch(
        Uri.https('api.themoviedb.org', '/3$path',
            <String, String>{'api_key': key, ...query}),
        ttl: const Duration(hours: 3));
    return Map<String, dynamic>.from(json as Map);
  }
}
