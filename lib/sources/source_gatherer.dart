import 'language_policy.dart' show AppLanguage;
import 'dart:async';

import '../addons/addon_store.dart';
import '../addons/addon_taxonomy.dart';
import '../addons/stremio_models.dart';
import 'source_candidate.dart';

/// One place to ask: a built-in provider or a stream add-on.
class SourceJob {
  SourceJob({
    required this.key,
    required this.name,
    required this.fetch,
    this.timeout,
    this.isAddon = false,
  });

  /// `builtin:<code>` or `addon:<id>`.
  final String key;
  final String name;
  final Future<List<SourceCandidate>> Function() fetch;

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

/// Asks every built-in provider and every enabled stream add-on at once,
/// each with its own timeout, and reports each answer as it lands. One
/// slow or broken source never holds the others up, and nothing stops at
/// the first success: the ranking needs to see them all.
class SourceGatherer {
  SourceGatherer(this.jobs,
      {this.timeout = const Duration(seconds: 8), this.softTimeout});

  final List<SourceJob> jobs;

  /// Hard limit per job (unless the job sets its own).
  final Duration timeout;

  /// After this the snapshot says [GatherSnapshot.softExpired]; the jobs
  /// still run to their hard limit.
  final Duration? softTimeout;
  Timer? _softTimer;
  bool _softExpired = false;

  final _controller = StreamController<GatherSnapshot>.broadcast();
  final List<SourceCandidate> _candidates = <SourceCandidate>[];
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

  /// Starts every job; completes when all have finished (or [cancel]).
  Future<GatherSnapshot> run() {
    final done = _done;
    if (done != null) return done.future;
    final c = _done = Completer<GatherSnapshot>();
    if (jobs.isEmpty) {
      c.complete(snapshot);
      _controller.add(snapshot);
      return c.future;
    }
    for (var i = 0; i < jobs.length; i++) {
      _start(i);
    }
    final soft = softTimeout;
    if (soft != null) {
      _softTimer = Timer(soft, () {
        if (_cancelled || _controller.isClosed) return;
        _softExpired = true;
        _emit();
      });
    }
    _emit();
    return c.future;
  }

  void _start(int i) {
    final job = jobs[i];
    _status[i] = JobStatus(job, JobState.loading);
    final limit = job.timeout ?? timeout;
    Future<List<SourceCandidate>>.sync(job.fetch).timeout(limit).then(
      (items) {
        if (_cancelled) return;
        final seen = _candidates.map((c) => c.id).toSet();
        var added = 0;
        for (final c in items) {
          if (seen.add(c.id)) {
            c.sourceKey ??= job.key;
            _candidates.add(c..order = _order++);
            added++;
          }
        }
        _status[i] = JobStatus(job, JobState.done, count: added);
        _emit();
      },
      onError: (Object e) {
        if (_cancelled) return;
        _status[i] = JobStatus(
          job,
          e is TimeoutException ? JobState.timedOut : JobState.failed,
          error: e is TimeoutException
              ? 'No answer in ${limit.inSeconds} s'
              : e.toString(),
        );
        _emit();
      },
    );
  }

  void _emit() {
    final snap = snapshot;
    if (!_controller.isClosed) _controller.add(snap);
    if (snap.complete) {
      _softTimer?.cancel();
      final d = _done;
      if (d != null && !d.isCompleted) d.complete(snap);
      unawaited(_controller.close());
    }
  }

  /// Stops listening; later answers are dropped.
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _softTimer?.cancel();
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
          ),
    ];
