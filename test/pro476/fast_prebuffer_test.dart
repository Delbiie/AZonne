// 4.7.6: "downloading at 21 MB/s for 10 s, still 0 % of the 21 MB
// needed" (Hope, 10.2 GB 1080p WEB-DL, 38 seeders).
import 'package:flixquest/sources/ui/torrent_buffering_view.dart';
import 'package:flixquest/torrent/prebuffer.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/torrent_session.dart';
import 'package:flutter_test/flutter_test.dart';

import '../pro475/sim_engine.dart';

const mb = 1024 * 1024;

void main() {
  // The screenshot: 10.2 GB, ~100 min (no runtime: films count 100 min).
  const size = 10200 * mb + 512 * 1024;
  const dur = Duration(minutes: 100);
  const rate = 19.7 * mb;

  group('planPrebuffer at many times the bitrate', () {
    test('21 MB at 12 s was right for 1.3 x; at 11 x it is 6 s', () {
      final slowish = planPrebuffer(
          fileSize: size, duration: dur, rate: 1.3 * size / dur.inSeconds);
      expect(slowish.requiredSeconds, closeTo(12, .01));
      expect(slowish.requiredBytes / mb, closeTo(20.4, .5)); // "21 MB"
      final p = planPrebuffer(fileSize: size, duration: dur, rate: rate);
      expect(p.requiredSeconds, closeTo(6, .01));
      expect(p.requiredBytes / mb, closeTo(10.2, .3));
      // Under a second of download at this rate.
      expect(p.etaSeconds(0), lessThan(1));
    });

    test('the floor shrinks monotonically and never below half / 4 MB', () {
      var last = double.infinity;
      for (var r = 1.0; r <= 20; r += .25) {
        final p = planPrebuffer(
            fileSize: size, duration: dur, rate: r * size / dur.inSeconds);
        expect(p.requiredSeconds, lessThanOrEqualTo(last + 1e-9));
        expect(p.requiredSeconds, greaterThanOrEqualTo(6 - 1e-9));
        expect(p.requiredBytes, greaterThanOrEqualTo(4 * mb));
        last = p.requiredSeconds;
      }
      // A tiny file still gets 4 MB.
      final tiny = planPrebuffer(
          fileSize: 300 * mb, duration: dur, rate: 20.0 * mb);
      expect(tiny.requiredBytes, 4 * mb);
    });

    test('shorter floor still plays without a stall at the fast rate', () {
      final p = planPrebuffer(fileSize: size, duration: dur, rate: rate);
      final sim = simulatePlayback(
          fileSize: size,
          duration: dur,
          prebuffer: p.requiredBytes,
          rateAt: (_) => rate);
      expect(sim.stalls, 0);
      expect(sim.waitSeconds, lessThan(1));
    });
  });

  group('the screenshot through the session', () {
    Future<TorrentSession> sessionFor(SimEngine sim) async => TorrentSession(
          await sim.engine(),
          const TorrentRequest(infoHash: 'h1'),
          pollEvery: const Duration(milliseconds: 1),
          clock: sim.now,
        );

    test('16 MB pieces at 19.7 MB/s: plays within seconds, progress moves',
        () async {
      final sim = SimEngine(
          files: <(String, int)>[
            ('Hope.2026.1080p.AMZN.WEB-DL.H.264.mkv', size),
          ],
          rate: rate,
          seeds: 18,
          peers: 18,
          pieceLength: 16 * mb);
      final s = await sessionFor(sim);
      final seen = <TorrentProgress>[];
      s.progress.listen(seen.add);
      await s.start(preflight: const TorrentPreflight());
      // Ready long before the 5 s fast pass and the 3 min cap.
      expect(sim.t, lessThanOrEqualTo(4));
      expect(s.plan!.requiredBytes, lessThan(12 * mb));
      // No emitted progress shows 0 % once bytes of the start arrived.
      for (final p in seen) {
        if (p.plan != null && p.received > 0) {
          expect(p.fraction, greaterThan(0));
        }
      }
      await s.stop();
    });

    test('progress and wait count partial pieces, readiness does not', () {
      final plan = planPrebuffer(fileSize: size, duration: dur, rate: rate);
      final p = TorrentProgress(TorrentPhase.buffering, null,
          plan: plan, have: 0, received: plan.requiredBytes ~/ 2, rate: rate);
      expect(p.fraction, closeTo(.5, .01));
      expect(p.shown, plan.requiredBytes ~/ 2);
      expect(waitSecondsOf(p), closeTo(plan.requiredBytes / 2 / rate, .01));
      // An older engine (no received field) still shows the whole pieces.
      final old = TorrentProgress(TorrentPhase.buffering, null,
          plan: plan, have: 3 * mb, rate: rate);
      expect(old.shown, 3 * mb);
    });

    test('engine status parses startReceived / aheadReceived / released', () {
      final st = TorrentStatus.fromJson(<String, dynamic>{
        'id': 'x',
        'startReceived': 123,
        'aheadReceived': 45,
        'released': true,
      });
      expect(st.startReceived, 123);
      expect(st.aheadReceived, 45);
      expect(st.released, isTrue);
      expect(TorrentStatus.fromJson(<String, dynamic>{'id': 'y'}).released,
          isFalse);
    });

    test('resume mid-film at the fast rate: the window counts', () async {
      final sim = SimEngine(
          files: <(String, int)>[
            ('Hope.2026.1080p.AMZN.WEB-DL.H.264.mkv', size),
          ],
          rate: rate,
          pieceLength: 16 * mb);
      final s = await sessionFor(sim);
      // The sim fills from 0: a resume near the start keeps it quick.
      await s.start(
          preflight: const TorrentPreflight(startAt: Duration(seconds: 10)));
      expect(sim.focuses, isNotEmpty);
      await s.stop();
    });
  });
}
