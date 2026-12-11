import 'dart:async';

import 'package:flutter/material.dart';

import '../addons/addon_aggregate.dart';
import '../addons/addon_circuit_breaker.dart';
import '../addons/addon_store.dart';
import '../addons/addon_taxonomy.dart';
import '../addons/stremio_client.dart' show CancelToken;
import '../addons/stremio_models.dart';
import '../video_providers/common.dart';
import '../video_providers/names.dart';
import '../local/local_resolver.dart';
import 'debrid/debrid_enricher.dart';
import 'debrid/debrid_service.dart';
import 'debrid/debrid_store.dart';
import 'language_policy.dart';
import 'playback_prefs.dart';
import 'pro_device.dart';
import 'resume_cache.dart';
import 'smart_playback_host.dart' show UpgradeOptions;
import 'source_candidate.dart';
import 'source_gatherer.dart';
import 'source_ranking.dart';
import 'source_search.dart';
import 'ui/source_chooser.dart';
import 'usenet/usenet_jobs.dart';
import 'usenet/usenet_store.dart';

class SmartPlayOutcome {
  const SmartPlayOutcome(this.choice, this.prefetched, this.subtitles,
      {this.later, this.ranking, this.resumed = false});
  final SourceChoice choice;

  /// The whole search ranked once every source answered (or hit its
  /// limit): the torrent upgrade and, after a resume, the fallbacks.
  final Future<List<RankedCandidate>>? later;
  final RankingPrefs? ranking;

  /// Played the title's last source from the resume cache (no chooser).
  final bool resumed;

  /// What the host needs for the torrent upgrade, when it applies: the
  /// pick is built-in, upgrades are on and torrents allowed here.
  UpgradeOptions? upgradeOptions(PlaybackPrefs p, {Duration? runtime}) {
    final l = later, r = ranking;
    if (l == null || r == null || !p.autoUpgrade || !r.allowTorrents) {
      return null;
    }
    if (choice.chosen?.candidate.origin != CandidateOrigin.builtIn) {
      return null;
    }
    return UpgradeOptions(ranked: l, prefs: r, runtime: runtime);
  }

  /// Every built-in provider's answer, for the player's provider menu.
  final Map<String, Future<ProviderLoadResult>> prefetched;

  /// Subtitles from subtitle add-ons, for add-on and torrent streams.
  final Future<List<StremioSubtitle>> subtitles;
}

/// The ranking settings in force now: the user's choices, this network
/// (mobile-data cap, Wi-Fi-only torrents) and this device's decoders.
Future<RankingPrefs> currentRankingPrefs(PlaybackPrefs p) async {
  final net = await ProDevice.instance.network();
  final caps = await ProDevice.instance.capabilities();
  final torrentsAllowed = p.torrentsEnabled &&
      !(p.wifiOnly && net.type != 'unknown' && !net.isWifiLike);
  return RankingPrefs(
    maxHeight: p.capFor(mobileData: net.isMobileData),
    excludeTheatrical: p.excludeCam,
    minSeeders: p.minSeeders,
    // The user's own order if set; else the app language, then English.
    preferredLanguages: p.preferredLanguages.isNotEmpty
        ? p.preferredLanguages
        : preferredAudioLanguages(AppLanguage.current),
    allowTorrents: torrentsAllowed,
    allowDirect: p.allowDirect,
    allowDebrid: p.allowDebrid,
    allowUsenet: p.allowUsenet,
    preferUsenet: p.preferUsenet,
    preferDebrid: p.preferDebrid,
    debridCachedOnly: p.debridCachedOnly,
    autoPlayOff: Set<String>.of(p.autoPlayOff),
    capabilities: caps,
  );
}

/// Jobs for every built-in provider, each on its own, keeping the futures
/// for the player.
List<SourceJob> builtInJobs(
  List<VideoProvider> providers,
  Future<ProviderLoadResult> Function(VideoProvider) load,
  Map<String, Future<ProviderLoadResult>> prefetched,
) =>
    <SourceJob>[
      for (final p in providers)
        SourceJob(
          key: 'builtin:${p.codeName}',
          name: p.displayName,
          fetch: () async {
            final f = prefetched[p.codeName] = Future<ProviderLoadResult>.sync(
              () => load(p),
            ).catchError(
                (Object e) => ProviderLoadResult(errorMessage: e.toString()));
            final r = await f;
            if (!r.success || r.videoLinks?.isNotEmpty != true) {
              throw Exception(r.errorMessage ?? 'No links');
            }
            return <SourceCandidate>[SourceCandidate.builtIn(p, r)];
          },
        ),
    ];

/// Jobs for every enabled stream add-on. Which add-ons to ask is decided
/// from the id shapes (IMDb "tt…" and "tmdb:…"); the real ids arrive in
/// [ids] (the IMDb id needs a TMDB lookup).
List<SourceJob> addonStreamJobs(
  AddonStore store,
  String type,
  Future<List<String>> ids, {
  required int? tmdbId,
  int? season,
  int? episode,
  Duration? timeout,
  List<String>? knownIds,
  AddonCircuitBreaker? breaker,
}) {
  final cb = breaker ?? AddonCircuitBreaker.instance;
  final fallbackIds = knownIds ??
      stremioIdsFor(
          tmdbId: tmdbId, season: season, episode: episode);
  final shapes = knownIds ??
      stremioIdsFor(
          imdbId: 'tt0000000',
          tmdbId: tmdbId,
          season: season,
          episode: episode);
  // Resolve IDs once with a bounded 4s timeout so a slow IMDb lookup never
  // burns every add-on's individual stream timeout.
  final sharedIds = ids.timeout(
    const Duration(seconds: 4),
    onTimeout: () => fallbackIds,
  );
  Future<List<SourceCandidate>> loadAddon(
    InstalledAddon a,
    String key,
    CancelToken? token,
  ) async {
    final resolvedIds = await sharedIds;
    final id = idForAddon(a, type, resolvedIds);
    if (id == null) return const <SourceCandidate>[];
    final effective =
        timeout == null ? null : cb.effectiveTimeout(key, timeout);
    try {
      final streams = await store.client.streams(
        a.baseUrl!,
        type,
        id,
        addonName: a.name,
        preferLanguage: AppLanguage.current,
        cancelToken: token,
        timeoutOverride: effective,
      );
      cb.recordSuccess(key);
      final list = <SourceCandidate>[
        for (final s in streams)
          if (!isPlaceholderStream(s)) SourceCandidate.addon(s),
      ];
      // Native Debrid (TorBox): cached torrents/NZBs become direct links,
      // the P2P candidate stays as the fallback.
      final provider = await _activeDebridProvider();
      if (provider == null || token?.isCancelled == true) return list;
      return enrichWithNativeDebrid(list, provider: provider);
    } catch (e) {
      if (token?.isCancelled != true) {
        cb.recordFailure(key);
      }
      rethrow;
    }
  }

  return <SourceJob>[
    for (final a in store.enabledStremio)
      if (idForAddon(a, type, shapes) != null && !cb.isOpen('addon:${a.id}'))
        SourceJob(
          key: 'addon:${a.id}',
          name: a.name,
          isAddon: true,
          timeout: timeout == null
              ? null
              : cb.effectiveTimeout('addon:${a.id}', timeout),
          fetch: () => loadAddon(a, 'addon:${a.id}', null),
          fetchWithCancel: (token) => loadAddon(a, 'addon:${a.id}', token),
        ),
  ];
}

/// The configured native Debrid provider (TorBox), or null; never throws.
Future<DebridProvider?> _activeDebridProvider() async {
  try {
    await DebridStore.instance.ensureLoaded();
    return DebridStore.instance.activeProvider();
  } catch (_) {
    return null;
  }
}

/// The jobs the user wants asked: sources switched off for search go.
List<SourceJob> selectJobs(List<SourceJob> jobs, PlaybackPrefs p) =>
    <SourceJob>[
      for (final j in jobs)
        if (p.searches(j.key)) j,
    ];

/// The title's search: every built-in provider and every enabled stream
/// add-on at once, each with the hard limit, reused from [cache] when the
/// details page already started it (or Play ran a few minutes ago).
SearchSession openSearchSession({
  required String stremioType,
  required Future<List<String>> ids,
  required int? tmdbId,
  int? season,
  int? episode,
  required List<VideoProvider> providers,
  required Future<ProviderLoadResult> Function(VideoProvider) loadProvider,
  required AddonStore store,
  required PlaybackPrefs prefs,
  List<String>? knownIds,
  SourceSearchCache? cache,
  String? title,
  int? year,
}) {
  final timeout = Duration(seconds: prefs.sourceTimeoutSeconds);
  final prefetched = <String, Future<ProviderLoadResult>>{};
  final every = <SourceJob>[
    ...builtInJobs(providers, loadProvider, prefetched),
    ...addonStreamJobs(store, stremioType, ids,
        tmdbId: tmdbId,
        season: season,
        episode: episode,
        timeout: timeout,
        knownIds: knownIds),
    // Native NZB indexer (treasure-maps.com): German-heavy catalogue.
    usenetJob(
      stremioType: stremioType,
      ids: ids,
      title: title,
      year: year,
      season: season,
      episode: episode,
      timeout: timeout,
    ),
  ];
  unawaited(prefs.noteSources(<String, String>{
    for (final j in every) j.key: j.name,
  }));
  final jobs = selectJobs(every, prefs);
  SearchSession create(DateTime now) => SearchSession(
        key: '',
        gatherer: SourceGatherer(jobs,
            timeout: timeout,
            softTimeout: Duration(seconds: prefs.softTimeoutSeconds)),
        prefetched: prefetched,
        ids: ids,
        created: now,
        subtitles: ids
            .then((i) => fetchSubtitles(store, stremioType, i))
            .then((answers) =>
                <StremioSubtitle>[for (final a in answers) ...a.items])
            .catchError((Object _) => const <StremioSubtitle>[]),
      );
  final c = cache ?? SourceSearchCache.instance;
  if (tmdbId == null && (knownIds == null || knownIds.isEmpty)) {
    final s = create(DateTime.now());
    unawaited(s.gatherer.run());
    return s;
  }
  return c.obtain(
      searchKey(
          type: stremioType,
          tmdbId: tmdbId,
          season: season,
          episode: episode,
          knownIds: knownIds,
          jobKeys: jobs.map((j) => j.key),
          languageKey: AppLanguage.current,
          debridKey: _deliveryKey(prefs)),
      create);
}

/// Salt for [searchKey]: the Debrid/NZB setup and delivery preferences that
/// change what the sources answer.
String? _deliveryKey(PlaybackPrefs p) {
  final parts = <String>[
    if (DebridStore.instance.activeKeySignature case final s?) s,
    if (UsenetStore.instance.signature case final s?) s,
    if (p.preferUsenet) 'usenet',
    if (p.preferDebrid) 'debrid',
    if (p.debridCachedOnly) 'cached',
  ];
  return parts.isEmpty ? null : parts.join('+');
}

/// Gathers built-in and add-on sources for a title in parallel and lets
/// the chooser pick (auto after the countdown, or by hand). The sheet
/// opens with the first result. [onUpdate] gets every snapshot (the
/// loading screen's provider list). Null: the user backed out.
Future<SmartPlayOutcome?> smartPick(
  BuildContext context, {
  required String title,
  required String stremioType,
  required Future<List<String>> ids,
  required int? tmdbId,
  int? season,
  int? episode,
  required List<VideoProvider> providers,
  required Future<ProviderLoadResult> Function(VideoProvider) loadProvider,
  required AddonStore store,
  PlaybackPrefs? prefs,
  bool? autoPlay,
  void Function(SourceGatherer gatherer)? onGatherer,
  List<String>? knownIds,
  bool openImmediately = false,
  Duration? runtime,
  String? originalLanguage,
  SourceSearchCache? cache,
  LastSource? last,
}) async {
  final p = prefs ?? PlaybackPrefs.instance;
  // For bitrate from file size: the title's runtime, else a typical one.
  final length = runtime ??
      (stremioType == 'series'
          ? const Duration(minutes: 45)
          : const Duration(minutes: 100));
  await p.ensureLoaded();
  // The local library first (4.8.0): every Play ends here, so a title or
  // episode on this PC plays at once from any entry point; the search
  // still runs behind it for "another source" and as the fallback.
  final local = await localCandidateFor(
      type: stremioType,
      tmdbId: tmdbId,
      season: season,
      episode: episode,
      knownIds: knownIds,
      ids: ids);
  if (!context.mounted) return null;
  await DebridStore.instance.ensureLoaded();
  await UsenetStore.instance.ensureLoaded();
  if (!context.mounted) return null;
  final session = openSearchSession(
    stremioType: stremioType,
    ids: ids,
    tmdbId: tmdbId,
    season: season,
    episode: episode,
    providers: providers,
    loadProvider: loadProvider,
    store: store,
    prefs: p,
    knownIds: knownIds,
    cache: cache,
    title: title,
  );
  final gatherer = session.gatherer;
  final jobs = gatherer.jobs;
  final prefetched = session.prefetched;
  onGatherer?.call(gatherer);
  final rankingFuture = currentRankingPrefs(p).then((r) => r.copyWith(
        originalLanguage: originalLanguage,
        expectedType: stremioType,
        expectedSeason: season,
        expectedEpisode: episode,
      ));
  final subtitles = session.subtitles;
  final all = gatherer.run();
  final later = Future.wait<Object>(<Future<Object>>[all, rankingFuture]).then(
      (v) => rankCandidates(
          (v[0] as GatherSnapshot).candidates, v[1] as RankingPrefs));

  if (local != null) {
    final ranking = await rankingFuture;
    if (!context.mounted) return null;
    final r = rankCandidates(<SourceCandidate>[local], ranking).first;
    return SmartPlayOutcome(
        SourceChoice(r, <RankedCandidate>[r], prefs: ranking),
        prefetched,
        subtitles,
        // "Lokal" stays the top entry of the source list behind the player.
        later: later.then((l) => <RankedCandidate>[
              r,
              ...l.where((c) => c.candidate.id != local.id),
            ]),
        ranking: ranking,
        resumed: true);
  }

  // Continue Watching (4.5.0 item 6): the last source, at once — unless
  // the app language changed and that source is proven to lack it (the
  // German search must run and pick a German stream instead).
  if (last != null) {
    final ranking = await rankingFuture;
    final wantFirst = ranking.preferredLanguages.isEmpty
        ? null
        : ranking.preferredLanguages.first;
    final lastCandidate = last.toCandidate();
    final lastLangs = lastCandidate == null
        ? const <String>{}
        : candidateLanguages(lastCandidate, ranking.originalLanguage);
    final wrongLanguage = wantFirst != null &&
        lastLangs.isNotEmpty &&
        !lastLangs.contains(wantFirst);
    final resumed =
        wrongLanguage ? null : await resumeCandidate(last, gatherer);
    if (!context.mounted) return null;
    if (resumed != null) {
      final r = rankCandidates(<SourceCandidate>[resumed], ranking).first;
      if (r.autoPlayable || r.demotion == Demotion.aboveCap) {
        return SmartPlayOutcome(
            SourceChoice(r, <RankedCandidate>[r], prefs: ranking),
            prefetched,
            subtitles,
            later: later,
            ranking: ranking,
            resumed: true);
      }
    }
  }

  // Open the sheet on the first playable result, or when all are in.
  final firstResult = Completer<void>();
  final sub = gatherer.updates.listen((s) {
    if (!firstResult.isCompleted && s.candidates.any((c) => c.playable)) {
      firstResult.complete();
    }
  });
  if (!openImmediately) {
    await Future.any<void>(
        <Future<void>>[firstResult.future, all.then((_) {})]);
  }
  await sub.cancel();
  final ranking = await rankingFuture;
  // The search keeps running (to its hard limit) for the cache.
  if (!context.mounted) return null;
  final snap = gatherer.snapshot;
  if (jobs.isEmpty ||
      (snap.complete && !snap.candidates.any((c) => c.playable))) {
    return SmartPlayOutcome(
        SourceChoice(null, const <RankedCandidate>[], prefs: ranking),
        prefetched,
        subtitles);
  }
  final choice = await showSourceChooser(
    context,
    gatherer: gatherer,
    prefs: ranking,
    title: title,
    autoPlay: autoPlay ?? p.autoPlay,
    countdownSeconds: p.countdownSeconds,
    runtime: length,
    upgradeLater: p.autoUpgrade && ranking.allowTorrents,
  );
  if (choice == null) return null;
  return SmartPlayOutcome(choice, prefetched, subtitles,
      later: later, ranking: ranking);
}

/// The candidate to resume [last] with: its add-on stream as it was (a
/// torrent then plays from the cache on disk), or its built-in provider's
/// fresh answer from [gatherer] (links expire, so the provider is asked
/// again; up to [wait]). Null: not available any more.
Future<SourceCandidate?> resumeCandidate(
  LastSource last,
  SourceGatherer gatherer, {
  Duration wait = const Duration(seconds: 6),
}) async {
  if (last.kind != LastSourceKind.builtIn) return last.toCandidate();
  final id = 'builtin:${last.providerCode}';
  final job = 'builtin:${last.providerCode}';
  SourceCandidate? find(GatherSnapshot s) {
    for (final c in s.candidates) {
      if (c.id == id && c.playable) return c;
    }
    return null;
  }

  bool gaveUp(GatherSnapshot s) =>
      s.complete ||
      s.jobs.any((j) => j.job.key == job && j.finished && find(s) == null);
  final now = find(gatherer.snapshot);
  if (now != null || gaveUp(gatherer.snapshot)) return now;
  try {
    final s = await gatherer.updates
        .firstWhere((s) => find(s) != null || gaveUp(s))
        .timeout(wait);
    return find(s);
  } catch (_) {
    return null;
  }
}

/// The local file for a title or episode as a [SourceCandidate], or null.
/// [ids] (the Stremio ids, which may need a network lookup) is only waited
/// for, briefly, when the known ids do not settle it and the library has
/// files of this kind at all.
Future<SourceCandidate?> localCandidateFor({
  required String type,
  int? tmdbId,
  int? season,
  int? episode,
  List<String>? knownIds,
  Future<List<String>>? ids,
  LocalResolver? resolver,
}) async {
  final res = resolver ?? LocalResolver.instance;
  try {
    var q = LocalQuery(
        type: type,
        tmdbId: tmdbId,
        season: season,
        episode: episode,
        ids: knownIds ?? const <String>[]);
    var f = await res.resolve(q);
    if (f == null && ids != null && res.hasAssigned(type)) {
      final more = await ids.timeout(const Duration(seconds: 3),
          onTimeout: () => const <String>[]);
      if (more.isNotEmpty) {
        q = LocalQuery(
            type: type,
            tmdbId: tmdbId,
            season: season,
            episode: episode,
            ids: <String>[...?knownIds, ...more]);
        f = await res.resolve(q);
      }
    }
    if (f == null) return null;
    return SourceCandidate.local(
        path: f.path,
        label: f.fileName,
        sizeBytes: f.size,
        height: f.height,
        languages: f.audioLanguages.toSet());
  } catch (e) {
    debugPrint('[local] resolve failed: $e');
    return null;
  }
}
