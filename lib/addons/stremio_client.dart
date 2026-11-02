import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'addon_language.dart';
import 'local/local_host.dart';
import 'stremio_models.dart';

class AddonHttpException implements Exception {
  AddonHttpException(this.url, this.statusCode, [this.reason]);
  final String url;
  final int? statusCode;
  final String? reason;
  @override
  String toString() =>
      'AddonHttpException($statusCode${reason == null ? '' : ' $reason'}): $url';
}

/// Normalises what a person types or pastes into a manifest URL:
/// `stremio://host/manifest.json` -> `https://host/manifest.json`, a bare
/// host gets https, and a base URL gets `/manifest.json` appended.
String normalizeManifestUrl(String input) {
  var url = input.trim();
  // A setup page's install link or Stremio Web's #/addons?addon=…
  final linked = _installUrlFrom(url);
  if (linked != null) url = linked;
  if (url.startsWith('stremio://')) {
    url = 'https://${url.substring('stremio://'.length)}';
  }
  if (!url.contains('://')) url = 'https://$url';
  var uri = Uri.parse(url).removeFragment();
  var path = uri.path;
  // An add-on's setup page: its manifest sits beside it.
  for (final page in const <String>[
    '/configure',
    '/configure/',
    '/configure.html'
  ]) {
    if (path.endsWith(page)) {
      path = path.substring(0, path.length - page.length);
      break;
    }
  }
  if (!path.endsWith('.json')) {
    final p = path.endsWith('/') ? path : '$path/';
    path = '${p}manifest.json';
  }
  uri = uri.replace(path: path);
  url = uri.toString();
  if (url.endsWith('?')) url = url.substring(0, url.length - 1);
  return url;
}

String? _installUrlFrom(String s) {
  final uri = Uri.tryParse(s);
  if (uri == null) return null;
  String? addon = uri.queryParameters['addon'];
  if (addon == null && uri.fragment.contains('?')) {
    addon = Uri.splitQueryString(
        uri.fragment.substring(uri.fragment.indexOf('?') + 1))['addon'];
  }
  return addon == null || addon.isEmpty ? null : addon;
}

/// The add-on's base: the transport URL without `/manifest.json`.
String addonBaseUrl(String manifestUrl) {
  final uri = Uri.parse(manifestUrl);
  var path = uri.path;
  if (path.endsWith('/manifest.json')) {
    path = path.substring(0, path.length - '/manifest.json'.length);
  } else if (path.endsWith('.json')) {
    path = path.substring(0, path.lastIndexOf('/'));
  }
  if (path.endsWith('/')) path = path.substring(0, path.length - 1);
  // Query (some add-ons carry config there) is dropped from resource paths
  // per the protocol; config lives in the path.
  return '${uri.scheme}://${uri.authority}$path';
}

/// The extra segment: `genre=Action&skip=100`, values URI-encoded, in the
/// order given. Empty values are left out.
String encodeExtra(Map<String, String> extra) => extra.entries
    .where((e) => e.value.isNotEmpty)
    .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
    .join('&');

/// `{base}/{resource}/{type}/{id}[/{extra}].json`
String resourceUrl(
  String base,
  String resource,
  String type,
  String id, [
  Map<String, String> extra = const <String, String>{},
]) {
  final e = encodeExtra(extra);
  final b = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
  return '$b/$resource/${Uri.encodeComponent(type)}/'
      '${Uri.encodeComponent(id)}${e.isEmpty ? '' : '/$e'}.json';
}

class StremioClient {
  StremioClient(
      {http.Client? client,
      this.timeout = const Duration(seconds: 15),
      this.cacheResponses = false})
      : _client = client ?? keepAliveClient();

  /// One pooled, kept-alive connection set for every add-on (TLS set up
  /// once per host, up to 6 parallel requests per host).
  static http.Client keepAliveClient() => IOClient(HttpClient()
    ..idleTimeout = const Duration(seconds: 30)
    ..maxConnectionsPerHost = 6
    ..connectionTimeout = const Duration(seconds: 10));

  final http.Client _client;
  final Duration timeout;

  /// Remember answers (the app's shared client): catalogs, metas and
  /// manifests are served stale-while-revalidate, streams and subtitles
  /// for a few minutes; identical requests in flight are shared.
  final bool cacheResponses;

  /// Bodies larger than this are decoded on a background isolate.
  static const isolateDecodeBytes = 48 * 1024;

  final Map<String, _CacheEntry> _cache = <String, _CacheEntry>{};
  final Map<String, Future<Object?>> _inflight = <String, Future<Object?>>{};
  static const _maxEntries = 400;

  /// (fresh for, may be served stale for) by resource.
  static (Duration, Duration) policyFor(String url) {
    if (url.contains('/stream/') || url.contains('/subtitles/')) {
      return (const Duration(minutes: 10), Duration.zero);
    }
    if (url.endsWith('/manifest.json')) {
      return (const Duration(hours: 1), const Duration(days: 7));
    }
    return (const Duration(minutes: 30), const Duration(hours: 24));
  }

  int get cachedCount => _cache.length;
  void clearCache() => _cache.clear();

  Future<Object?> getJson(String url) async {
    // Built-in add-ons answer in-process.
    if (LocalAddonHost.isLocal(url)) {
      return LocalAddonHost.instance.getJson(url);
    }
    if (!cacheResponses) return _fetch(url);
    final now = DateTime.now();
    final hit = _cache[url];
    if (hit != null) {
      final (fresh, stale) = policyFor(url);
      final age = now.difference(hit.at);
      if (age <= fresh) return hit.json;
      if (age <= fresh + stale) {
        // Stale: answer now, refresh behind.
        unawaited(_shared(url).then((_) {}, onError: (Object _) {}));
        return hit.json;
      }
    }
    return _shared(url);
  }

  Future<Object?> _shared(String url) {
    final running = _inflight[url];
    if (running != null) return running;
    final f = _fetch(url).then((json) {
      _cache.remove(url);
      _cache[url] = _CacheEntry(json, DateTime.now());
      if (_cache.length > _maxEntries) _cache.remove(_cache.keys.first);
      return json;
    });
    _inflight[url] = f;
    return f.whenComplete(() => _inflight.remove(url));
  }

  Future<Object?> _fetch(String url) async {
    final http.Response res;
    try {
      res = await _client.get(Uri.parse(url),
          headers: const {'Accept': 'application/json'}).timeout(timeout);
    } on TimeoutException {
      throw AddonHttpException(url, null, 'timeout');
    } catch (e) {
      throw AddonHttpException(url, null, e.toString());
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw AddonHttpException(url, res.statusCode);
    }
    try {
      return await decodeBytes(res.bodyBytes);
    } on FormatException {
      throw AddonHttpException(url, res.statusCode, 'not JSON');
    }
  }

  /// JSON from UTF-8 bytes; big bodies (Torrentio answers run to 0.5 MB)
  /// on a background isolate so scrolling does not stutter.
  static Future<Object?> decodeBytes(List<int> bytes) async {
    if (bytes.length < isolateDecodeBytes) {
      return jsonDecode(utf8.decode(bytes));
    }
    return Isolate.run(() => jsonDecode(utf8.decode(bytes)));
  }

  Object? decode(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      throw AddonHttpException('asset', null, 'not JSON');
    }
  }

  Future<StremioManifest> manifest(String manifestUrl) async =>
      StremioManifest.fromJson(await getJson(manifestUrl));

  Future<List<StremioMeta>> catalog(
    String base,
    String type,
    String id, {
    Map<String, String> extra = const <String, String>{},
  }) async {
    final json = await getJson(resourceUrl(base, 'catalog', type, id, extra));
    final metas = json is Map ? json['metas'] : null;
    if (metas is! List) return const <StremioMeta>[];
    return metas
        .map(StremioMeta.fromJson)
        .where((m) => m.id.isNotEmpty)
        .map((m) => m.type.isEmpty
            ? StremioMeta(
                id: m.id,
                type: type,
                name: m.name,
                poster: m.poster,
                background: m.background,
                logo: m.logo,
                description: m.description,
                releaseInfo: m.releaseInfo,
                imdbRating: m.imdbRating,
                genres: m.genres,
                imdbId: m.imdbId,
                tmdbId: m.tmdbId,
              )
            : m)
        .toList(growable: false);
  }

  Future<StremioMeta?> meta(String base, String type, String id) async {
    final json = await getJson(resourceUrl(base, 'meta', type, id));
    final meta = json is Map ? json['meta'] : null;
    if (meta is! Map) return null;
    return StremioMeta.fromJson(meta);
  }

  Future<List<StremioStream>> streams(
    String base,
    String type,
    String id, {
    String addonName = '',
    String? preferLanguage,
  }) async {
    final json = await getJson(resourceUrl(
        withPreferredLanguage(base, preferLanguage), 'stream', type, id));
    final streams = json is Map ? json['streams'] : null;
    if (streams is! List) return const <StremioStream>[];
    return streams
        .map((s) =>
            StremioStream.fromJson(s, addonName: addonName, requestId: id))
        .where((s) => s.kind != StreamKind.unknown)
        .toList(growable: false);
  }

  Future<List<StremioSubtitle>> subtitles(
    String base,
    String type,
    String id, {
    Map<String, String> extra = const <String, String>{},
    String addonName = '',
  }) async {
    final json = await getJson(resourceUrl(base, 'subtitles', type, id, extra));
    final subs = json is Map ? json['subtitles'] : null;
    if (subs is! List) return const <StremioSubtitle>[];
    return subs
        .map((s) => StremioSubtitle.fromJson(s, addonName: addonName))
        .where((s) => s.url.isNotEmpty)
        .toList(growable: false);
  }

  void close() => _client.close();
}

/// [addonBaseUrl], or the input when it is not a URL.
String addonBaseUrlSafe(String manifestUrl) {
  try {
    return addonBaseUrl(manifestUrl);
  } catch (_) {
    return manifestUrl;
  }
}

class _CacheEntry {
  _CacheEntry(this.json, this.at);
  final Object? json;
  final DateTime at;
}
