/// AZonne 4.7.5 item W: the warm-up grace before a torrent is
/// judged too slow (Winston's feedback on 4.7.1: sources were skipped
/// after a few seconds, while real swarms need half a minute or more to
/// find peers and ramp up).
///
/// A torrent may *pass* early (fast from the start), but it is only
/// *failed* as too slow after
///
///   1. a warm-up of [WarmupRules.warmup] after its metadata arrived, and
///   2. a judging window of [WarmupRules.judgeWindow] after that,
///
/// and only when the window's median rate is clearly below the bitrate
/// ([WarmupRules.clearlySlowRatio]) and no longer improving (rate or peer
/// count still rising keeps it waiting, up to [WarmupRules.maxJudge]).
/// No peer at all for [WarmupRules.noPeerTimeout] (DHT and trackers had
/// that long) fails it as dead.
library;

import 'dart:math' as math;

/// The thresholds, in one place (documented, tested).
abstract final class WarmupRules {
  /// No "too slow" verdict before this long after the metadata.
  static const warmup = Duration(seconds: 35);

  /// The rate is judged on the median over this window after [warmup].
  static const judgeWindow = Duration(seconds: 25);

  /// The earliest a fast torrent may pass (it does not have to wait).
  static const fastPassAfter = Duration(seconds: 5);

  /// Not one peer for this long (DHT, trackers, PEX all asked): dead.
  static const noPeerTimeout = Duration(seconds: 60);

  /// Still rising at this point: decided on the median anyway.
  static const maxJudge = Duration(seconds: 120);

  /// "Clearly below": the window median under this share of the bitrate.
  /// Between this and the bitrate the prebuffer formula copes.
  static const clearlySlowRatio = 0.75;

  /// The second half of the window this much faster than the first:
  /// still improving.
  static const risingRatio = 1.15;

  /// The peer count grew by at least this many (and 20 %) over the
  /// window: still improving.
  static const peersRisingBy = 2;

  /// The rate that passes at once (the 4.7.0 1.3x rule).
  static const passRatio = 1.3;
}

/// What the buffering screen says while a torrent warms up.
enum WarmupStage {
  /// No peer yet: "Finding peers…".
  findingPeers,

  /// Peers, but not judged yet: "Gaining speed…".
  gainingSpeed,
}

enum SpeedOutcome { waiting, pass, slow, noPeers }

class SpeedVerdict {
  const SpeedVerdict(this.outcome, {this.rate = 0, this.stage, this.why = ''});
  final SpeedOutcome outcome;

  /// The median rate it was judged on, bytes/s.
  final double rate;

  /// While waiting.
  final WarmupStage? stage;
  final String why;

  bool get waiting => outcome == SpeedOutcome.waiting;
  @override
  String toString() => '$outcome${stage == null ? '' : ' ($stage)'} '
      '${(rate / 1048576).toStringAsFixed(2)} MB/s $why';
}

/// Feeds cumulative byte counters and peer counts; says when (and how) a
/// torrent's speed may be judged against [need] bytes/s.
class SpeedJudge {
  SpeedJudge({
    required this.need,
    this.warmup = WarmupRules.warmup,
    this.judgeWindow = WarmupRules.judgeWindow,
    this.fastPassAfter = WarmupRules.fastPassAfter,
    this.noPeerTimeout = WarmupRules.noPeerTimeout,
    this.maxJudge = WarmupRules.maxJudge,
    this.passRatio = WarmupRules.passRatio,
    this.clearlySlowRatio = WarmupRules.clearlySlowRatio,
  });

  /// The file's bitrate, bytes/s.
  final double need;
  final Duration warmup;
  final Duration judgeWindow;
  final Duration fastPassAfter;
  final Duration noPeerTimeout;
  final Duration maxJudge;
  final double passRatio;
  final double clearlySlowRatio;

  final List<({DateTime at, int bytes, int peers, double speed})> _s =
      <({DateTime at, int bytes, int peers, double speed})>[];
  DateTime? _peerAt;
  int _firstBytes = -1;

  DateTime? get startedAt => _s.isEmpty ? null : _s.first.at;
  Duration elapsed(DateTime now) =>
      _s.isEmpty ? Duration.zero : now.difference(_s.first.at);

  /// The median of the interval rates within the last [window].
  double windowMedian(DateTime now, Duration window) =>
      _median(_ratesSince(now.subtract(window)));

  List<double> _ratesSince(DateTime from) {
    final out = <double>[];
    for (var i = 1; i < _s.length; i++) {
      if (_s[i].at.isBefore(from)) continue;
      final dt = _s[i].at.difference(_s[i - 1].at).inMilliseconds / 1000;
      if (dt <= 0) continue;
      out.add(_rateAt(i, dt));
    }
    return out;
  }

  static double _median(List<double> r) {
    if (r.isEmpty) return 0;
    final s = List<double>.of(r)..sort();
    final m = s.length ~/ 2;
    return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
  }

  /// Sample [i]'s rate: the bytes that came since the last sample, or
  /// the engine's own reported speed when higher (it lags the counter).
  double _rateAt(int i, double dt) =>
      math.max(math.max(0, _s[i].bytes - _s[i - 1].bytes) / dt, _s[i].speed);

  /// Rate or peers still rising over the last window.
  bool improving(DateTime now) {
    final from = now.subtract(judgeWindow);
    final mid = now.subtract(judgeWindow ~/ 2);
    final early = <double>[], late = <double>[];
    for (var i = 1; i < _s.length; i++) {
      if (_s[i].at.isBefore(from)) continue;
      final dt = _s[i].at.difference(_s[i - 1].at).inMilliseconds / 1000;
      if (dt <= 0) continue;
      (_s[i].at.isBefore(mid) ? early : late).add(_rateAt(i, dt));
    }
    final e = _median(early), l = _median(late);
    if (l > 0 && l >= WarmupRules.risingRatio * e) return true;
    final inWindow = _s.where((x) => !x.at.isBefore(from)).toList();
    if (inWindow.length >= 2) {
      final p0 = inWindow.first.peers, p1 = inWindow.last.peers;
      if (p1 - p0 >= WarmupRules.peersRisingBy && p1 >= p0 * 1.2) return true;
    }
    return false;
  }

  /// One sample: cumulative useful [bytes] and connected [peers] at [now]
  /// (and the engine's reported [speed], bytes/s, when it is trusted).
  SpeedVerdict feed(int bytes, int peers, DateTime now, {double speed = 0}) {
    _s.add((at: now, bytes: bytes, peers: peers, speed: speed));
    if (_firstBytes < 0) _firstBytes = bytes;
    _peerAt ??= now;
    if (peers > 0 ||
        speed > 0 ||
        bytes > _s[math.max(0, _s.length - 2)].bytes) {
      _peerAt = now;
    }
    // Keep a little more than the longest look-back.
    final keepFrom = now.subtract(maxJudge);
    while (_s.length > 2 &&
        _s.first.at.isBefore(keepFrom) &&
        _s[1].at.isBefore(keepFrom)) {
      // Keep the first sample: elapsed counts from the metadata.
      _s.removeAt(1);
    }
    final t = elapsed(now);
    // Data flowing (a web seed counts no peers) means speed, not peers.
    final stage = peers > 0 || bytes > _s.first.bytes || speed > 0
        ? WarmupStage.gainingSpeed
        : WarmupStage.findingPeers;
    if (now.difference(_peerAt!) >= noPeerTimeout) {
      return SpeedVerdict(SpeedOutcome.noPeers,
          why: 'no peer for ${noPeerTimeout.inSeconds} s');
    }
    // Fast from the start: no need to wait (judged on what came so far).
    final soFar = windowMedian(now, judgeWindow);
    if (t >= fastPassAfter && _s.length >= 3 && soFar >= passRatio * need) {
      return SpeedVerdict(SpeedOutcome.pass, rate: soFar, why: 'fast');
    }
    if (t < warmup + judgeWindow) {
      return SpeedVerdict(SpeedOutcome.waiting, rate: soFar, stage: stage);
    }
    final m = soFar;
    if (m >= clearlySlowRatio * need) {
      return SpeedVerdict(SpeedOutcome.pass, rate: m, why: 'enough');
    }
    if (t < maxJudge && improving(now)) {
      return SpeedVerdict(SpeedOutcome.waiting,
          rate: m, stage: WarmupStage.gainingSpeed, why: 'still rising');
    }
    return SpeedVerdict(SpeedOutcome.slow, rate: m, why: 'clearly slow');
  }
}
