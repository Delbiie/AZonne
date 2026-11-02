// 4.7.0 item I: intro / recap / credits ranges for series and movies.
//
// Sources, best first, each one only fills what the ones before it lack:
//   1. TheIntroDB (api.theintrodb.org, TMDB ids, community timings)
//   2. AniSkip (api.aniskip.com) for anime, MAL id from api.ani.zip
//   3. chapter markers in the file (Intro / Opening / Credits / Ending …)
//   4. the intro the user skipped by hand in an earlier episode of the season
//   5. movies only: an estimate of the end credits (button only, never auto)
// Every range is checked against the real duration before it is used, so a
// wrong cut, an offset or a broken entry can never seek into garbage.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../services/introdb_service.dart';

export '../services/introdb_service.dart'
    show IntroDbSegment, IntroDbSegmentType, IntroDbTimings;

/// What a lookup is for.
@immutable
class SkipKey {
  const SkipKey.movie(this.tmdbId, {this.isAnime = false})
      : isTv = false,
        season = null,
        episode = null;
  const SkipKey.episode(this.tmdbId, int this.season, int this.episode,
      {this.isAnime = false})
      : isTv = true;

  final int tmdbId;
  final bool isTv;
  final int? season;
  final int? episode;
  final bool isAnime;

  bool get valid =>
      tmdbId > 0 && (!isTv || (season != null && episode != null));

  String get id => isTv ? 'tv:$tmdbId:s${season}e$episode' : 'movie:$tmdbId';
  String get seasonId => 'tv:$tmdbId:s$season';

  @override
  bool operator ==(Object other) => other is SkipKey && other.id == id;
  @override
  int get hashCode => id.hashCode;
  @override
  String toString() => id;
}

/// One chapter of the file (mpv chapter-list, mp4/mkv chapters).
@immutable
class SkipChapter {
  const SkipChapter(this.title, this.startMs);
  final String title;
  final int startMs;
}

// ---- validation -----------------------------------------------------------------

const _minSegmentMs = 4000;

/// Ranges that fit [durationMs]: clamped to the video, plausible for their
/// kind (an intro in the first half and at most 5 min / 25 %, credits in the
/// second half), every end known. Unknown duration: nothing is trusted.
List<IntroDbSegment> validateSegments(
    Iterable<IntroDbSegment> raw, int durationMs) {
  if (durationMs <= 0) return const <IntroDbSegment>[];
  final out = <IntroDbSegment>[];
  for (final s in raw) {
    var start = s.startMs < 0 ? 0 : s.startMs;
    var end = s.endMs ??
        (s.type == IntroDbSegmentType.credits ||
                s.type == IntroDbSegmentType.preview
            ? durationMs
            : -1);
    if (end < 0) continue; // an intro without an end: where would it go?
    if (start >= durationMs) continue;
    if (end > durationMs) end = durationMs;
    final len = end - start;
    if (len < _minSegmentMs) continue;
    switch (s.type) {
      case IntroDbSegmentType.intro:
      case IntroDbSegmentType.recap:
        if (start > durationMs * .5) continue;
        if (len > 5 * 60 * 1000 || len > durationMs * .25) continue;
      case IntroDbSegmentType.credits:
        if (start < durationMs * .5) continue;
        if (len > durationMs * .35) continue;
      case IntroDbSegmentType.preview:
        if (start < durationMs * .5) continue;
    }
    out.add(IntroDbSegment(
        type: s.type, startMs: start, endMs: end, source: s.source));
  }
  // Same kind overlapping: keep the first (best source) one.
  final kept = <IntroDbSegment>[];
  for (final s in out) {
    final clash = kept.any((k) =>
        k.type == s.type && s.startMs < k.endMs! && k.startMs < s.endMs!);
    if (!clash) kept.add(s);
  }
  kept.sort((a, b) => a.startMs.compareTo(b.startMs));
  return List.unmodifiable(kept);
}

// ---- chapters --------------------------------------------------------------------

final _introNames = RegExp(
    r'^(intro|opening|op|vorspann|title sequence|opening credits|'
    r'opening theme|main title|titles?)\b',
    caseSensitive: false);
final _recapNames = RegExp(
    r'^(recap|previously|rückblick|was bisher geschah|zuvor)\b',
    caseSensitive: false);
final _creditsNames = RegExp(
    r'^(credits|end credits|ending|ed|outro|abspann|closing|closing credits|'
    r'end titles?|nachspann)\b',
    caseSensitive: false);
final _previewNames = RegExp(
    r'^(preview|next episode|vorschau|nächste folge)\b',
    caseSensitive: false);

IntroDbSegmentType? _chapterType(String title) {
  final t = title.trim();
  if (_introNames.hasMatch(t)) return IntroDbSegmentType.intro;
  if (_recapNames.hasMatch(t)) return IntroDbSegmentType.recap;
  if (_creditsNames.hasMatch(t)) return IntroDbSegmentType.credits;
  if (_previewNames.hasMatch(t)) return IntroDbSegmentType.preview;
  return null;
}

/// Named chapters as ranges: a chapter runs until the next one starts.
List<IntroDbSegment> segmentsFromChapters(
    List<SkipChapter> chapters, int durationMs) {
  if (chapters.isEmpty || durationMs <= 0) return const <IntroDbSegment>[];
  final sorted = [...chapters]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final out = <IntroDbSegment>[];
  for (var i = 0; i < sorted.length; i++) {
    final type = _chapterType(sorted[i].title);
    if (type == null) continue;
    final end = i + 1 < sorted.length ? sorted[i + 1].startMs : durationMs;
    out.add(IntroDbSegment(
        type: type,
        startMs: sorted[i].startMs,
        endMs: end,
        source: 'chapters'));
  }
  return validateSegments(out, durationMs);
}

/// Movies without data: the end credits as a Skip credits button (the last
/// 4 %, 1 to 6 min). Never skipped by itself.
IntroDbSegment? estimateMovieCredits(int durationMs) {
  if (durationMs < 40 * 60 * 1000) return null;
  final len = (durationMs * .04).round().clamp(60 * 1000, 6 * 60 * 1000);
  return IntroDbSegment(
      type: IntroDbSegmentType.credits,
      startMs: durationMs - len,
      endMs: durationMs,
      source: 'estimate');
}

// ---- AniSkip ---------------------------------------------------------------------

/// Anime openings / endings from AniSkip, by the MAL id api.ani.zip maps
/// the TMDB id to.
class AniSkipSource {
  AniSkipSource({http.Client? client}) : _client = client ?? http.Client();
  final http.Client _client;
  final Map<String, ({int malId, int episode})?> _map = {};

  Future<List<IntroDbSegment>> fetch(SkipKey key, int durationMs) async {
    if (!key.isTv || !key.valid) return const <IntroDbSegment>[];
    final m = await _mal(key);
    if (m == null) return const <IntroDbSegment>[];
    final secs = (durationMs / 1000).round();
    final uri = Uri.parse('https://api.aniskip.com/v2/skip-times/'
        '${m.malId}/${m.episode}?types[]=op&types[]=ed&types[]=recap'
        '&types[]=mixed-op&types[]=mixed-ed&episodeLength=$secs');
    final r = await _client.get(uri).timeout(const Duration(seconds: 8));
    if (r.statusCode == 404) return const <IntroDbSegment>[];
    if (r.statusCode != 200) throw Exception('AniSkip HTTP ${r.statusCode}');
    final d = jsonDecode(r.body);
    if (d is! Map || d['found'] != true || d['results'] is! List) {
      return const <IntroDbSegment>[];
    }
    final out = <IntroDbSegment>[];
    for (final e in d['results'] as List) {
      if (e is! Map || e['interval'] is! Map) continue;
      final iv = e['interval'] as Map;
      final st = (iv['startTime'] as num?)?.toDouble();
      final en = (iv['endTime'] as num?)?.toDouble();
      if (st == null || en == null) continue;
      // Timings for another cut (length off by more than 20 s) are offset.
      final len = (e['episodeLength'] as num?)?.toDouble() ?? 0;
      if (len > 0 && secs > 0 && (len - secs).abs() > 20) continue;
      final type = switch ('${e['skipType']}') {
        'op' || 'mixed-op' => IntroDbSegmentType.intro,
        'ed' || 'mixed-ed' => IntroDbSegmentType.credits,
        'recap' => IntroDbSegmentType.recap,
        _ => null,
      };
      if (type == null) continue;
      out.add(IntroDbSegment(
          type: type,
          startMs: (st * 1000).round(),
          endMs: (en * 1000).round(),
          source: 'aniskip'));
    }
    return out;
  }

  Future<({int malId, int episode})?> _mal(SkipKey key) async {
    final k = key.id;
    if (_map.containsKey(k)) return _map[k];
    final r = await _client
        .get(Uri.parse(
            'https://api.ani.zip/mappings?themoviedb_id=${key.tmdbId}'))
        .timeout(const Duration(seconds: 8));
    ({int malId, int episode})? found;
    if (r.statusCode == 200) {
      final d = jsonDecode(r.body);
      final mal = d is Map && d['mappings'] is Map
          ? (d['mappings'] as Map)['mal_id']
          : null;
      if (mal is int && mal > 0) {
        var ep = key.episode!;
        // Episode keys of the entry are its own numbering; find this
        // season/episode among them.
        final eps = d['episodes'];
        if (eps is Map) {
          for (final e in eps.entries) {
            final v = e.value;
            if (v is Map &&
                v['seasonNumber'] == key.season &&
                v['episodeNumber'] == key.episode) {
              ep = int.tryParse('${e.key}') ?? ep;
              break;
            }
          }
        }
        found = (malId: mal, episode: ep);
      }
    } else if (r.statusCode != 404) {
      throw Exception('ani.zip HTTP ${r.statusCode}');
    }
    return _map[k] = found;
  }
}

// ---- store -----------------------------------------------------------------------

/// Cached source data, learned intros and the first watched episode of each
/// season, in SharedPreferences.
class SkipStore {
  SkipStore({this.now = DateTime.now});
  final DateTime Function() now;
  static const _cacheKey = 'fq_skip_cache_v1';
  static const _seasonKey = 'fq_skip_seasons_v1';
  static const _learnedKey = 'fq_skip_learned_v1';
  static const positiveTtl = Duration(days: 30);
  static const negativeTtl = Duration(days: 1);
  static const _maxEntries = 400;

  Future<Map<String, dynamic>> _read(String k) async {
    final p = await SharedPreferences.getInstance();
    try {
      final d = jsonDecode(p.getString(k) ?? '{}');
      return d is Map<String, dynamic> ? d : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<void> _write(String k, Map<String, dynamic> m) async {
    if (m.length > _maxEntries) {
      final keys = m.keys.toList();
      for (final x in keys.take(m.length - _maxEntries)) {
        m.remove(x);
      }
    }
    final p = await SharedPreferences.getInstance();
    await p.setString(k, jsonEncode(m));
  }

  /// null: nothing fresh cached; empty: known to have no data.
  Future<List<IntroDbSegment>?> cached(SkipKey key) async {
    final m = await _read(_cacheKey);
    final e = m[key.id];
    if (e is! Map) return null;
    final at = DateTime.fromMillisecondsSinceEpoch((e['at'] as int?) ?? 0);
    final list = e['s'] is List ? e['s'] as List : const [];
    final ttl = list.isEmpty ? negativeTtl : positiveTtl;
    if (now().difference(at) > ttl) return null;
    return [
      for (final x in list)
        if (x is Map)
          IntroDbSegment(
            type: IntroDbSegmentType.values.firstWhere((t) => t.name == x['t'],
                orElse: () => IntroDbSegmentType.intro),
            startMs: (x['a'] as num).toInt(),
            endMs: (x['b'] as num?)?.toInt(),
            source: '${x['src'] ?? 'introdb'}',
          ),
    ];
  }

  Future<void> save(SkipKey key, List<IntroDbSegment> s) async {
    final m = await _read(_cacheKey);
    m.remove(key.id);
    m[key.id] = {
      'at': now().millisecondsSinceEpoch,
      's': [
        for (final x in s)
          {'t': x.type.name, 'a': x.startMs, 'b': x.endMs, 'src': x.source},
      ],
    };
    await _write(_cacheKey, m);
  }

  /// The first episode of [key]'s season the user watched; records [key]
  /// when the season is new.
  Future<int> firstWatched(SkipKey key) async {
    final m = await _read(_seasonKey);
    final v = m[key.seasonId];
    if (v is int) return v;
    m[key.seasonId] = key.episode!;
    await _write(_seasonKey, m);
    return key.episode!;
  }

  Future<IntroDbSegment?> learned(SkipKey key) async {
    final m = await _read(_learnedKey);
    final e = m[key.seasonId];
    if (e is! Map) return null;
    return IntroDbSegment(
        type: IntroDbSegmentType.intro,
        startMs: (e['a'] as num).toInt(),
        endMs: (e['b'] as num).toInt(),
        source: 'learned');
  }

  Future<void> learn(SkipKey key, int startMs, int endMs) async {
    final m = await _read(_learnedKey);
    m.remove(key.seasonId);
    m[key.seasonId] = {'a': startMs, 'b': endMs, 'from': key.episode};
    await _write(_learnedKey, m);
  }
}

// ---- resolver --------------------------------------------------------------------

/// Layers the sources for one video. Network errors are not cached.
class SegmentResolver {
  SegmentResolver(
      {IntroDbService? introDb, AniSkipSource? aniSkip, SkipStore? store})
      : introDb = introDb ?? IntroDbService(),
        aniSkip = aniSkip ?? AniSkipSource(),
        store = store ?? SkipStore();

  static SegmentResolver instance = SegmentResolver();

  final IntroDbService introDb;
  final AniSkipSource aniSkip;
  final SkipStore store;

  Future<List<IntroDbSegment>> resolve(SkipKey key, int durationMs,
      {List<SkipChapter> chapters = const <SkipChapter>[]}) async {
    if (durationMs <= 0) return const <IntroDbSegment>[];
    final layers = <IntroDbSegment>[];
    if (key.valid) {
      var remote = await store.cached(key);
      if (remote == null) {
        var failed = false;
        final found = <IntroDbSegment>[];
        try {
          final t = await introDb.fetch(
              tmdbId: key.tmdbId,
              isTv: key.isTv,
              season: key.season,
              episode: key.episode,
              durationMs: durationMs);
          found.addAll(t.segments);
        } catch (e) {
          failed = true;
          debugPrint('[skip] IntroDB: $e');
        }
        final hasIntro = validateSegments(found, durationMs)
            .any((s) => s.type == IntroDbSegmentType.intro);
        if (key.isTv && key.isAnime && !hasIntro) {
          try {
            found.addAll(await aniSkip.fetch(key, durationMs));
          } catch (e) {
            failed = true;
            debugPrint('[skip] AniSkip: $e');
          }
        }
        remote = found;
        if (!failed || found.isNotEmpty) await store.save(key, found);
      }
      layers.addAll(remote);
    }
    layers.addAll(segmentsFromChapters(chapters, durationMs));
    if (key.isTv && key.valid) {
      final l = await store.learned(key);
      if (l != null) layers.add(l);
    }
    var out = validateSegments(_fill(layers), durationMs);
    if (!key.isTv &&
        key.valid &&
        !out.any((s) => s.type == IntroDbSegmentType.credits)) {
      final e = estimateMovieCredits(durationMs);
      if (e != null) out = validateSegments([...out, e], durationMs);
    }
    return out;
  }

  /// Per kind, the first source that has it wins (the list is in source
  /// order); a kind is never mixed from two sources.
  List<IntroDbSegment> _fill(List<IntroDbSegment> layers) {
    final src = <IntroDbSegmentType, String>{};
    final out = <IntroDbSegment>[];
    for (final s in layers) {
      final have = src[s.type];
      if (have != null && have != s.source) continue;
      src[s.type] = s.source;
      out.add(s);
    }
    return out;
  }
}

// ---- session ---------------------------------------------------------------------

/// What one playback does with its ranges: which one has a Skip button,
/// when the intro skips by itself, when the credits start.
///
/// Rule (4.7.0): the intro plays (with a Skip button) on the first episode
/// of a season the user watches; every later episode of that season skips
/// it by itself while 'Auto-skip intro' is on. Movies never auto-skip.
class SkipSession extends ChangeNotifier {
  SkipSession({
    required this.key,
    required this.seek,
    SegmentResolver? resolver,
    this.autoSkipIntro = true,
    this.autoSkipCredits = true,
  }) : resolver = resolver ?? SegmentResolver.instance;

  final SkipKey? key;
  final SegmentResolver resolver;
  final Future<void> Function(Duration to) seek;
  bool autoSkipIntro;
  bool autoSkipCredits;

  List<IntroDbSegment> segments = const <IntroDbSegment>[];
  IntroDbSegment? active;
  bool creditsActive = false;
  bool loaded = false;
  bool _firstOfSeason = true;
  int _durationMs = 0;
  final Set<IntroDbSegment> _done = <IntroDbSegment>{};

  /// Auto-skipped once; going back to watch it does not skip it again.
  final Set<IntroDbSegment> _autoDone = <IntroDbSegment>{};

  /// The intro was skipped by itself just now (for a toast).
  final ValueNotifier<int> autoSkipped = ValueNotifier<int>(0);

  /// Whether this episode skips its intro without a press.
  bool get autoSkips =>
      autoSkipIntro && (key?.isTv ?? false) && !_firstOfSeason;

  Future<void> load(int durationMs,
      {List<SkipChapter> chapters = const <SkipChapter>[]}) async {
    if (durationMs <= 0) return;
    _durationMs = durationMs;
    final k = key;
    if (k != null && k.isTv && k.valid) {
      try {
        _firstOfSeason = await resolver.store.firstWatched(k) == k.episode;
      } catch (_) {
        _firstOfSeason = true;
      }
    }
    try {
      segments = await resolver.resolve(k ?? const SkipKey.movie(0), durationMs,
          chapters: chapters);
    } catch (e) {
      debugPrint('[skip] resolve: $e');
      segments = const <IntroDbSegment>[];
    }
    loaded = true;
    notifyListeners();
  }

  bool get hasCredits =>
      segments.any((s) => s.type == IntroDbSegmentType.credits);

  /// Called with every position update.
  void onPosition(Duration position, Duration duration) {
    if (segments.isEmpty) return;
    final p = position.inMilliseconds;
    IntroDbSegment? now;
    var credits = false;
    for (final s in segments) {
      final inside = p >= s.startMs && p < s.endMs!;
      if (!inside) {
        // Back before a range: its button comes back.
        if (p < s.startMs) _done.remove(s);
        continue;
      }
      if (s.type == IntroDbSegmentType.credits) credits = true;
      if (now == null && !_done.contains(s)) now = s;
    }
    if (now != null &&
        now.type == IntroDbSegmentType.intro &&
        now.source != 'estimate' &&
        autoSkips &&
        !_autoDone.contains(now) &&
        now.endMs! - p > 1500) {
      _done.add(now);
      _autoDone.add(now);
      unawaited(_seekTo(now.endMs!));
      autoSkipped.value++;
      now = null;
    }
    if (now != active || credits != creditsActive) {
      active = now;
      creditsActive = credits;
      notifyListeners();
    }
  }

  /// The Skip button. Credits of a movie: false (the caller ends it).
  bool skip() {
    final s = active;
    if (s == null) return false;
    _done.add(s);
    active = null;
    notifyListeners();
    if (s.type == IntroDbSegmentType.credits &&
        s.endMs! >= _durationMs - 1000) {
      return false;
    }
    unawaited(_seekTo(s.endMs!));
    return true;
  }

  /// A forward seek by the user early in an episode without intro data: a
  /// hand-skipped intro, kept for the next episodes of the season.
  Future<void> onUserSeek(Duration from, Duration to) async {
    final k = key;
    if (k == null || !k.isTv || !k.valid) return;
    if (segments.any(
        (s) => s.type == IntroDbSegmentType.intro && s.source != 'learned')) {
      return;
    }
    final a = from.inMilliseconds, b = to.inMilliseconds;
    final len = b - a;
    if (a > 6 * 60 * 1000 || len < 20 * 1000 || len > 200 * 1000) return;
    if (_durationMs > 0 && b > _durationMs * .4) return;
    await resolver.store.learn(k, a, b);
  }

  Future<void> _seekTo(int ms) async {
    // Never past the end and never backwards.
    final cap = _durationMs > 0 ? _durationMs - 500 : ms;
    final to = ms > cap ? cap : ms;
    if (to <= 0) return;
    await seek(Duration(milliseconds: to));
  }

  @override
  void dispose() {
    autoSkipped.dispose();
    super.dispose();
  }
}
