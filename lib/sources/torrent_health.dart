/// AZonne 4.7.0 item T: torrent reliability.
///
/// A torrent is never dropped on a fixed timer while the engine reports
/// life (peers or new bytes); it is given up only on a real stall: no
/// peers and no new bytes for [TorrentStallTracker.window] (4.7.5 W: 60 s,
/// [WarmupRules.noPeerTimeout]). Before Play a pre-flight check measures
/// the swarm's real speed against the file's bitrate (4.7.5 W: fast ones
/// pass after 5 s, a verdict of "too slow" only after a warm-up and a
/// judging window, see [SpeedJudge]); a slow one is skipped, so
/// the next candidate is checked (app language first, lower qualities in
/// that language, then English); when none passes, the best one plays
/// anyway with a "slow source" notice.
library;

import 'dart:math' as math;

import '../l10n/tx.dart';
import '../torrent/torrent_engine.dart';
import '../torrent/warmup.dart';

/// Gives up only on a real stall.
class TorrentStallTracker {
  TorrentStallTracker({
    this.window = WarmupRules.noPeerTimeout,
    this.noDataWindow = const Duration(seconds: 90),
  });

  /// No peers and no new bytes for this long: stalled.
  final Duration window;

  /// Peers connected but not one new byte for this long (all choked):
  /// stalled too.
  final Duration noDataWindow;

  DateTime? _aliveAt;
  DateTime? _bytesAt;
  int _bytes = -1;

  /// Why the torrent stalled, or null while it is alive.
  String? feed(TorrentStatus st, DateTime now) {
    // Fully on disk (the resume cache): nothing left to stall on.
    if (st.hasInfo && st.progress >= .999) return null;
    final bytes = math.max(st.downloaded, st.startReady);
    if (bytes > _bytes) {
      _bytes = bytes;
      _bytesAt = now;
      _aliveAt = now;
    }
    if (st.peers > 0) _aliveAt = now;
    _aliveAt ??= now;
    _bytesAt ??= now;
    if (now.difference(_aliveAt!) > window) {
      return st.hasInfo
          ? tx('No peers to download from.')
          : tx("No peers sent the torrent's details.");
    }
    if (now.difference(_bytesAt!) > noDataWindow) {
      return tx('Peers sent no data for {0} s.', [noDataWindow.inSeconds]);
    }
    return null;
  }

  bool get started => _bytes >= 0;
}

/// The pre-flight result for one torrent.
class TorrentHealth {
  const TorrentHealth({
    required this.peers,
    required this.seeds,
    required this.bytesPerSecond,
    required this.neededBytesPerSecond,
    required this.at,
    this.ratioNeeded = 1.3,
  });

  final int peers;
  final int seeds;

  /// Measured swarm speed.
  final double bytesPerSecond;

  /// The file's bitrate (bytes/s).
  final double neededBytesPerSecond;
  final double ratioNeeded;
  final DateTime at;

  double get ratio => neededBytesPerSecond <= 0
      ? double.infinity
      : bytesPerSecond / neededBytesPerSecond;
  bool get healthy => ratio >= ratioNeeded;

  /// "4.2 MB/s"
  String get speedLabel {
    final mb = bytesPerSecond / (1024 * 1024);
    return '${mb >= 10 ? mb.round() : mb.toStringAsFixed(1)} MB/s';
  }
}

/// Thrown by the session when the pre-flight check failed.
class TorrentUnhealthyException implements Exception {
  TorrentUnhealthyException(this.health);
  final TorrentHealth health;
  @override
  String toString() =>
      'Too slow: ${health.speedLabel} for a ${(health.neededBytesPerSecond / 1048576).toStringAsFixed(1)} MB/s file';
}

/// The bitrate a torrent needs, kbit/s: its real file size over the
/// runtime (kept within 1/4-4x of [fallbackKbps], the size/resolution
/// estimate), else [fallbackKbps].
int requiredKbps(
    {int fileSize = 0, Duration? runtime, required int fallbackKbps}) {
  final secs = runtime?.inSeconds ?? 0;
  if (fileSize > 0 && secs > 0) {
    final k = (fileSize * 8 / secs / 1000).round();
    if (fallbackKbps <= 0) return k;
    return k.clamp(fallbackKbps ~/ 4, fallbackKbps * 4);
  }
  return fallbackKbps;
}

/// The pre-flight measurement on the legacy path (an engine without the
/// 4.7.5 hold), fed with engine samples. 4.7.5 W: passes early when fast
/// ([minWindow]), but says "too slow" only after the warm-up and judging
/// window of [SpeedJudge], while not still improving.
class TorrentHealthProbe {
  TorrentHealthProbe({
    required this.fallbackKbps,
    this.runtime,
    this.minWindow = WarmupRules.fastPassAfter,
    this.maxWindow = WarmupRules.maxJudge,
    this.warmup = WarmupRules.warmup,
    this.judgeWindow = WarmupRules.judgeWindow,
    this.noPeerTimeout = WarmupRules.noPeerTimeout,
    this.ratioNeeded = 1.3,
  });

  /// The estimated bitrate before the real file size is known.
  final int fallbackKbps;
  final Duration? runtime;

  /// The earliest a fast torrent passes.
  final Duration minWindow;

  /// Still rising at this point: decided anyway.
  final Duration maxWindow;
  final Duration warmup;
  final Duration judgeWindow;
  final Duration noPeerTimeout;
  final double ratioNeeded;

  SpeedJudge? _judge;

  /// While waiting: finding peers or gaining speed (the buffering screen).
  WarmupStage? stage;

  /// The verdict was "no peer at all for [noPeerTimeout]" (dead).
  bool noPeers = false;

  /// Seconds measured so far.
  double elapsed(DateTime now) =>
      (_judge?.elapsed(now).inMilliseconds ?? 0) / 1000;

  double neededBytesPerSecond(TorrentStatus st) =>
      requiredKbps(
          fileSize: st.fileSize, runtime: runtime, fallbackKbps: fallbackKbps) *
      1000 /
      8;

  /// The verdict once known (null: still measuring). Measuring starts
  /// once the torrent's details are in.
  TorrentHealth? feed(TorrentStatus st, DateTime now) {
    if (!st.hasInfo) {
      stage = WarmupStage.findingPeers;
      return null;
    }
    final need = neededBytesPerSecond(st);
    TorrentHealth result(double rate) => TorrentHealth(
          peers: st.peers,
          seeds: st.seeds,
          bytesPerSecond: rate,
          neededBytesPerSecond: need,
          at: now,
          ratioNeeded: ratioNeeded,
        );
    // Already on disk: as fast as it gets.
    if (st.progress >= .999) return result(double.maxFinite);
    final j = _judge ??= SpeedJudge(
      need: need,
      warmup: warmup,
      judgeWindow: judgeWindow,
      fastPassAfter: minWindow,
      noPeerTimeout: noPeerTimeout,
      maxJudge: maxWindow,
      passRatio: ratioNeeded,
      // No prebuffer formula on this path: below the pass rate is slow.
      clearlySlowRatio: ratioNeeded,
    );
    final v = j.feed(st.downloaded, st.peers, now, speed: st.downSpeed);
    stage = v.stage;
    noPeers = v.outcome == SpeedOutcome.noPeers;
    return switch (v.outcome) {
      SpeedOutcome.waiting => null,
      SpeedOutcome.pass => result(v.rate),
      SpeedOutcome.slow => result(v.rate),
      SpeedOutcome.noPeers => result(0),
    };
  }
}

/// Pre-flight results this session, for the sources list's badge.
class TorrentHealthBook {
  TorrentHealthBook._();
  static final TorrentHealthBook instance = TorrentHealthBook._();

  final Map<String, TorrentHealth> _byId = <String, TorrentHealth>{};

  /// Results older than this are not shown.
  static const keepFor = Duration(minutes: 30);

  void put(String candidateId, TorrentHealth h) {
    _byId[candidateId] = h;
    if (_byId.length > 200) _byId.remove(_byId.keys.first);
  }

  TorrentHealth? of(String candidateId, {DateTime? now}) {
    final h = _byId[candidateId];
    if (h == null) return null;
    if ((now ?? DateTime.now()).difference(h.at) > keepFor) return null;
    return h;
  }

  void clear() => _byId.clear();
}
