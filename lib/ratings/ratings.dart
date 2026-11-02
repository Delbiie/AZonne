import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../catalog/media_item.dart';
import '../constants/app_constants.dart' show sharedPrefsSingleton;
import '../desktop/platform.dart';

/// Where a score comes from.
enum RatingSource {
  imdb('IMDb'),
  tmdb('TMDB'),
  rottenTomatoes('Rotten Tomatoes'),
  metacritic('Metacritic');

  const RatingSource(this.label);
  final String label;
}

/// The scores known for one title. Missing ones are null.
@immutable
class TitleRatings {
  const TitleRatings({
    this.imdb,
    this.tmdb,
    this.rottenTomatoes,
    this.metacritic,
    this.imdbId,
  });

  /// 0–10.
  final double? imdb;

  /// 0–10 (TMDB's vote average).
  final double? tmdb;

  /// Tomatometer, 0–100 %.
  final int? rottenTomatoes;

  /// Metascore, 0–100.
  final int? metacritic;
  final String? imdbId;

  bool get isEmpty =>
      imdb == null &&
      tmdb == null &&
      rottenTomatoes == null &&
      metacritic == null;

  bool has(RatingSource s) => switch (s) {
    RatingSource.imdb => imdb != null,
    RatingSource.tmdb => tmdb != null,
    RatingSource.rottenTomatoes => rottenTomatoes != null,
    RatingSource.metacritic => metacritic != null,
  };

  TitleRatings withTmdb(double? v) => TitleRatings(
    imdb: imdb,
    tmdb: v != null && v > 0 ? v : tmdb,
    rottenTomatoes: rottenTomatoes,
    metacritic: metacritic,
    imdbId: imdbId,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    if (imdb != null) 'i': imdb,
    if (rottenTomatoes != null) 'rt': rottenTomatoes,
    if (metacritic != null) 'mc': metacritic,
    if (imdbId != null) 'id': imdbId,
  };

  factory TitleRatings.fromJson(Map<String, Object?> m) => TitleRatings(
    imdb: (m['i'] as num?)?.toDouble(),
    rottenTomatoes: (m['rt'] as num?)?.toInt(),
    metacritic: (m['mc'] as num?)?.toInt(),
    imdbId: m['id'] as String?,
  );
}

/// Parses Wikidata review scores: "94%" (Tomatometer) and "85/100"
/// (Metascore). Rotten Tomatoes' "7.4/10" average is not the Tomatometer
/// and is ignored.
int? parseRtScore(String s) {
  final m = RegExp(r'^\s*(\d{1,3})\s*%\s*$').firstMatch(s);
  final v = m == null ? null : int.parse(m[1]!);
  return v != null && v <= 100 ? v : null;
}

int? parseMetascore(String s) {
  final m = RegExp(r'^\s*(\d{1,3})\s*/\s*100\s*$').firstMatch(s);
  final v = m == null ? null : int.parse(m[1]!);
  return v != null && v <= 100 ? v : null;
}

/// Which ratings to draw on cards, and whether at all.
class RatingsPrefs extends ChangeNotifier {
  RatingsPrefs();

  static final RatingsPrefs instance = RatingsPrefs();
  static const _key = 'pro.ratings.prefs.v1';

  /// Ratings on wide cards, heroes and billboards (portrait posters carry
  /// RPDB's).
  bool onCards = true;

  /// In this order, at most [maxShown] of them.
  List<RatingSource> shown = <RatingSource>[
    RatingSource.imdb,
    RatingSource.rottenTomatoes,
    RatingSource.tmdb,
  ];
  static const maxShown = 3;

  bool shows(RatingSource s) => onCards && shown.contains(s);

  Future<void> load([SharedPreferences? prefs]) async {
    final p =
        prefs ??
        (isDesktop
            ? sharedPrefsSingleton
            : await SharedPreferences.getInstance());
    onCards = true;
    shown = [RatingSource.imdb, RatingSource.rottenTomatoes, RatingSource.tmdb];
    final raw = p.getString(_key);
    if (raw == null) {
      notifyListeners();
      return;
    }
    try {
      final m = jsonDecode(raw) as Map;
      onCards = m['onCards'] != false;
      final list = m['shown'];
      if (list is List) {
        shown = <RatingSource>[
          for (final n in list)
            for (final s in RatingSource.values)
              if (s.name == n) s,
        ];
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> update(void Function(RatingsPrefs p) change) async {
    change(this);
    if (shown.length > maxShown) shown = shown.take(maxShown).toList();
    notifyListeners();
    final p = isDesktop
        ? sharedPrefsSingleton
        : await SharedPreferences.getInstance();
    await p.setString(
      _key,
      jsonEncode(<String, Object?>{
        'onCards': onCards,
        'shown': <String>[for (final s in shown) s.name],
      }),
    );
  }
}

/// Free, keyless rating lookups, batched and cached:
/// - Wikidata (SPARQL): IMDb id, Rotten Tomatoes Tomatometer, Metascore,
///   looked up by TMDB id, up to [batchSize] titles per request;
/// - Cinemeta (Stremio's public metadata add-on): the current IMDb rating;
/// - TMDB's vote average comes with the title itself.
class RatingsService extends ChangeNotifier {
  RatingsService({
    http.Client? client,
    this.ttl = const Duration(days: 5),
    this.debounce = const Duration(milliseconds: 120),
    this.cinemetaBase = 'https://v3-cinemeta.strem.io',
    this.wikidataEndpoint = 'https://query.wikidata.org/sparql',
    bool? online,
  }) : _client = client ?? http.Client(),
       online = online ?? !_underTest;

  static final bool _underTest =
      !kIsWeb && Platform.environment.containsKey('FLUTTER_TEST');

  /// Whether to ask the network; off under `flutter test` unless a test
  /// opts in, so widget tests never leave lookups pending.
  final bool online;

  static RatingsService instance = RatingsService();

  final http.Client _client;
  final Duration ttl;
  final Duration debounce;
  final String cinemetaBase;
  final String wikidataEndpoint;
  static const batchSize = 40;
  static const _prefsKey = 'pro.ratings.cache.v1';

  final Map<String, TitleRatings> _cache = <String, TitleRatings>{};
  final Map<String, int> _fetchedAt = <String, int>{};
  final Set<String> _inFlight = <String>{};
  final Map<String, MediaKind> _queue = <String, MediaKind>{};
  Timer? _timer;
  Timer? _persistTimer;
  bool _restored = false;

  /// Requests made, by service (for tests and the audit).
  final Map<String, int> requests = <String, int>{'wikidata': 0, 'cinemeta': 0};

  static String keyOf(MediaKind kind, int id) =>
      '${kind == MediaKind.movie ? 'm' : 's'}:$id';

  /// What is known for [item] now (TMDB's vote at least); asks for the
  /// rest in the background, notifying when it lands.
  TitleRatings ratingsFor(MediaItem item) {
    // An add-on title not on TMDB: its own score is IMDb's.
    if (item.fromAddon && item.id <= 0) {
      return TitleRatings(imdb: item.rating?.toDouble());
    }
    final key = keyOf(item.kind, item.id);
    final known = _cache[key] ?? const TitleRatings();
    if (item.id > 0) _want(key, item.kind);
    return known.withTmdb(item.rating?.toDouble());
  }

  /// The cached scores without asking for more.
  TitleRatings? peek(MediaKind kind, int id) => _cache[keyOf(kind, id)];

  void _want(String key, MediaKind kind) {
    if (!online) return;
    final at = _fetchedAt[key];
    final fresh =
        at != null &&
        DateTime.now().millisecondsSinceEpoch - at < ttl.inMilliseconds;
    if (fresh || _inFlight.contains(key) || _queue.containsKey(key)) return;
    _queue[key] = kind;
    _timer ??= Timer(debounce, _flush);
  }

  /// Loads the on-disk cache (once).
  Future<void> restore([SharedPreferences? prefs]) async {
    if (_restored) return;
    _restored = true;
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      final raw = p.getString(_prefsKey);
      if (raw == null) return;
      final m = jsonDecode(raw) as Map;
      for (final e in m.entries) {
        final v = Map<String, Object?>.from(e.value as Map);
        _cache[e.key as String] = TitleRatings.fromJson(v);
        _fetchedAt[e.key as String] = (v['t'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {}
  }

  void _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(seconds: 2), () async {
      try {
        final p = await SharedPreferences.getInstance();
        // Keep the newest 1500 titles.
        final keys = _fetchedAt.keys.toList()
          ..sort((a, b) => _fetchedAt[b]!.compareTo(_fetchedAt[a]!));
        await p.setString(
          _prefsKey,
          jsonEncode(<String, Object?>{
            for (final k in keys.take(1500))
              if (_cache[k] != null)
                k: <String, Object?>{
                  ..._cache[k]!.toJson(),
                  't': _fetchedAt[k],
                },
          }),
        );
      } catch (_) {}
    });
  }

  /// Fetches everything queued now (tests call it instead of waiting).
  Future<void> flush() async {
    _timer?.cancel();
    await _flush();
  }

  Future<void> _flush() async {
    _timer = null;
    if (_queue.isEmpty) return;
    final batch = Map<String, MediaKind>.of(_queue);
    _queue.clear();
    _inFlight.addAll(batch.keys);
    try {
      final byKind = <MediaKind, List<int>>{};
      for (final e in batch.entries) {
        byKind
            .putIfAbsent(e.value, () => <int>[])
            .add(int.parse(e.key.substring(2)));
      }
      final found = <String, _Partial>{};
      for (final e in byKind.entries) {
        final ids = e.value;
        for (var i = 0; i < ids.length; i += batchSize) {
          final part = ids.sublist(
            i,
            i + batchSize > ids.length ? ids.length : i + batchSize,
          );
          found.addAll(await _wikidata(e.key, part));
        }
      }
      // IMDb ratings from Cinemeta, a few at a time.
      final todo = <String>[
        for (final k in batch.keys)
          if (found[k]?.imdbId != null) k,
      ];
      for (var i = 0; i < todo.length; i += 6) {
        await Future.wait(<Future<void>>[
          for (final k in todo.skip(i).take(6)) _cinemeta(batch[k]!, found[k]!),
        ]);
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final k in batch.keys) {
        final f = found[k];
        _cache[k] = f == null
            ? (_cache[k] ?? const TitleRatings())
            : TitleRatings(
                imdb: f.imdb ?? _cache[k]?.imdb,
                rottenTomatoes: f.rt ?? _cache[k]?.rottenTomatoes,
                metacritic: f.mc ?? _cache[k]?.metacritic,
                imdbId: f.imdbId,
              );
        _fetchedAt[k] = now;
      }
      notifyListeners();
      _schedulePersist();
    } catch (e) {
      debugPrint('[Ratings] lookup failed: $e');
      // Try these again in ten minutes, not on every rebuild.
      final retryAt =
          DateTime.now().millisecondsSinceEpoch -
          ttl.inMilliseconds +
          const Duration(minutes: 10).inMilliseconds;
      for (final k in batch.keys) {
        _fetchedAt[k] ??= retryAt;
      }
    } finally {
      _inFlight.removeAll(batch.keys);
    }
  }

  Future<Map<String, _Partial>> _wikidata(MediaKind kind, List<int> ids) async {
    final prop = kind == MediaKind.movie ? 'P4947' : 'P4983';
    final values = ids.map((i) => '"$i"').join(' ');
    // Q105584: Rotten Tomatoes, Q150248: Metacritic. P585: point in time.
    final query =
        'SELECT ?tmdb ?imdb ?reviewer ?score ?when WHERE { '
        'VALUES ?tmdb { $values } ?item wdt:$prop ?tmdb . '
        'OPTIONAL { ?item wdt:P345 ?imdb . } '
        'OPTIONAL { ?item p:P444 ?st . ?st ps:P444 ?score ; pq:P447 ?reviewer . '
        'OPTIONAL { ?st pq:P585 ?when . } '
        'FILTER(?reviewer IN (wd:Q105584, wd:Q150248)) } }';
    requests['wikidata'] = requests['wikidata']! + 1;
    final res = await _client
        .get(
          Uri.parse(
            wikidataEndpoint,
          ).replace(queryParameters: <String, String>{'query': query}),
          headers: const <String, String>{
            'Accept': 'application/sparql-results+json',
            'User-Agent': 'AZonne/4.3 (ratings; https://flixquest.pro)',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) {
      throw http.ClientException('wikidata ${res.statusCode}');
    }
    final body = await compute(_decodeJson, res.body);
    final out = <String, _Partial>{};
    final when = <String, String>{};
    for (final b in (body['results']['bindings'] as List)) {
      final m = b as Map;
      String? v(String k) => (m[k] as Map?)?['value'] as String?;
      final tmdb = v('tmdb');
      if (tmdb == null) continue;
      final key = '${kind == MediaKind.movie ? 'm' : 's'}:$tmdb';
      final p = out.putIfAbsent(key, _Partial.new);
      p.imdbId ??= v('imdb');
      final score = v('score');
      final reviewer = v('reviewer') ?? '';
      if (score == null) continue;
      final at = v('when') ?? '';
      if (reviewer.endsWith('Q105584')) {
        final rt = parseRtScore(score);
        if (rt != null && at.compareTo(when['$key/rt'] ?? '') >= 0) {
          p.rt = rt;
          when['$key/rt'] = at;
        }
      } else if (reviewer.endsWith('Q150248')) {
        final mc = parseMetascore(score);
        if (mc != null && at.compareTo(when['$key/mc'] ?? '') >= 0) {
          p.mc = mc;
          when['$key/mc'] = at;
        }
      }
    }
    return out;
  }

  Future<void> _cinemeta(MediaKind kind, _Partial p) async {
    try {
      requests['cinemeta'] = requests['cinemeta']! + 1;
      final type = kind == MediaKind.movie ? 'movie' : 'series';
      final res = await _client
          .get(Uri.parse('$cinemetaBase/meta/$type/${p.imdbId}.json'))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return;
      final m = jsonDecode(res.body) as Map;
      final r = (m['meta'] as Map?)?['imdbRating'];
      final v = r is num ? r.toDouble() : double.tryParse('$r');
      if (v != null && v > 0 && v <= 10) p.imdb = v;
    } catch (_) {}
  }

  /// Seeds the cache (tests, goldens).
  @visibleForTesting
  void seed(MediaKind kind, int id, TitleRatings r) {
    final k = keyOf(kind, id);
    _cache[k] = r;
    _fetchedAt[k] = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
  }

  @visibleForTesting
  void clearForTest() {
    _cache.clear();
    _fetchedAt.clear();
    _queue.clear();
    _inFlight.clear();
    requests.updateAll((_, __) => 0);
  }
}

class _Partial {
  String? imdbId;
  double? imdb;
  int? rt;
  int? mc;
}

Map<String, dynamic> _decodeJson(String s) =>
    Map<String, dynamic>.from(jsonDecode(s) as Map);
