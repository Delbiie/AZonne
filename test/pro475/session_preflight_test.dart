import 'package:flixquest/sources/torrent_health.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/torrent_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'sim_engine.dart';

const mb = 1024 * 1024;

Future<TorrentSession> sessionFor(SimEngine sim,
        {int? fileIdx, String? fileName}) async =>
    TorrentSession(
      await sim.engine(),
      TorrentRequest(infoHash: 'h1', fileIdx: fileIdx, fileName: fileName),
      pollEvery: const Duration(milliseconds: 1),
      clock: sim.now,
    );

void main() {
  // A 1200 MB, 20 min film: 1 MB/s bitrate.
  const film = Duration(minutes: 20);
  final films = <(String, int)>[
    ('Sintel/Sample/sintel-sample.mkv', 30 * mb),
    ('Sintel/Sintel.2010.1080p.mkv', 1200 * mb),
  ];

  test('held: the file list is vetted before any payload; a bad hint is fixed',
      () async {
    final sim = SimEngine(files: films, rate: 3.0 * mb);
    final s = await sessionFor(sim, fileIdx: 0);
    final url = await s.start(
        preflight: const TorrentPreflight(runtime: film, height: 1080));
    expect(url, 'http://127.0.0.1:1/tok/stream/h1');
    expect(sim.payloadBeforeSelect, isFalse);
    expect(sim.selects.first['fileIdx'], 1);
    expect(s.fileVerdict!.hintRejected, isTrue);
    // Fast swarm (3 x the bitrate): only the minimum buffer, halved by
    // 4.7.6 at 3 x (6 s, at least 4 MB).
    expect(s.plan!.requiredSeconds, closeTo(6, .5));
    await s.stop();
  });

  test('nothing valid: rejected and removed, no select at all', () async {
    final sim = SimEngine(files: <(String, int)>[
      ('Movie.rar', 4000 * mb),
      ('Movie.r00', 4000 * mb),
      ('Setup.exe', 2 * mb),
    ]);
    final s = await sessionFor(sim);
    await expectLater(s.start(preflight: const TorrentPreflight(runtime: film)),
        throwsA(isA<TorrentRejectedException>()));
    expect(sim.selects, isEmpty);
    expect(sim.removed, contains('h1'));
  });

  test('a 30 MB "film" is rejected (size sanity)', () async {
    final sim =
        SimEngine(files: <(String, int)>[('Movie.2024.1080p.mkv', 30 * mb)]);
    await expectLater(
        (await sessionFor(sim)).start(
            preflight: const TorrentPreflight(
                runtime: Duration(minutes: 120), height: 1080)),
        throwsA(isA<TorrentRejectedException>()));
  });

  test('slow swarm: prebuffers the formula amount, then plays', () async {
    // 0.8 MB/s for a 1 MB/s file: 1200 × 0.2 × 1.3 = 312 s ≈ 312 MB.
    final sim = SimEngine(files: films, rate: 0.8 * mb);
    final s = await sessionFor(sim);
    final seen = <TorrentProgress>[];
    s.progress.listen(seen.add);
    await s.start(
        preflight: const TorrentPreflight(
            runtime: film, maxWait: Duration(minutes: 10)));
    expect(s.plan!.requiredSeconds, closeTo(312, 3));
    expect(sim.selects.last['startBytes'], closeTo(312 * mb, 3 * mb));
    expect(sim.bytes, greaterThanOrEqualTo(s.plan!.requiredBytes));
    final buf =
        seen.where((p) => p.phase == TorrentPhase.buffering && p.plan != null);
    expect(buf, isNotEmpty);
    expect(buf.last.fraction, inInclusiveRange(0, 1));
    expect(buf.last.etaSeconds, greaterThan(0));
    await s.stop();
  });

  test('fast start: a long wait throws SlowStart and keeps downloading',
      () async {
    final sim = SimEngine(files: films, rate: 0.5 * mb);
    final s = await sessionFor(sim);
    try {
      await s.start(
          preflight: const TorrentPreflight(
              runtime: film, fastStartAfter: Duration(seconds: 20)));
      fail('no SlowStart');
    } on TorrentSlowStartException catch (e) {
      expect(e.etaSeconds, greaterThan(20));
    }
    expect(sim.removed, isEmpty);
    expect(s.streamUrlNow, 'http://127.0.0.1:1/tok/stream/h1');
    await s.stop();
    expect(sim.removed, contains('h1'));
  });

  test('no live seeder and slower than the bitrate: skipped', () async {
    final sim = SimEngine(files: films, rate: .6 * mb, seeds: 0);
    await expectLater(
        (await sessionFor(sim))
            .start(preflight: const TorrentPreflight(runtime: film)),
        throwsA(isA<TorrentUnhealthyException>()));
    // 0 seeders but fast peers: fine.
    final ok = SimEngine(files: films, rate: 3.0 * mb, seeds: 0);
    final s = await sessionFor(ok);
    await s.start(preflight: const TorrentPreflight(runtime: film));
    await s.stop();
  });

  test('too slow for maxWait: unhealthy; accepted slow: plays after maxWait',
      () async {
    final sim = SimEngine(files: films, rate: .1 * mb);
    await expectLater(
        (await sessionFor(sim))
            .start(preflight: const TorrentPreflight(runtime: film)),
        throwsA(isA<TorrentUnhealthyException>()));
    final sim2 = SimEngine(files: films, rate: .1 * mb);
    final s = await sessionFor(sim2);
    await s.start(
        acceptSlow: true,
        preflight: const TorrentPreflight(
            runtime: film, maxWait: Duration(seconds: 30)));
    expect(sim2.t, lessThan(60));
    await s.stop();
  });

  test('season pack: the episode is picked by SxxEyy', () async {
    final sim = SimEngine(files: <(String, int)>[
      ('Show.S01/Show.S01E01.mkv', 500 * mb),
      ('Show.S01/Show.S01E02.mkv', 480 * mb),
      ('Show.S01/Show.S01E03.mkv', 900 * mb),
    ], rate: 3.0 * mb);
    final s = await sessionFor(sim);
    await s.start(
        preflight: const TorrentPreflight(
            season: 1, episode: 2, runtime: Duration(minutes: 40)));
    expect(sim.selects.first['fileIdx'], 1);
    await s.stop();
  });

  test('resume mid-film: the buffer counts from the position', () async {
    final sim = SimEngine(files: films, rate: 3.0 * mb);
    final s = await sessionFor(sim);
    await s.start(
        preflight: const TorrentPreflight(
            runtime: film, startAt: Duration(minutes: 10)));
    expect(sim.focuses, isNotEmpty);
    expect(sim.focuses.first['offset'], closeTo(596 * mb, 2 * mb));
    await s.stop();
  });

  test('an engine without hold takes the legacy path', () async {
    final sim = SimEngine(files: films, rate: 3.0 * mb, supportsHold: false);
    final s = await sessionFor(sim, fileIdx: 1);
    await s.start(preflight: const TorrentPreflight(runtime: film));
    expect(sim.selects, isEmpty);
    expect(s.fileVerdict, isNull);
    await s.stop();
  });

  test('predictsStall', () {
    const d = Duration(minutes: 100);
    const size = 6000 * mb; // 1 MB/s
    expect(
        predictsStall(
            aheadBytes: 30 * mb,
            fileSize: size,
            duration: d,
            position: const Duration(minutes: 10),
            rate: .5 * mb),
        isTrue);
    expect(
        predictsStall(
            aheadBytes: 30 * mb,
            fileSize: size,
            duration: d,
            position: const Duration(minutes: 10),
            rate: 1.2 * mb),
        isFalse);
    expect(
        predictsStall(
            aheadBytes: 300 * mb,
            fileSize: size,
            duration: d,
            position: const Duration(minutes: 10),
            rate: .5 * mb),
        isFalse);
  });
}
