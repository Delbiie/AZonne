import 'dart:async';

import '../addons/stremio_models.dart';
import '../video_providers/common.dart';
import '../video_providers/names.dart';
import 'source_candidate.dart';
import 'source_gatherer.dart';
import 'source_ranking.dart';

/// Why the chooser stops waiting for more sources.
enum SearchReason {
  /// Keep waiting.
  wait,

  /// Every source answered (or hit the hard limit).
  complete,

  /// A good stream in the first wanted language is in.
  good,

  /// The soft deadline passed; the best so far is fit to play.
  soft,
}

/// Quality the search waits for before deciding early: 1080p, or the cap
/// when that is lower.
int goodHeight(RankingPrefs prefs) {
  final cap = prefs.maxHeight;
  return cap != null && cap < 1080 ? cap : 1000;
}

/// A stream worth starting without waiting for the rest: fit to auto-play,
/// in the first wanted language and at least [goodHeight]. With
/// [upgradeLater] (4.5.0 item 2: start built-in, switch to a better torrent
/// when it is ready) a built-in stream in that language is good at any
/// quality.
bool isGoodCandidate(RankedCandidate r, RankingPrefs prefs,
    {bool upgradeLater = false}) {
  if (!r.autoPlayable) return false;
  final c = r.candidate;
  if (languageRankOf(c, prefs.preferredLanguages, prefs.originalLanguage) !=
      0) {
    return false;
  }
  if (upgradeLater && c.origin == CandidateOrigin.builtIn) return true;
  return r.effectiveHeight >= goodHeight(prefs);
}

/// Decides whether to stop waiting, given the snapshot and its ranking
/// ([best] is the pick the chooser would make now).
SearchReason decideSearch(
  GatherSnapshot snap,
  RankedCandidate? best,
  RankingPrefs prefs, {
  bool upgradeLater = false,
}) {
  if (snap.complete) return SearchReason.complete;
  if (best == null) return SearchReason.wait;
  if (isGoodCandidate(best, prefs, upgradeLater: upgradeLater)) {
    return SearchReason.good;
  }
  if (snap.softExpired && best.autoPlayable) {
    // 4.5.1: the best so far is not in the first wanted language (an
    // English built-in stream with the app in German) while sources are
    // still out: wait for the stream add-ons (where dubbed releases come
    // from), up to the hard limit, rather than start in the wrong
    // language. A slow built-in server does not hold it up.
    final lang = languageRankOf(
        best.candidate, prefs.preferredLanguages, prefs.originalLanguage);
    // With [upgradeLater] a built-in pick switches to a stream in the
    // wanted language once one turns up (see pickUpgrade), so it can start.
    final upgradable =
        upgradeLater && best.candidate.origin == CandidateOrigin.builtIn;
    if (lang > 0 &&
        !upgradable &&
        snap.jobs.any((j) => j.job.isAddon && !j.finished)) {
      return SearchReason.wait;
    }
    return SearchReason.soft;
  }
  return SearchReason.wait;
}

/// One title's search, shared by the details page's prefetch and Play.
class SearchSession {
  SearchSession({
    required this.key,
    required this.gatherer,
    required this.prefetched,
    required this.ids,
    required this.created,
    required this.subtitles,
  });

  final String key;
  final SourceGatherer gatherer;

  /// Every built-in provider's answer, for the player's provider menu.
  final Map<String, Future<ProviderLoadResult>> prefetched;
  final Future<List<String>> ids;
  final DateTime created;
  final Future<List<StremioSubtitle>> subtitles;
}

/// Search results per title for a few minutes: opening the details page
/// starts the search, Play reuses it, and so does a second Play soon
/// after. A search that found nothing playable is not reused.
class SourceSearchCache {
  SourceSearchCache(
      {this.ttl = const Duration(minutes: 4), DateTime Function()? now})
      : _now = now ?? DateTime.now;

  static final SourceSearchCache instance = SourceSearchCache();

  final Duration ttl;
  final DateTime Function() _now;
  final Map<String, SearchSession> _sessions = <String, SearchSession>{};
  int hits = 0;
  int misses = 0;

  /// The live session for [key], or a new one from [create] (started).
  SearchSession obtain(String key, SearchSession Function(DateTime now) create,
      {bool fresh = false}) {
    _sweep();
    final s = _sessions[key];
    if (!fresh && s != null && _usable(s)) {
      hits++;
      return s;
    }
    misses++;
    s?.gatherer.cancel();
    final made = _sessions[key] = create(_now());
    unawaited(made.gatherer.run());
    return made;
  }

  SearchSession? peek(String key) {
    final s = _sessions[key];
    return s != null && _usable(s) ? s : null;
  }

  bool _usable(SearchSession s) {
    if (_now().difference(s.created) >= ttl) return false;
    final snap = s.gatherer.snapshot;
    return !(snap.complete && !snap.candidates.any((c) => c.playable));
  }

  void _sweep() {
    _sessions.removeWhere((_, s) {
      final old = _now().difference(s.created) >= ttl;
      if (old) s.gatherer.cancel();
      return old;
    });
  }

  void evict(String key) => _sessions.remove(key)?.gatherer.cancel();

  void clear() {
    for (final s in _sessions.values) {
      s.gatherer.cancel();
    }
    _sessions.clear();
    hits = 0;
    misses = 0;
  }
}

/// The cache key: the title and exactly which sources are asked.
String searchKey({
  required String type,
  int? tmdbId,
  int? season,
  int? episode,
  List<String>? knownIds,
  required Iterable<String> jobKeys,
}) =>
    '$type:${tmdbId ?? knownIds?.join('+') ?? ''}:${season ?? ''}:'
    '${episode ?? ''}|${(jobKeys.toList()..sort()).join(',')}';

/// The built-in provider list changes rarely: remembered for ten minutes,
/// so Play does not wait for it in front of the search.
class ProviderListCache {
  ProviderListCache(
      {this.ttl = const Duration(minutes: 10), DateTime Function()? now})
      : _now = now ?? DateTime.now;

  static final ProviderListCache instance = ProviderListCache();
  final Duration ttl;
  final DateTime Function() _now;
  Future<List<VideoProvider>>? _value;
  DateTime? _at;

  Future<List<VideoProvider>> get(Future<List<VideoProvider>> Function() load) {
    final v = _value, at = _at;
    if (v != null && at != null && _now().difference(at) < ttl) return v;
    _at = _now();
    final f = _value = load();
    // A failure is not remembered.
    f.then((list) {
      if (list.isEmpty && identical(_value, f)) _value = null;
    }, onError: (Object _) {
      if (identical(_value, f)) _value = null;
    });
    return f;
  }

  void clear() {
    _value = null;
    _at = null;
  }
}
