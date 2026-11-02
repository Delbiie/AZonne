// 4.7.5 W (Winston's feedback on 4.7.1): torrents were declared "too
// slow" after a few seconds. Now: a warm-up, a judging window on the
// median, patience while the swarm still improves, 60 s for a first peer;
// lenient rebuffer counting during playback. A slow ramp-up is NOT
// skipped.
import 'package:flixquest/sources/bitrate.dart';
import 'package:flixquest/sources/torrent_health.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/torrent_session.dart';
import 'package:flixquest/torrent/warmup.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sim_engine.dart';

const mb = 1024 * 1024;
final t0 = DateTime(2026, 10, 25, 6);

/// Feeds [judge] once a second with [rate](t) and [peers](t) until a
/// verdict or [max] s; returns it and when.
(SpeedVerdict, int) drive(
    SpeedJudge judge, double Function(int t) rate, int Function(int t) peers,
    {int max = 300}) {
  var bytes = 0.0;
  for (var t = 0; t <= max; t++) {
    if (t > 0) bytes += rate(t);
    final v = judge.feed(bytes.round(), peers(t), t0.add(Duration(seconds: t)));
    if (!v.waiting) return (v, t);
  }
  throw StateError('no verdict in $max s');
}

void main() {
  group('WarmupRules: the documented thresholds', () {
    test('values and their relations', () {
      expect(WarmupRules.warmup.inSeconds, inInclusiveRange(30, 45));
      expect(WarmupRules.judgeWindow.inSeconds, inInclusiveRange(20, 30));
      expect(WarmupRules.noPeerTimeout, const Duration(seconds: 60));
      expect(WarmupRules.fastPassAfter, lessThan(WarmupRules.warmup));
      expect(WarmupRules.maxJudge,
          greaterThan(WarmupRules.warmup + WarmupRules.judgeWindow));
      expect(WarmupRules.clearlySlowRatio, lessThan(1));
      expect(WarmupRules.passRatio, greaterThan(1));
      expect(WarmupRules.risingRatio, greaterThan(1));
      // The stall detectors use the same 60 s.
      expect(TorrentStallTracker().window, WarmupRules.noPeerTimeout);
    });
  });

  group('SpeedJudge', () {
    const need = 1.0 * mb;

    test('slow ramp-up: 0 peers for 20 s, then rising: no skip, it passes', () {
      final (v, at) = drive(
          SpeedJudge(need: need),
          (t) => t <= 20 ? 0 : ((t - 20) * .08 * mb).clamp(0, 2.5 * mb),
          (t) => t <= 20 ? 0 : (t - 20).clamp(0, 25));
      expect(v.outcome, SpeedOutcome.pass, reason: '$v');
      expect(at, greaterThan(20));
    });

    test('the stages while waiting: finding peers, then gaining speed', () {
      final j = SpeedJudge(need: need);
      expect(j.feed(0, 0, t0).stage, WarmupStage.findingPeers);
      expect(j.feed(0, 0, t0.add(const Duration(seconds: 20))).stage,
          WarmupStage.findingPeers);
      final v = j.feed(mb, 4, t0.add(const Duration(seconds: 21)));
      expect(v.waiting, isTrue);
      expect(v.stage, WarmupStage.gainingSpeed);
    });

    test('data from a web seed (0 peers) is gaining speed, not finding peers',
        () {
      final j = SpeedJudge(need: need);
      expect(j.feed(0, 0, t0).stage, WarmupStage.findingPeers);
      final v = j.feed(mb ~/ 4, 0, t0.add(const Duration(seconds: 3)));
      expect(v.waiting, isTrue);
      expect(v.stage, WarmupStage.gainingSpeed);
    });

    test('a fast swarm passes after 5 s (no waiting for it)', () {
      final (v, at) = drive(SpeedJudge(need: need), (_) => 3.0 * mb, (_) => 30);
      expect(v.outcome, SpeedOutcome.pass);
      expect(at, 5);
    });

    test('clearly slow and flat: "too slow" at 60 s, never before', () {
      final j = SpeedJudge(need: need);
      final (v, at) = drive(j, (_) => .3 * mb, (_) => 8);
      expect(v.outcome, SpeedOutcome.slow);
      expect(
          at, WarmupRules.warmup.inSeconds + WarmupRules.judgeWindow.inSeconds);
      expect(v.rate, closeTo(.3 * mb, 1));
    });

    test('close to the bitrate (0.9x): plays (the prebuffer copes)', () {
      final (v, at) = drive(SpeedJudge(need: need), (_) => .9 * mb, (_) => 8);
      expect(v.outcome, SpeedOutcome.pass);
      expect(v.why, 'enough');
      expect(at, 60);
    });

    test('slow but still rising: keeps waiting past 60 s (up to 120 s)', () {
      final (v, at) = drive(SpeedJudge(need: need),
          (t) => (.05 * mb + t * .006 * mb).clamp(0, .6 * mb), (_) => 10);
      expect(at, greaterThan(60));
      expect(at, lessThanOrEqualTo(WarmupRules.maxJudge.inSeconds));
      expect(v.outcome, SpeedOutcome.slow);
    });

    test('peers still joining keeps it waiting', () {
      final (_, at) =
          drive(SpeedJudge(need: need), (_) => .3 * mb, (t) => 2 + t ~/ 4);
      expect(at, greaterThan(60));
    });

    test('no peer at all: dead after 60 s, not before', () {
      final (v, at) = drive(SpeedJudge(need: need), (_) => 0, (_) => 0);
      expect(v.outcome, SpeedOutcome.noPeers);
      expect(at, 60);
    });

    test('a short dip in the window does not fail a good swarm', () {
      final (v, _) = drive(SpeedJudge(need: need),
          (t) => t > 40 && t < 48 ? .1 * mb : 1.2 * mb, (_) => 10);
      expect(v.outcome, SpeedOutcome.pass);
    });
  });

  group('TorrentSession: slow ramp-up through the engine', () {
    // A 1200 MB, 20 min film: 1 MB/s bitrate.
    const film = Duration(minutes: 20);
    final films = <(String, int)>[('Sintel.2010.1080p.mkv', 1200 * mb)];

    Future<TorrentSession> sessionFor(SimEngine sim) async => TorrentSession(
          await sim.engine(),
          const TorrentRequest(infoHash: 'h1', fileIdx: 0),
          pollEvery: const Duration(milliseconds: 1),
          clock: sim.now,
        );

    test('0 peers for 20 s, then a rising rate: plays, no skip', () async {
      final sim = SimEngine(files: films, rate: 0, peers: 0);
      sim.rateAt = (t) {
        sim.peers = t <= 20 ? 0 : (t - 20).round().clamp(0, 25);
        return t <= 20 ? 0 : ((t - 20) * .1 * mb).clamp(0, 3.0 * mb);
      };
      final s = await sessionFor(sim);
      final seen = <TorrentProgress>[];
      final sub = s.progress.listen(seen.add);
      final url =
          await s.start(preflight: const TorrentPreflight(runtime: film));
      expect(url, contains('/tok/stream/'));
      await Future<void>.delayed(Duration.zero);
      expect(seen.where((p) => p.phase == TorrentPhase.stalled), isEmpty);
      final stages = seen.map((p) => p.warmup).whereType<WarmupStage>().toSet();
      expect(stages, contains(WarmupStage.findingPeers));
      expect(stages, contains(WarmupStage.gainingSpeed));
      await sub.cancel();
      await s.stop();
    });

    test('clearly slow, flat: skipped only after the warm-up and window',
        () async {
      final sim = SimEngine(files: films, rate: .2 * mb, seeds: 0);
      final s = await sessionFor(sim);
      await expectLater(
          s.start(preflight: const TorrentPreflight(runtime: film)),
          throwsA(isA<TorrentUnhealthyException>()));
      expect(sim.t, greaterThanOrEqualTo(60));
      await s.stop();
    });

    test('no peer for 60 s: a stall ("No peers found"), not earlier', () async {
      final sim = SimEngine(files: films, rate: 0, peers: 0);
      final s = await sessionFor(sim);
      await expectLater(
          s.start(preflight: const TorrentPreflight(runtime: film)),
          throwsA(isA<TorrentStallException>()));
      expect(sim.t, greaterThanOrEqualTo(60));
      await s.stop();
    });
  });

  group('RebufferMonitor.torrent: lenient during playback', () {
    test('short dips never count; 3 real stalls do not switch, 4 do', () {
      var now = t0;
      final m = RebufferMonitor.torrent(clock: () => now);
      bool stall(int secs) {
        m.bufferingStart();
        now = now.add(Duration(seconds: secs));
        final r = m.bufferingEnd();
        now = now.add(const Duration(seconds: 20));
        return r;
      }

      for (var i = 0; i < 10; i++) {
        expect(stall(3), isFalse, reason: 'a 3 s dip');
      }
      expect(stall(5), isFalse);
      expect(stall(5), isFalse);
      expect(stall(5), isFalse);
      expect(stall(5), isTrue);
      // The default (http sources) is stricter.
      final d = RebufferMonitor(clock: () => now);
      d.bufferingStart();
      now = now.add(const Duration(seconds: 2));
      expect(d.bufferingEnd(), isFalse);
      expect(d.count, 1);
    });
  });
}
