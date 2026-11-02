import 'dart:async';

import 'package:clock/clock.dart' as clk;

import 'dart:math' as math;

import '../l10n/tx.dart';
import '../sources/torrent_health.dart';
import 'prebuffer.dart';
import 'torrent_engine.dart';
import 'video_file_failsafe.dart';
import 'warmup.dart';

enum TorrentPhase {
  connecting,
  metadata,

  /// 4.7.0: the pre-flight speed check ("Checking source…").
  checking,
  buffering,
  ready,
  stalled,
  failed,
  stopped
}

/// What the buffering screen shows.
class TorrentProgress {
  const TorrentProgress(this.phase, this.status,
      {this.message,
      this.health,
      this.plan,
      this.have = 0,
      this.received = 0,
      this.rate = 0,
      this.lowBuffer = false,
      this.warmup,
      this.waited = Duration.zero});
  final TorrentPhase phase;
  final TorrentStatus? status;
  final String? message;

  /// The pre-flight verdict once known.
  final TorrentHealth? health;

  /// 4.7.5: the prebuffer target once measured, with the bytes [have]
  /// ready towards it and the median [rate] (bytes/s).
  final PrebufferPlan? plan;
  final int have;
  final double rate;

  /// 4.7.6: bytes of the target received, partial pieces included (the
  /// engine's startReceived / aheadReceived). Only for the progress and
  /// the wait shown: playback waits for [have] (verified pieces).
  final int received;

  /// What the progress and the wait are shown on.
  int get shown => math.max(have, received);

  /// While playing: the download falls behind and the ready buffer
  /// will run out before the end at this rate.
  final bool lowBuffer;

  /// 4.7.5 W: still warming up (not judged yet): "Finding peers…" or
  /// "Gaining speed…", never "too slow".
  final WarmupStage? warmup;

  /// How long the check has been running.
  final Duration waited;

  /// 0..1 of the required prebuffer (null: no plan yet).
  double? get fraction => plan?.fraction(shown);

  /// Seconds left to wait (null: no plan; infinite at rate 0).
  double? get etaSeconds => plan?.etaSeconds(shown);
}

/// 4.7.5 item T2/F3: how a torrent is vetted and prebuffered.
class TorrentPreflight {
  const TorrentPreflight({
    this.runtime,
    this.height,
    this.season,
    this.episode,
    this.startAt,
    this.fastStartAfter,
    this.maxWait = const Duration(minutes: 3),
    this.minBuffer = const Duration(seconds: 12),
    this.safety = 1.3,
    this.probeMin = WarmupRules.fastPassAfter,
    this.warmup = WarmupRules.warmup,
    this.judgeWindow = WarmupRules.judgeWindow,
    this.noPeerTimeout = WarmupRules.noPeerTimeout,
    this.maxJudge = WarmupRules.maxJudge,
    this.requireSeeders = true,
  });

  /// The title's real runtime (TMDB); null: 45 min episodes, 100 min films.
  final Duration? runtime;
  final int? height;
  final int? season;
  final int? episode;

  /// Resume position: the buffer counts from there.
  final Duration? startAt;

  /// Set: a wait longer than this throws [TorrentSlowStartException]
  /// (the torrent keeps downloading for a later upgrade).
  final Duration? fastStartAfter;

  /// A wait longer than this throws [TorrentUnhealthyException] unless
  /// the start is `acceptSlow` (then it plays after at most this long).
  final Duration maxWait;
  final Duration minBuffer;
  final double safety;

  /// 4.7.5 W: the earliest a fast swarm passes (no waiting for it).
  final Duration probeMin;

  /// 4.7.5 W: no "too slow" before [warmup] + [judgeWindow] after the
  /// metadata, and not while the rate or peer count still rises (up to
  /// [maxJudge]); no peer at all for [noPeerTimeout]: dead. See
  /// [WarmupRules].
  final Duration warmup;
  final Duration judgeWindow;
  final Duration noPeerTimeout;
  final Duration maxJudge;

  /// No live seeder and slower than the bitrate: rejected.
  final bool requireSeeders;

  Duration get effectiveRuntime =>
      runtime ??
      (episode != null
          ? const Duration(minutes: 45)
          : const Duration(minutes: 100));
}

/// The failsafe found no playable video in the file list (nothing of the
/// payload was downloaded; the torrent was removed).
class TorrentRejectedException implements Exception {
  TorrentRejectedException(this.verdict);
  final FileVerdict verdict;
  @override
  String toString() => verdict.reason;
}

/// Healthy, but the best source would make the viewer wait longer than
/// [TorrentPreflight.fastStartAfter]: play something else first. The
/// torrent stays added and keeps downloading (an upgrade target).
class TorrentSlowStartException implements Exception {
  TorrentSlowStartException(this.plan, this.health, this.have);
  final PrebufferPlan plan;
  final TorrentHealth health;
  final int have;
  double get etaSeconds => plan.etaSeconds(have);
  @override
  String toString() =>
      'Needs ${etaSeconds.toStringAsFixed(0)} s to buffer: $plan';
}

class TorrentStallException implements Exception {
  TorrentStallException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One torrent being streamed: added on [start], polled for the
/// buffering screen, removed (and its data deleted unless kept) on [stop].
class TorrentSession {
  TorrentSession(
    this.engine,
    this.request, {
    this.pollEvery = const Duration(seconds: 1),
    this.metadataTimeout,
    this.stallWindow = WarmupRules.noPeerTimeout,
    this.noDataWindow = const Duration(seconds: 90),
    this.keepData = false,
    DateTime Function()? clock,
  }) : _now = clock ?? (() => clk.clock.now());

  final TorrentEngine engine;
  final TorrentRequest request;
  final Duration pollEvery;
  final DateTime Function() _now;

  /// 4.7.0: no hard timeout any more. Only when set: no metadata by then
  /// gives up even while peers are connected (tests).
  final Duration? metadataTimeout;

  /// No peers and no new bytes for this long: stalled (item T).
  final Duration stallWindow;

  /// Peers but no new byte for this long: stalled.
  final Duration noDataWindow;

  /// The pre-flight verdict of the last [start].
  TorrentHealth? health;

  /// Keep the data in the cache after [stop] (cache-size cleanup still
  /// applies).
  final bool keepData;

  final _progress = StreamController<TorrentProgress>.broadcast();
  Stream<TorrentProgress> get progress => _progress.stream;
  TorrentProgress last = const TorrentProgress(TorrentPhase.connecting, null);

  String? _id;
  bool _stopped = false;
  Timer? _timer;

  String? get id => _id;
  TorrentStatus? get status => last.status;

  void _emit(TorrentProgress p) {
    last = p;
    if (!_progress.isClosed) _progress.add(p);
  }

  /// Adds the torrent and waits until the start of the file is buffered.
  /// Returns the localhost URL to hand the player.
  ///
  /// With [probe], the swarm's speed is measured first (4.7.5 W: a fast
  /// one passes after 5 s; "too slow" only after the warm-up, see
  /// [SpeedJudge]); too slow throws [TorrentUnhealthyException] unless [acceptSlow] (the
  /// torrent stays added: [stop] it). Gives up only on a real stall
  /// ([TorrentStallException]), never on a fixed timer.
  ///
  /// 4.7.5: with [preflight] the torrent is added on hold (metadata only),
  /// its file list vetted ([pickVideoFile]; nothing valid throws
  /// [TorrentRejectedException] before any payload), the chosen file's
  /// swarm measured live (median rate, live seeders) and as much
  /// prebuffered as [planPrebuffer] says. An engine that does not report
  /// the hold (an older one, the test fakes) takes the 4.7.0 path.
  Future<String> start(
      {TorrentHealthProbe? probe,
      bool acceptSlow = false,
      TorrentPreflight? preflight}) async {
    _emit(const TorrentProgress(TorrentPhase.connecting, null));
    final req = preflight == null ? request : request.copyWith(hold: true);
    final first = await engine.add(req);
    _id = first.id;
    if (_stopped) {
      await engine.remove(first.id, keepData: keepData);
      throw TorrentStallException('Stopped.');
    }
    final began = _now();
    final tracker = _tracker =
        TorrentStallTracker(window: stallWindow, noDataWindow: noDataWindow);
    TorrentHealth? verdict;
    while (!_stopped) {
      TorrentStatus st;
      try {
        st = await engine.status(first.id);
      } catch (e) {
        _emit(TorrentProgress(TorrentPhase.failed, last.status, message: '$e'));
        rethrow;
      }
      if (_stopped) break;
      final now = _now();
      if (preflight != null && st.hasInfo && st.hold) {
        return _preflight(first.id, preflight, tracker, acceptSlow);
      }
      _runtime = preflight?.effectiveRuntime ?? probe?.runtime;
      if (probe != null && verdict == null) {
        verdict = probe.feed(st, now);
        if (verdict != null) {
          health = verdict;
          if (probe.noPeers) {
            final m =
                tx('No peers found in {0} s.', [probe.noPeerTimeout.inSeconds]);
            _emit(TorrentProgress(TorrentPhase.stalled, st, message: m));
            throw TorrentStallException(m);
          }
          if (!verdict.healthy && !acceptSlow) {
            _emit(TorrentProgress(TorrentPhase.stalled, st,
                message: 'Too slow.', health: verdict));
            throw TorrentUnhealthyException(verdict);
          }
        }
      }
      final checking = probe != null && verdict == null;
      if (st.ready && !checking) {
        _emit(TorrentProgress(TorrentPhase.ready, st, health: verdict));
        _watch(tracker);
        return engine.streamUrl(st);
      }
      final stall = tracker.feed(st, now);
      final noInfoCap = metadataTimeout;
      final m = stall ??
          (!st.hasInfo && noInfoCap != null && now.difference(began) > noInfoCap
              ? 'No peers sent the torrent\'s details.'
              : null);
      if (m != null) {
        _emit(TorrentProgress(TorrentPhase.stalled, st, message: m));
        throw TorrentStallException(m);
      }
      _emit(TorrentProgress(
          !st.hasInfo
              ? TorrentPhase.metadata
              : checking
                  ? TorrentPhase.checking
                  : TorrentPhase.buffering,
          st,
          health: verdict,
          warmup: checking ? (probe.stage ?? WarmupStage.findingPeers) : null,
          waited: now.difference(began)));
      await Future<void>.delayed(pollEvery);
    }
    throw TorrentStallException('Stopped.');
  }

  /// The failsafe's verdict on the file list (4.7.5 F3).
  FileVerdict? fileVerdict;

  /// The prebuffer target (4.7.5 T2).
  PrebufferPlan? plan;

  /// Set by the host: the player's position, so the playback monitor
  /// measures the buffer ahead of it.
  Duration Function()? playPosition;

  /// The file's runtime, for the playback monitor.
  Duration? _runtime;
  int _fileSize = 0;
  int _fileIdx = -1;
  TorrentStallTracker? _tracker;
  final RateMeter _meter = RateMeter();

  /// Median download rate, bytes/s (pre-flight and playback).
  double get medianRate => _meter.median;

  static int _bytesOf(TorrentStatus st) =>
      st.usefulBytes > 0 ? st.usefulBytes : st.downloaded;

  int _offsetOf(Duration at, Duration dur, int size) {
    if (at <= Duration.zero || dur <= Duration.zero || size <= 0) return 0;
    final p = math.max(0, at.inMilliseconds - 4000) / dur.inMilliseconds;
    return (size * p).floor().clamp(0, size);
  }

  Future<String> _preflight(String id, TorrentPreflight pf,
      TorrentStallTracker tracker, bool acceptSlow) async {
    void checkStopped() {
      if (_stopped) throw TorrentStallException('Stopped.');
    }

    // 1. The file list, before a single payload byte.
    final full = await engine.status(id, files: true);
    checkStopped();
    final v = fileVerdict = pickVideoFile(full.files,
        fileIdxHint: request.fileIdx,
        fileNameHint: request.fileName,
        season: pf.season,
        episode: pf.episode,
        runtime: pf.runtime,
        height: pf.height);
    if (!v.ok) {
      _emit(TorrentProgress(TorrentPhase.failed, full, message: v.reason));
      _id = null;
      await engine.remove(id);
      throw TorrentRejectedException(v);
    }
    final f = v.file!;
    final dur = _runtime = pf.effectiveRuntime;
    _fileSize = f.size;
    _fileIdx = f.index;
    final bitrate = f.size / math.max(1, dur.inSeconds);
    final kbps = (bitrate * 8 / 1000).round();
    final startAt = pf.startAt ?? Duration.zero;
    final offset = _offsetOf(startAt, dur, f.size);
    final initial = math
        .min(f.size,
            math.max(4 << 20, (bitrate * pf.minBuffer.inSeconds).round()))
        .toInt();
    var st = await engine.select(id,
        fileIdx: f.index, startBytes: initial, bitrateKbps: kbps);
    if (offset > 0) await engine.focus(id, offset, initial);
    checkStopped();
    Future<TorrentStatus> poll() =>
        engine.status(id, at: offset > 0 ? offset : null);
    int haveOf(TorrentStatus s) => offset > 0 ? s.aheadBytes : s.startReady;
    int receivedOf(TorrentStatus s) =>
        offset > 0 ? s.aheadReceived : s.startReceived;
    bool complete(TorrentStatus s) => s.progress >= .999;
    String? stallOf(TorrentStatus s, DateTime now) => tracker.feed(s, now);

    // 2. The live measurement: median rate, live seeders. 4.7.5 W: a
    // fast swarm passes after [probeMin]; a slow verdict only after the
    // warm-up and judging window, and not while it still improves.
    final probeAt = _now();
    _meter.add(_bytesOf(st), probeAt);
    final judge = SpeedJudge(
      need: bitrate,
      warmup: pf.warmup,
      judgeWindow: pf.judgeWindow,
      fastPassAfter: pf.probeMin,
      noPeerTimeout: pf.noPeerTimeout,
      maxJudge: pf.maxJudge,
      passRatio: pf.safety,
    );
    var sv = judge.feed(_bytesOf(st), st.peers, probeAt);
    while (true) {
      await Future<void>.delayed(pollEvery);
      checkStopped();
      st = await poll();
      checkStopped();
      final now = _now();
      _meter.add(_bytesOf(st), now);
      if (complete(st)) break;
      sv = judge.feed(_bytesOf(st), st.peers, now);
      if (sv.outcome == SpeedOutcome.noPeers) {
        final m = tx('No peers found in {0} s.', [pf.noPeerTimeout.inSeconds]);
        _emit(TorrentProgress(TorrentPhase.stalled, st, message: m));
        throw TorrentStallException(m);
      }
      final m = stallOf(st, now);
      if (m != null) {
        _emit(TorrentProgress(TorrentPhase.stalled, st, message: m));
        throw TorrentStallException(m);
      }
      if (!sv.waiting) break;
      // 4.7.6: a fast swarm that already has the start in need not wait
      // for the verdict (a second of samples is enough to plan on).
      final r0 = math.max(sv.rate, _meter.median);
      if (now.difference(probeAt) >= const Duration(seconds: 1) &&
          r0 >= bitrate * pf.safety &&
          haveOf(st) >=
              planPrebuffer(
                      fileSize: f.size,
                      duration: dur,
                      remaining: dur - startAt,
                      rate: r0,
                      minBuffer: pf.minBuffer,
                      safety: pf.safety)
                  .requiredBytes) {
        break;
      }
      // Played anyway (the best of the slow ones): no warm-up to wait
      // for, a few seconds give the plan its rate.
      if (acceptSlow && now.difference(probeAt) >= pf.probeMin * 2) break;
      // A lighter source can play meanwhile: this one keeps downloading
      // as the upgrade target (never given up early), so the fast start
      // need not wait for the verdict.
      final fs = pf.fastStartAfter;
      if (fs != null &&
          sv.rate > 0 &&
          now.difference(probeAt) >= pf.probeMin * 2 &&
          planPrebuffer(
                      fileSize: f.size,
                      duration: dur,
                      remaining: dur - startAt,
                      rate: sv.rate,
                      minBuffer: pf.minBuffer,
                      safety: pf.safety)
                  .etaSeconds(haveOf(st)) >
              fs.inSeconds) {
        break;
      }
      _emit(TorrentProgress(TorrentPhase.checking, st,
          have: haveOf(st),
          received: receivedOf(st),
          rate: sv.rate,
          warmup: sv.stage,
          waited: now.difference(probeAt)));
    }
    final now = _now();
    final clearlySlow = !complete(st) && sv.outcome == SpeedOutcome.slow;
    final rate = complete(st)
        ? double.maxFinite
        : (sv.rate > 0 ? sv.rate : _meter.median);
    final h = health = TorrentHealth(
      peers: st.peers,
      seeds: st.seeds,
      bytesPerSecond: rate,
      neededBytesPerSecond: bitrate,
      at: now,
      ratioNeeded: clearlySlow ? 1.0 : WarmupRules.clearlySlowRatio,
    );
    if (clearlySlow && !acceptSlow) {
      final noSeed = pf.requireSeeders && st.seeds == 0 && rate < bitrate;
      if (rate <= 0 || noSeed) {
        _emit(TorrentProgress(TorrentPhase.stalled, st,
            message: rate <= 0 ? 'No data.' : 'No seeders.', health: h));
        throw TorrentUnhealthyException(h);
      }
    }

    // 3. The plan.
    final remaining = dur - startAt;
    PrebufferPlan planFor(double r) => planPrebuffer(
        fileSize: f.size,
        duration: dur,
        remaining: remaining,
        rate: r,
        minBuffer: pf.minBuffer,
        safety: pf.safety);
    var p = plan = planFor(rate);
    Future<void> aim(PrebufferPlan p) async {
      final want = p.requiredBytes;
      if (offset > 0) {
        await engine.focus(id, offset, want);
      } else {
        await engine.select(id,
            fileIdx: f.index, startBytes: want, bitrateKbps: kbps);
      }
    }

    var have = haveOf(st);
    final eta = p.etaSeconds(have);
    final fast = pf.fastStartAfter;
    if (!complete(st) && !acceptSlow) {
      if (fast != null && eta > fast.inSeconds) {
        // Keep it downloading towards the plan: the upgrade target.
        await aim(p);
        _emit(TorrentProgress(TorrentPhase.buffering, st,
            health: h,
            plan: p,
            have: have,
            received: receivedOf(st),
            rate: rate));
        _watch(tracker);
        throw TorrentSlowStartException(p, h, have);
      }
      // 4.7.5 W: only a clearly slow, no longer improving swarm is
      // skipped; one close to the bitrate buffers (at most maxWait).
      if (clearlySlow && eta > pf.maxWait.inSeconds) {
        _emit(TorrentProgress(TorrentPhase.stalled, st,
            message: 'Too slow.', health: h, plan: p, have: have, rate: rate));
        throw TorrentUnhealthyException(h);
      }
    }
    await aim(p);

    // 4. Buffer to the plan, re-planning as the rate moves.
    final waitAt = _now();
    var plannedAt = waitAt;
    while (true) {
      checkStopped();
      have = haveOf(st);
      final now = _now();
      if (complete(st) ||
          have >= p.requiredBytes ||
          ((acceptSlow || !clearlySlow) &&
              now.difference(waitAt) > pf.maxWait)) {
        _emit(TorrentProgress(TorrentPhase.ready, st,
            health: h, plan: p, have: have, rate: _meter.median));
        _watch(tracker);
        return engine.streamUrl(st);
      }
      if (now.difference(plannedAt) >= const Duration(seconds: 3) &&
          _meter.median > 0) {
        plannedAt = now;
        final np = planFor(_meter.median);
        final change =
            (np.requiredBytes - p.requiredBytes).abs() / p.requiredBytes;
        if (change > .1) {
          p = plan = np;
          await aim(p);
          checkStopped();
          continue;
        }
      }
      final m = stallOf(st, now);
      if (m != null) {
        _emit(TorrentProgress(TorrentPhase.stalled, st, message: m));
        throw TorrentStallException(m);
      }
      _emit(TorrentProgress(TorrentPhase.buffering, st,
          health: h,
          plan: p,
          have: have,
          received: receivedOf(st),
          rate: _meter.median));
      await Future<void>.delayed(pollEvery);
      checkStopped();
      st = await poll();
      _meter.add(_bytesOf(st), _now());
    }
  }

  /// 4.7.5: the slow-start torrent became the upgrade target: its URL
  /// (already selected, downloading).
  String get streamUrlNow {
    final st = last.status;
    if (st == null) throw StateError('not started');
    return engine.streamUrl(st);
  }

  /// Keeps the stats coming while the player runs (the overlay).
  /// Emits [TorrentPhase.stalled] (once) when the swarm dies mid-play;
  /// the player's buffering watchdog decides what to do. 4.7.5: measures
  /// the buffer ahead of the play position against the median rate and
  /// flags [TorrentProgress.lowBuffer] when it will run out.
  void _watch(TorrentStallTracker tracker) {
    _timer?.cancel();
    _timer = Timer.periodic(pollEvery * 2, (_) async {
      final id = _id;
      if (_stopped || id == null) return;
      try {
        final pos = playPosition?.call();
        final dur = _runtime;
        final size = _fileSize > 0 ? _fileSize : (last.status?.fileSize ?? 0);
        final at =
            pos != null && dur != null ? _offsetOf(pos, dur, size) : null;
        final st = await engine.status(id, at: at);
        if (_stopped) return;
        final now = _now();
        _meter.add(_bytesOf(st), now);
        final m = tracker.feed(st, now);
        _emit(TorrentProgress(
            m == null ? TorrentPhase.ready : TorrentPhase.stalled, st,
            message: m,
            health: health,
            plan: plan,
            have: st.aheadBytes,
            rate: _meter.recentMedian(5),
            lowBuffer: at != null &&
                dur != null &&
                pos != null &&
                predictsStall(
                    aheadBytes: st.aheadBytes,
                    fileSize: st.fileSize > 0 ? st.fileSize : size,
                    duration: dur,
                    position: pos,
                    rate: _meter.recentMedian(5),
                    complete: st.progress >= .999)));
      } catch (_) {}
    });
  }

  /// The selected file (4.7.5), -1 on the legacy path.
  int get fileIdx => _fileIdx;

  /// The stall tracker of the running start (the upgrade monitor).
  TorrentStallTracker? get tracker => _tracker;

  /// Stops downloading and cleans up. Safe to call more than once.
  /// [keep]: keep the data this time (the resume cache), else [keepData].
  Future<void> stop({bool? keep}) async {
    if (_stopped) return;
    _stopped = true;
    _timer?.cancel();
    _emit(TorrentProgress(TorrentPhase.stopped, last.status));
    unawaited(_progress.close());
    final id = _id;
    if (id != null) await engine.remove(id, keepData: keep ?? keepData);
  }
}

/// True when the buffer ahead of [position] will run out before the end
/// at [rate] (bytes/s) and less than [horizon] of it is left.
bool predictsStall({
  required int aheadBytes,
  required int fileSize,
  required Duration duration,
  required Duration position,
  required double rate,
  bool complete = false,
  Duration horizon = const Duration(seconds: 60),
}) {
  if (complete || fileSize <= 0 || duration <= Duration.zero) return false;
  final bitrate = fileSize / (duration.inMilliseconds / 1000);
  if (rate >= bitrate) return false;
  final ahead = aheadBytes / bitrate;
  final remaining = (duration - position).inMilliseconds / 1000;
  if (ahead >= remaining) return false;
  // Wall seconds until the buffer is gone.
  final runsOut = ahead / (1 - rate / bitrate);
  return runsOut < remaining && ahead < horizon.inSeconds;
}
