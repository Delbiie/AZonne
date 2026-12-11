import 'language_policy.dart' show AppLanguage;
import 'dart:async';

import '../addons/addon_circuit_breaker.dart';
import '../addons/addon_store.dart';
import '../addons/addon_taxonomy.dart';
import '../addons/stremio_client.dart' show CancelToken;
import '../addons/stremio_models.dart';
import 'source_candidate.dart';
import 'torrent_aggregator.dart';

/// One place to ask: a built-in provider or a stream add-on.
class SourceJob {
  SourceJob({
    required this.key,
    required this.name,
    required this.fetch,
    this.fetchWithCancel,
    this.timeout,
    this.isAddon = false,
  });

  /// `builtin:<code>` or `addon:<id>`.
  final String key;
  final String name;
  final Future<List<SourceCandidate>> Function() fetch;

  /// Optional cancellation-aware fetcher; preferred over [fetch] when set.
  final Future<List<SourceCandidate>> Function(CancelToken cancelToken)?
      fetchWithCancel;

  /// Overrides the gatherer's per-job timeout.
  final Duration? timeout;
  final bool isAddon;
}

enum JobState { pending, loading, done, failed, timedOut }

class JobStatus {
  const JobStatus(this.job, this.state, {this.count = 0, this.error});
  final SourceJob job;
  final JobState state;
  final int count;
  final String? error;

  bool get finished => state != JobState.pending && state != JobState.loading;
}

/// Everything gathered so far.
class GatherSnapshot {
  const GatherSnapshot(this.candidates, this.jobs,
      {this.complete = false, this.softExpired = false});
  final List<SourceCandidate> candidates;
  final List<JobStatus> jobs;

  /// Every job answered, failed or timed out.
  final bool complete;

  /// The soft deadline passed: decide with the best so far.
  final bool softExpired;

  int get finishedJobs => jobs.where((j) => j.finished).length;
}

/// Asks every built-in provider and every enabled stream add-on with bounded
/// concurrency, each with its own timeout, and reports answers as they land.
/// One slow or broken source never holds the others up, and nothing stops at
/// the first success: the ranking needs to see them all.
class SourceGatherer {
  SourceGatherer(
    this.jobs, {
    this.timeout = const Duration(seconds: 8),
    this.softTimeout,
    this.maxConcurrency = 6,
    this.emitDebounce = const Duration(milliseconds: 120),
  });

  final List<SourceJob> jobs;

  /// Hard limit per job (unless the job sets its own).
  final Duration timeout;

  /// After this the snapshot says [GatherSnapshot.softExpired]; the jobs
  /// still run to their hard limit.
  final Duration? softTimeout;

  /// Maximum number of concurrent jobs running at once.
  final int maxConcurrency;

  /// Trailing coalescing window for rapid consecutive updates.
  final Duration emitDebounce;

  Timer? _softTimer;
  Timer? _debounceTimer;
  DateTime? _lastEmitAt;
  bool _softExpired = false;
  bool _emittedPlayable = false;

  final _controller = StreamController<GatherSnapshot>.broadcast();
  final List<SourceCandidate> _candidates = <SourceCandidate>[];
  final Set<String> _seenIds = <String>{};
  final Map<String, int> _canonicalIndex = <String, int>{};
  final List<CancelToken> _activeTokens = <CancelToken>[];
  late final List<JobStatus> _status = <JobStatus>[
    for (final j in jobs) JobStatus(j, JobState.pending),
  ];
  Completer<GatherSnapshot>? _done;
  bool _cancelled = false;
  int _order = 0;

  Stream<GatherSnapshot> get updates => _controller.stream;
  GatherSnapshot get snapshot => GatherSnapshot(
        List<SourceCandidate>.unmodifiable(_candidates),
        List<JobStatus>.unmodifiable(_status),
        complete: _status.every((s) => s.finished),
        softExpired: _softExpired,
      );

  /// Starts every job in priority order via a bounded worker pool; completes
  /// when all have finished (or [cancel]).
  Future<GatherSnapshot> run() {
    final done = _done;
    if (done != null) return done.future;
    final c = _done = Completer<GatherSnapshot>();
    if (jobs.isEmpty) {
      c.complete(snapshot);
      _controller.add(snapshot);
      return c.future;
    }
    final soft = softTimeout;
    if (soft != null) {
      _softTimer = Timer(soft, () {
        if (_cancelled || _controller.isClosed) return;
        _softExpired = true;
        _emit(immediate: true);
      });
    }

    // Prioritize built-in and healthy add-on jobs first; degraded/half-open last.
    final breaker = AddonCircuitBreaker.instance;
    final order = <int>[for (var i = 0; i < jobs.length; i++) i];
    order.sort((a, b) {
      final ja = jobs[a], jb = jobs[b];
      final pa = !ja.isAddon
          ? 0
          : breaker.failureCount(ja.key) == 0
              ? 1
              : 2;
      final pb = !jb.isAddon
          ? 0
          : breaker.failureCount(jb.key) == 0
              ? 1
              : 2;
      final r = pa.compareTo(pb);
      return r != 0 ? r : a.compareTo(b);
    });

    var next = 0;
    final poolSize = maxConcurrency < 1
        ? jobs.length
        : (jobs.length < maxConcurrency ? jobs.length : maxConcurrency);

    Future<void> runWorker() async {
      while (!_cancelled) {
        if (next >= order.length) return;
        final idx = order[next++];
        await _runOne(idx);
      }
    }

    for (var w = 0; w < poolSize; w++) {
      unawaited(runWorker());
    }
    _emit(immediate: true);
    return c.future;
  }

  Future<void> _runOne(int i) async {
    if (_cancelled) return;
    final job = jobs[i];
    _status[i] = JobStatus(job, JobState.loading);
    final limit = job.timeout ?? timeout;
    final token = CancelToken();
    _activeTokens.add(token);
    try {
      final future = job.fetchWithCancel != null
          ? Future<List<SourceCandidate>>.sync(() => job.fetchWithCancel!(token))
          : Future<List<SourceCandidate>>.sync(job.fetch);
      final items = await future.timeout(limit, onTimeout: () {
        token.cancel();
        throw TimeoutException('No answer in ${limit.inSeconds} s', limit);
      });
      if (_cancelled) return;
      var added = 0;
      var hasPlayableNow = false;
      for (final c in items) {
        if (!_seenIds.add(c.id)) continue;
        c.sourceKey ??= job.key;
        final cKey = canonicalCandidateKey(c);
        final existingIdx =
            cKey.startsWith('bt:') ? _canonicalIndex[cKey] : null;
        if (existingIdx != null) {
          _candidates[existingIdx] =
              mergeTorrentCandidates(_candidates[existingIdx], c);
          if (_candidates[existingIdx].playable) hasPlayableNow = true;
        } else {
          final idx = _candidates.length;
          _candidates.add(c..order = _order++);
          if (cKey.startsWith('bt:')) _canonicalIndex[cKey] = idx;
          added++;
          if (c.playable) hasPlayableNow = true;
        }
      }
      _status[i] = JobStatus(job, JobState.done, count: added);
      final firstPlayable = hasPlayableNow && !_emittedPlayable;
      if (firstPlayable) _emittedPlayable = true;
      _emit(immediate: firstPlayable);
    } catch (e) {
      token.cancel();
      if (_cancelled) return;
      _status[i] = JobStatus(
        job,
        e is TimeoutException ? JobState.timedOut : JobState.failed,
        error: e is TimeoutException
            ? 'No answer in ${limit.inSeconds} s'
            : e.toString(),
      );
      _emit();
    } finally {
      _activeTokens.remove(token);
    }
  }

  void _emit({bool immediate = false}) {
    if (_cancelled || _controller.isClosed) return;
    final snap = snapshot;
    if (snap.complete) {
      _flush(snap);
      return;
    }
    if (immediate || emitDebounce <= Duration.zero) {
      _flush(snap);
      return;
    }
    final now = DateTime.now();
    final last = _lastEmitAt;
    if (last == null || now.difference(last) >= emitDebounce) {
      _flush(snap);
      return;
    }
    _debounceTimer ??= Timer(emitDebounce, () {
      _debounceTimer = null;
      if (_cancelled || _controller.isClosed) return;
      _flush(snapshot);
    });
  }

  void _flush(GatherSnapshot snap) {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _lastEmitAt = DateTime.now();
    if (!_controller.isClosed) _controller.add(snap);
    if (snap.complete) {
      _softTimer?.cancel();
      final d = _done;
      if (d != null && !d.isCompleted) d.complete(snap);
      unawaited(_controller.close());
    }
  }

  /// Stops listening and cancels active job tokens; later answers are dropped.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _softTimer?.cancel();
    _debounceTimer?.cancel();
    _debounceTimer = null;
    for (final t in List<CancelToken>.of(_activeTokens)) {
      t.cancel();
    }
    _activeTokens.clear();
    final d = _done;
    if (d != null && !d.isCompleted) d.complete(snapshot);
    unawaited(_controller.close());
  }
}

/// The first of [ids] an add-on takes for streams of [type], like
/// [askAll] does.
String? idForAddon(InstalledAddon addon, String type, List<String> ids) {
  final m = addon.stremio;
  if (m == null) return null;
  for (final id in ids) {
    if (m.supports('stream', type, id)) return id;
  }
  return null;
}

/// A job per enabled stream add-on that serves [type] for one of [ids].
List<SourceJob> addonJobs(
  AddonStore store,
  String type,
  List<String> ids, {
  Duration? timeout,
}) =>
    <SourceJob>[
      for (final a in store.enabledStremio)
        if (idForAddon(a, type, ids) case final id?)
          SourceJob(
            key: 'addon:${a.id}',
            name: a.name,
            isAddon: true,
            timeout: timeout,
            fetch: () async {
              final streams = await store.client.streams(a.baseUrl!, type, id,
                  addonName: a.name, preferLanguage: AppLanguage.current);
              return <SourceCandidate>[
                for (final StremioStream s in streams)
                  if (!isPlaceholderStream(s)) SourceCandidate.addon(s),
              ];
            },
            fetchWithCancel: (token) async {
              final key = 'addon:${a.id}';
              final breaker = AddonCircuitBreaker.instance;
              final streams = await store.client.streams(
                a.baseUrl!,
                type,
                id,
                addonName: a.name,
                preferLanguage: AppLanguage.current,
                cancelToken: token,
                timeoutOverride: timeout == null
                    ? null
                    : breaker.effectiveTimeout(key, timeout),
              );
              return <SourceCandidate>[
                for (final StremioStream s in streams)
                  if (!isPlaceholderStream(s)) SourceCandidate.addon(s),
              ];
            },
          ),
    ];
