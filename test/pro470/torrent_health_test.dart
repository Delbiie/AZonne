// 4.7.0 item T: torrent reliability. No hard timeout (give up only on a
// real stall), the 5-10 s pre-flight health check (>= 1.3x the bitrate),
// candidate order on a slow swarm, "slow source" fallback, health badge.
import 'dart:convert';

import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/bitrate.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/smart_playback_host.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/torrent_health.dart';
import 'package:flixquest/sources/ui/source_badges.dart';
import 'package:flixquest/sources/ui/source_chooser.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/torrent_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../sources/smart_play_ui_test.dart'
    show FakeNative, FakeRuntime, FakePlayer, app, prefsNoCaps;

const mb = 1024 * 1024;
final t0 = DateTime(2026, 10, 25, 20);

TorrentStatus st({
  bool info = true,
  int peers = 5,
  int downloaded = 0,
  double speed = 0,
  int fileSize = 2000 * mb,
  double progress = .01,
  bool ready = false,
}) =>
    TorrentStatus(
      id: 'x',
      hasInfo: info,
      peers: peers,
      downloaded: downloaded,
      downSpeed: speed,
      fileSize: fileSize,
      progress: progress,
      ready: ready,
    );

var _n = 0;
SourceCandidate torrent(String title) => SourceCandidate.addon(StremioStream(
      name: 'Torrentio\n${RegExp(r'\d{3,4}p').firstMatch(title)?.group(0)}',
      title: title,
      infoHash: (++_n).toRadixString(16).padLeft(40, 'b'),
      fileIdx: 0,
      addonName: 'Torrentio',
    ))
      ..order = _n;

/// An engine whose torrents each have their own speed (bytes/s); bytes
/// grow by that much per poll; the start buffer is in after 3 polls.
class SpeedEngine {
  SpeedEngine(this.speeds, {this.peers = 12});
  final Map<String, double> speeds;
  int peers;
  final Map<String, int> polls = <String, int>{};
  final Set<String> removed = <String>{};

  Map<String, Object?> status(String id) {
    final n = polls[id] ?? 0;
    final speed = speeds[id] ?? 0;
    return <String, Object?>{
      'id': id,
      'hasInfo': n >= 1,
      'file': 'Film.mkv',
      'fileSize': n >= 1 ? 4000 * mb : 0,
      'downloaded': (speed * n).round(),
      'progress': .01,
      'startBytes': 6 * mb,
      'startReady': n >= 3 ? 6 * mb : 0,
      'bufferPercent': n >= 3 ? 100.0 : 30.0,
      'ready': n >= 3,
      'peers': peers,
      'seeds': peers ~/ 2,
      'downSpeed': speed,
      'streamPath': '/tok/stream/$id',
    };
  }

  late final http.Client client = MockClient((req) async {
    final p = req.url.path;
    if (p == '/tok/api/add') {
      final id = (jsonDecode(req.body) as Map)['infoHash'] as String;
      return http.Response(jsonEncode(status(id)), 200);
    }
    if (p.startsWith('/tok/api/status/')) {
      final id = p.split('/').last;
      polls[id] = (polls[id] ?? 0) + 1;
      return http.Response(jsonEncode(status(id)), 200);
    }
    if (req.method == 'DELETE') {
      removed.add(p.split('/').last);
      return http.Response('{}', 200);
    }
    return http.Response('{}', 404);
  });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    TorrentHealthBook.instance.clear();
  });

  group('TorrentStallTracker: no hard timeout', () {
    test('peers but slow metadata for 2 min is not a stall', () {
      final t = TorrentStallTracker();
      for (var s = 0; s <= 80; s++) {
        expect(t.feed(st(info: false, peers: 3), t0.add(Duration(seconds: s))),
            isNull);
      }
    });

    // 4.7.5 W: 60 s (was 25 s), DHT and trackers need the time.
    test('0 peers and 0 bytes for > 60 s is a stall', () {
      final t = TorrentStallTracker();
      expect(t.feed(st(peers: 0), t0), isNull);
      expect(t.feed(st(peers: 0), t0.add(const Duration(seconds: 50))), isNull);
      expect(t.feed(st(peers: 0), t0.add(const Duration(seconds: 61))),
          'No peers to download from.');
      final m = TorrentStallTracker()..feed(st(info: false, peers: 0), t0);
      expect(
          m.feed(
              st(info: false, peers: 0), t0.add(const Duration(seconds: 61))),
          contains('details'));
    });

    test('bytes still arriving (web seed, 0 peers) is not a stall', () {
      final t = TorrentStallTracker();
      for (var s = 0; s <= 60; s++) {
        expect(
            t.feed(
                st(peers: 0, downloaded: s * mb), t0.add(Duration(seconds: s))),
            isNull);
      }
    });

    test('peers that send nothing for 90 s stall; a complete file never', () {
      final t = TorrentStallTracker()..feed(st(peers: 8), t0);
      expect(t.feed(st(peers: 8), t0.add(const Duration(seconds: 60))), isNull);
      expect(t.feed(st(peers: 8), t0.add(const Duration(seconds: 91))),
          contains('no data'));
      final done = TorrentStallTracker()..feed(st(peers: 0, progress: 1), t0);
      expect(
          done.feed(
              st(peers: 0, progress: 1), t0.add(const Duration(minutes: 5))),
          isNull);
    });
  });

  group('TorrentHealthProbe', () {
    // 4000 MB over 2 h = 4.66 Mbit/s = 0.58 MB/s; 1.3x = 0.76 MB/s.
    const runtime = Duration(hours: 2);
    TorrentHealth? run(TorrentHealthProbe p, double speed, int seconds) {
      for (var s = 0; s <= seconds; s++) {
        final h = p.feed(
            st(
                speed: speed,
                downloaded: (speed * s).round(),
                fileSize: 4000 * mb),
            t0.add(Duration(seconds: s)));
        if (h != null) return h;
      }
      return null;
    }

    test('bitrate from the real file size over the runtime', () {
      expect(
          requiredKbps(
              fileSize: 4000 * mb, runtime: runtime, fallbackKbps: 8000),
          4660);
      // Way off (a wrong runtime): clamped to 4x the estimate.
      expect(
          requiredKbps(
              fileSize: 4000 * mb,
              runtime: const Duration(minutes: 2),
              fallbackKbps: 8000),
          32000);
      expect(requiredKbps(fallbackKbps: 8000), 8000);
    });

    test('healthy swarm: ends early at 5 s', () {
      final p = TorrentHealthProbe(fallbackKbps: 8000, runtime: runtime);
      TorrentHealth? h;
      var at = 0;
      for (var s = 0; s <= 10 && h == null; s++) {
        h = p.feed(
            st(speed: 2.0 * mb, downloaded: 2 * mb * s, fileSize: 4000 * mb),
            t0.add(Duration(seconds: s)));
        at = s;
      }
      expect(h!.healthy, isTrue);
      expect(at, 5);
      expect(h.ratio, greaterThan(3));
    });

    // 4.7.5 W: no "too slow" before the warm-up (35 s) and the judging
    // window (25 s); a fast one still passes after 5 s.
    test('slow swarm: decided at 60 s, unhealthy below 1.3x', () {
      final p = TorrentHealthProbe(fallbackKbps: 8000, runtime: runtime);
      expect(run(p, 0.6 * mb, 59), isNull);
      final h = p.feed(
          st(
              speed: .6 * mb,
              downloaded: (.6 * mb * 60).round(),
              fileSize: 4000 * mb),
          t0.add(const Duration(seconds: 60)))!; // 1.03x
      expect(h.healthy, isFalse);
      expect(h.at, t0.add(const Duration(seconds: 60)));
      expect(h.speedLabel, '0.6 MB/s');
      // Just above 1.3x passes.
      expect(
          run(TorrentHealthProbe(fallbackKbps: 8000, runtime: runtime), .8 * mb,
                  12)!
              .healthy,
          isTrue);
    });

    test('waits for the torrent details; a cached file is healthy at once', () {
      final p = TorrentHealthProbe(fallbackKbps: 8000);
      expect(p.feed(st(info: false), t0), isNull);
      expect(p.feed(st(progress: 1), t0)!.healthy, isTrue);
    });
  });

  group('TorrentSession.start', () {
    late SpeedEngine fake;
    late TorrentEngine engine;
    var now = t0;
    setUp(() async {
      now = t0;
    });
    TorrentSession session(String hash) => TorrentSession(
          engine,
          TorrentRequest(infoHash: hash, fileIdx: 0),
          pollEvery: Duration.zero,
          clock: () => now = now.add(const Duration(seconds: 1)),
        );

    test('slow: throws TorrentUnhealthyException; acceptSlow plays', () async {
      fake = SpeedEngine(<String, double>{'a' * 40: .2 * mb});
      engine = TorrentEngine(FakeNative(), client: fake.client);
      await engine.ensureStarted(
          const TorrentEngineConfig(cacheDir: '.dart_tool/fqt-h'));
      final phases = <TorrentPhase>[];
      final s = session('a' * 40);
      s.progress.listen((p) => phases.add(p.phase));
      await expectLater(s.start(probe: TorrentHealthProbe(fallbackKbps: 8000)),
          throwsA(isA<TorrentUnhealthyException>()));
      expect(s.health!.healthy, isFalse);
      expect(phases, contains(TorrentPhase.checking));
      await s.stop();
      final slow = session('a' * 40);
      final url = await slow.start(
          acceptSlow: true, probe: TorrentHealthProbe(fallbackKbps: 8000));
      expect(url, contains('/tok/stream/'));
      await slow.stop();
    });

    test('healthy: plays after the check', () async {
      fake = SpeedEngine(<String, double>{'c' * 40: 5.0 * mb});
      engine = TorrentEngine(FakeNative(), client: fake.client);
      await engine.ensureStarted(
          const TorrentEngineConfig(cacheDir: '.dart_tool/fqt-h'));
      final s = session('c' * 40);
      expect(await s.start(probe: TorrentHealthProbe(fallbackKbps: 8000)),
          contains('/tok/stream/'));
      expect(s.health!.healthy, isTrue);
      await s.stop();
    });

    test('a dead swarm stalls after ~60 s, not before', () async {
      fake = SpeedEngine(<String, double>{}, peers: 0);
      engine = TorrentEngine(FakeNative(), client: fake.client);
      await engine.ensureStarted(
          const TorrentEngineConfig(cacheDir: '.dart_tool/fqt-h'));
      final s = session('d' * 40);
      // Never ready: no bytes ever arrive at speed 0, but the fake says
      // ready after 3 polls, so ask for the check that never passes.
      await expectLater(
          s.start(
              probe: TorrentHealthProbe(
                  fallbackKbps: 8000, maxWindow: const Duration(hours: 1))),
          throwsA(isA<TorrentStallException>()));
      final secs = now.difference(t0).inSeconds;
      expect(secs, inInclusiveRange(60, 70));
      await s.stop();
    });
  });

  group('isBufferingReason', () {
    test('English and German', () {
      expect(isBufferingReason('Stuck buffering for 60 s'), isTrue);
      expect(isBufferingReason('Hängt seit 60 s beim Puffern'), isTrue);
      expect(isBufferingReason('HTTP 404'), isFalse);
    });
  });

  group('SmartPlaybackHost health check', () {
    late PlaybackPrefs prefs;
    setUp(() {
      prefs = PlaybackPrefs()..resetForTest();
    });

    Future<(SpeedEngine, FakeRuntime)> engineWith(
        WidgetTester tester, Map<String, double> speeds) async {
      final fake = SpeedEngine(speeds);
      final engine = TorrentEngine(FakeNative(), client: fake.client);
      await tester.runAsync(() => engine.ensureStarted(
          const TorrentEngineConfig(cacheDir: '.dart_tool/fqt-h')));
      return (fake, FakeRuntime(engine));
    }

    SourceChoice choiceOf(List<SourceCandidate> c) {
      final ranked = rankCandidates(c, prefsNoCaps);
      return SourceChoice(bestCandidate(ranked), ranked, prefs: prefsNoCaps);
    }

    Future<void> run(WidgetTester tester, int seconds) async {
      for (var i = 0; i < seconds * 2; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 2)));
        await tester.pump(const Duration(milliseconds: 500));
      }
    }

    testWidgets('a slow swarm moves to the next candidate (same order)',
        (tester) async {
      await prefs.update((p) => p.torrentNoticeAccepted = true);
      final c = <SourceCandidate>[
        torrent('Film 2160p WEB-DL\n👤 50 💾 4 GB'),
        torrent('Film 1080p WEB-DL\n👤 40 💾 4 GB'),
        torrent('Film 720p WEB-DL\n👤 30 💾 4 GB'),
      ];
      final (_, rt) = await engineWith(tester, <String, double>{
        c[0].stream!.infoHash!: .1 * mb,
        c[1].stream!.infoHash!: 6.0 * mb,
        c[2].stream!.infoHash!: 6.0 * mb,
      });
      final launches = <PlayerLaunch>[];
      await tester.pumpWidget(app(SmartPlaybackHost(
        choice: choiceOf(c),
        title: 'Film',
        prefs: prefs,
        runtime: rt,
        builder: (_, l) {
          launches.add(l);
          return FakePlayer(l);
        },
      )));
      await tester.pump();
      await run(tester, 3);
      // 4.7.5 W: warming up, not "too slow", for the first minute.
      expect(find.textContaining('Gaining speed…'), findsOneWidget);
      expect(find.textContaining('too slow'), findsNothing);
      var waited = 3;
      while (waited < 100 &&
          find.textContaining('Source too slow').evaluate().isEmpty) {
        await run(tester, 1);
        waited++;
      }
      expect(find.textContaining('Source too slow'), findsOneWidget);
      expect(waited, greaterThanOrEqualTo(55),
          reason: 'no verdict before warm-up + window');
      await run(tester, 8);
      expect(launches, isNotEmpty);
      expect(launches.last.candidate.id, c[1].id,
          reason: 'the next in the ranking, the healthy 1080p');
      // No 30 s cut-off for a torrent; the host owns its stalls.
      expect(launches.last.startupTimeout,
          SmartPlaybackHostState.torrentStartupTimeout);
      expect(TorrentHealthBook.instance.of(c[0].id)!.healthy, isFalse);
      expect(TorrentHealthBook.instance.of(c[1].id)!.healthy, isTrue);
      await tester.pumpWidget(app(const SizedBox()));
      await tester.pump(const Duration(seconds: 2));
    });

    // 4.7.5 W: Winston's 4.7.1 report; a swarm that needs a while is
    // not skipped.
    testWidgets('slow ramp-up: 0 peers for 20 s, then rising: NO skip',
        (tester) async {
      await prefs.update((p) => p.torrentNoticeAccepted = true);
      final c = <SourceCandidate>[
        torrent('Film 2160p WEB-DL\n👤 50 💾 4 GB'),
        torrent('Film 1080p WEB-DL\n👤 40 💾 4 GB'),
      ];
      final (fake, rt) = await engineWith(tester, <String, double>{
        c[0].stream!.infoHash!: 0,
        c[1].stream!.infoHash!: 6.0 * mb,
      });
      fake.peers = 0;
      final launches = <PlayerLaunch>[];
      await tester.pumpWidget(app(SmartPlaybackHost(
        choice: choiceOf(c),
        title: 'Film',
        prefs: prefs,
        runtime: rt,
        builder: (_, l) {
          launches.add(l);
          return FakePlayer(l);
        },
      )));
      await tester.pump();
      await run(tester, 20);
      expect(launches, isEmpty);
      expect(find.textContaining('Finding peers…'), findsOneWidget);
      expect(find.textContaining('too slow'), findsNothing);
      // Peers join, the rate climbs to 3 MB/s.
      for (var s = 1; s <= 60 && launches.isEmpty; s++) {
        fake.peers = (s * 2).clamp(0, 30);
        fake.speeds[c[0].stream!.infoHash!] = (s * .3 * mb).clamp(0, 3.0 * mb);
        await run(tester, 1);
        expect(find.textContaining('too slow'), findsNothing);
      }
      await run(tester, 5);
      expect(launches, isNotEmpty);
      expect(launches.first.candidate.id, c[0].id, reason: 'no skip');
      expect(TorrentHealthBook.instance.of(c[0].id)?.healthy, isNot(false));
      await tester.pumpWidget(app(const SizedBox()));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('all slow: the best slow one plays with a notice',
        (tester) async {
      await prefs.update((p) => p.torrentNoticeAccepted = true);
      final c = <SourceCandidate>[
        torrent('Film 2160p WEB-DL\n👤 50 💾 4 GB'),
        torrent('Film 1080p WEB-DL\n👤 40 💾 4 GB'),
      ];
      final (_, rt) = await engineWith(tester, <String, double>{
        c[0].stream!.infoHash!: .1 * mb,
        c[1].stream!.infoHash!: .3 * mb,
      });
      final launches = <PlayerLaunch>[];
      await tester.pumpWidget(app(SmartPlaybackHost(
        choice: choiceOf(c),
        title: 'Film',
        prefs: prefs,
        runtime: rt,
        builder: (_, l) {
          launches.add(l);
          return FakePlayer(l);
        },
      )));
      await tester.pump();
      for (var i = 0; i < 200 && launches.isEmpty; i++) {
        await run(tester, 1);
      }
      expect(launches, isNotEmpty);
      expect(launches.last.candidate.id, c[1].id,
          reason: 'the faster of the two slow ones');
      await tester.pump();
      expect(find.textContaining('Slow source'), findsOneWidget);
      await tester.pumpWidget(app(const SizedBox()));
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('the sources list shows the health badge', (tester) async {
      final c = torrent('Film 1080p WEB-DL\n👤 40');
      TorrentHealthBook.instance.put(
          c.id,
          TorrentHealth(
              peers: 31,
              seeds: 20,
              bytesPerSecond: 4.2 * mb,
              neededBytesPerSecond: mb.toDouble(),
              at: DateTime.now()));
      await tester.pumpWidget(app(Material(
          child: SourceTile(
              ranked: RankedCandidate(c, Demotion.none, 1080), onTap: () {}))));
      expect(find.byKey(const ValueKey<String>('health-fast')), findsOneWidget);
      expect(find.text('Fast · 4.2 MB/s · 31 peers'), findsOneWidget);
    });
  });
}
