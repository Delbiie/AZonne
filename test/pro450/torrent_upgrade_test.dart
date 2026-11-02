// 4.5.0 item 2: built-in first, then a seamless torrent upgrade. The pick,
// the switch gate against a simulated torrent rate, the upgrader (probe,
// switch, stall, near the end) and the host end to end with a fake engine:
// the player is switched in place (not rebuilt), the toast shows, and a
// torrent that stalls after the switch goes back to the built-in stream.
import 'dart:async';
import 'dart:convert';

import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/bitrate.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/smart_playback_host.dart';
import 'package:flixquest/sources/torrent_upgrade.dart';
import 'package:flixquest/sources/ui/source_chooser.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/torrent_runtime.dart';
import 'package:flixquest/torrent/torrent_session.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

var _n = 0;
String _hash() => (++_n).toRadixString(16).padLeft(40, 'b');

SourceCandidate torrent(String title, {String addon = 'Torrentio'}) =>
    SourceCandidate.addon(StremioStream(
      name: '$addon\n${RegExp(r'\d{3,4}p').firstMatch(title)?.group(0) ?? ''}',
      title: title,
      infoHash: _hash(),
      fileIdx: 0,
      addonName: addon,
    ))
      ..order = ++_n;

SourceCandidate builtIn(List<String> qualities, {String code = 'vixsrc'}) =>
    SourceCandidate.builtIn(
      VideoProvider(codeName: code, fullName: 'VixSrc', content: 'all'),
      ProviderLoadResult(success: true, videoLinks: <RegularVideoLinks>[
        for (final q in qualities)
          RegularVideoLinks(
              url: 'https://$code.example/$q.m3u8', quality: q, isM3U8: true),
      ]),
      order: ++_n,
    );

const caps = DeviceCapabilities(hevc: true, hdr10: true, maxHeight: 2160);
const en = RankingPrefs(capabilities: caps, preferredLanguages: <String>['en']);
const de =
    RankingPrefs(capabilities: caps, preferredLanguages: <String>['de', 'en']);

RankedCandidate rankOne(SourceCandidate c, RankingPrefs p) =>
    rankCandidates(<SourceCandidate>[c], p).first;

/// A torrent downloading at [rate] bytes/s from the focus point; the file
/// is [size] bytes for a [length] title.
class SimTorrent implements UpgradeTorrent {
  SimTorrent(
      {required this.rate, this.size = 6000 << 20, this.startFails = false});
  double rate;
  final int size;
  final bool startFails;
  DateTime clock = DateTime(2026, 10, 18, 20);
  int focusAt = -1;
  int ahead = 0;
  int focuses = 0;
  bool closed = false;

  @override
  Future<String> start() async {
    if (startFails) throw TorrentStallException('No peers to download from.');
    return 'http://127.0.0.1:1/tok/stream/sim';
  }

  @override
  Future<void> focus(int offset, int bytes) async {
    focuses++;
    focusAt = offset;
    ahead = 0;
  }

  @override
  Future<UpgradeSample> sample(int offset) async {
    if (offset > 0) {
      clock = clock.add(const Duration(seconds: 1));
      ahead += rate.round();
    }
    final from = offset - focusAt;
    return UpgradeSample(
      at: clock,
      aheadBytes: focusAt < 0 || from < 0 ? 0 : (ahead - from).clamp(0, size),
      bytesPerSecond: rate,
      fileSize: size,
    );
  }

  @override
  Future<void> close() async => closed = true;
}

/// Cancels [upgrader] from inside its [cancelAt]th sample.
class _CancelOnSample extends SimTorrent {
  _CancelOnSample({required super.rate, required this.cancelAt});
  final int cancelAt;
  TorrentUpgrader? upgrader;
  int samples = 0;

  @override
  Future<UpgradeSample> sample(int offset) async {
    if (++samples == cancelAt) upgrader?.cancel();
    return super.sample(offset);
  }
}

void main() {
  setUp(() {
    NetworkMeter.instance.reset();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('pickUpgrade', () {
    final current = builtIn(<String>['720p', '480p']);
    test('the best fit torrent with a higher resolution in the language', () {
      final cands = <SourceCandidate>[
        current,
        torrent('Film 2160p WEB-DL HEVC\n👤 80 💾 14 GB'),
        torrent('Film 1080p BluRay x264\n👤 150 💾 2.1 GB'),
        torrent('Film 720p WEBRip\n👤 300 💾 900 MB'),
      ];
      final ranked = rankCandidates(cands, en);
      final cur = ranked.firstWhere((r) => r.candidate == current);
      final pick = pickUpgrade(ranked, cur, en)!;
      // The first in ranked order that qualifies (the 720p is no step up).
      expect(pick.candidate.isTorrent, isTrue);
      expect(pick.candidate.quality.height, greaterThan(720));
      // Only a well-seeded 4K left: that one.
      final only = rankCandidates(<SourceCandidate>[
        current,
        torrent('Film 2160p WEB-DL HEVC\n👤 400 💾 7 GB'),
      ], en);
      expect(
          pickUpgrade(only, only.firstWhere((r) => r.candidate == current), en)!
              .candidate
              .quality
              .height,
          2160);
    });

    test('never a lower language, the same tier, few seeders or debrid', () {
      final german = builtIn(<String>['720p'], code: 'de');
      final cands = <SourceCandidate>[
        german,
        torrent('Film 1080p BluRay\n👤 2 💾 2 GB'), // too few seeders
        torrent('Film 720p BluRay\n👤 200 💾 1 GB'), // same tier
        torrent('Film [RD+] 2160p WEB-DL\n👤 99', addon: 'Debrid'),
      ];
      final ranked = rankCandidates(cands, en);
      final cur = ranked.firstWhere((r) => r.candidate == german);
      expect(pickUpgrade(ranked, cur, en), isNull);
    });

    test('a German app keeps German: an English 4K torrent is no upgrade', () {
      final cur = rankOne(builtIn(<String>['720p']), de);
      final ranked = rankCandidates(<SourceCandidate>[
        torrent('Film 2160p WEB-DL ENG\n👤 90 💾 12 GB'),
        torrent('Film German DL 1080p BluRay\n👤 40 💾 3 GB'),
      ], de);
      final curDe = RankedCandidate(
          SourceCandidate.addon(const StremioStream(
              name: 'x', title: 'Film German 720p', url: 'https://x/a.mp4')),
          Demotion.none,
          720);
      final pick = pickUpgrade(ranked, curDe, de);
      expect(pick, isNotNull);
      expect(pick!.candidate.quality.languages, contains('de'));
      expect(cur.effectiveHeight, 720);
    });

    test('a measured connection too slow for 1.3x the bitrate rules it out',
        () {
      final m = NetworkMeter()
        ..recordDirect(1 << 20, const Duration(seconds: 1));
      final cur = rankOne(builtIn(<String>['720p']), en);
      final ranked = rankCandidates(<SourceCandidate>[
        torrent('Film 2160p REMUX\n👤 90 💾 60 GB'),
      ], en);
      expect(pickUpgrade(ranked, cur, en, meter: m), isNull);
    });

    test('torrents off: nothing', () {
      const p = RankingPrefs(
          capabilities: caps,
          preferredLanguages: <String>['en'],
          allowTorrents: false);
      final cur = rankOne(builtIn(<String>['720p']), p);
      final ranked = rankCandidates(<SourceCandidate>[
        torrent('Film 1080p BluRay\n👤 150 💾 2 GB'),
      ], p);
      expect(pickUpgrade(ranked, cur, p), isNull);
    });
  });

  group('UpgradeGate with a simulated torrent rate', () {
    const length = Duration(minutes: 100);
    const size = 6000 << 20; // ~8.4 Mbit/s: ~1.05 MB/s of video
    final fileRate = UpgradeGate.fileRate(size, length);

    ({int ready, UpgradeVerdict verdict}) runAt(double factor,
        {int seconds = 400}) {
      final g = UpgradeGate();
      final t = DateTime(2026);
      var ahead = 0;
      for (var s = 1; s <= seconds; s++) {
        ahead += (fileRate * factor).round();
        final v = g.feed(
            UpgradeSample(
                at: t.add(Duration(seconds: s)),
                aheadBytes: ahead,
                bytesPerSecond: fileRate * factor,
                fileSize: size),
            length);
        if (v != UpgradeVerdict.wait) return (ready: s, verdict: v);
      }
      return (ready: -1, verdict: UpgradeVerdict.wait);
    }

    test('3x the bitrate: ready once 60 s are ahead (three samples)', () {
      final r = runAt(3);
      expect(r.verdict, UpgradeVerdict.ready);
      // 60 s of video at 3x arrive in 20 s; the third good sample is 22.
      expect(r.ready, 22);
    });

    test('1.5x: later, still ready', () {
      final r = runAt(1.5);
      expect(r.verdict, UpgradeVerdict.ready);
      expect(r.ready, 42);
    });

    test('1.2x (not over 1.3x): never switches, however much is ahead', () {
      final r = runAt(1.2, seconds: 900);
      expect(r.verdict, UpgradeVerdict.wait);
    });

    // 4.7.5 W: 90 s grace (was 45 s) before an upgrade counts as stalled.
    test('no progress for 90 s: stalled', () {
      final g = UpgradeGate();
      final t = DateTime(2026);
      UpgradeVerdict v = UpgradeVerdict.wait;
      var s = 0;
      while (v == UpgradeVerdict.wait && s < 120) {
        s++;
        v = g.feed(
            UpgradeSample(
                at: t.add(Duration(seconds: s)),
                aheadBytes: 5 << 20,
                bytesPerSecond: 0,
                fileSize: size),
            length);
      }
      expect(v, UpgradeVerdict.stalled);
      expect(s, 92);
    });

    test('no metadata within 90 s: stalled', () {
      final g = UpgradeGate();
      final t = DateTime(2026);
      expect(
          g.feed(
              UpgradeSample(
                  at: t,
                  aheadBytes: 0,
                  bytesPerSecond: 0,
                  fileSize: 0,
                  hasInfo: false),
              length),
          UpgradeVerdict.wait);
      expect(
          g.feed(
              UpgradeSample(
                  at: t.add(const Duration(seconds: 61)),
                  aheadBytes: 0,
                  bytesPerSecond: 0,
                  fileSize: 0,
                  hasInfo: false),
              length),
          UpgradeVerdict.wait);
      expect(
          g.feed(
              UpgradeSample(
                  at: t.add(const Duration(seconds: 91)),
                  aheadBytes: 0,
                  bytesPerSecond: 0,
                  fileSize: 0,
                  hasInfo: false),
              length),
          UpgradeVerdict.stalled);
    });

    test('byte offset of a position sits a little before it', () {
      expect(byteOffsetOf(const Duration(minutes: 50), length, 1000000),
          lessThan(500000));
      expect(byteOffsetOf(const Duration(minutes: 50), length, 1000000),
          greaterThan(499000));
      expect(byteOffsetOf(Duration.zero, length, 1000000), 0);
    });
  });

  group('TorrentUpgrader', () {
    RankedCandidate pick() => rankOne(torrent('Film 2160p WEB-DL\n👤 90'), en);

    PlayerHandle playing(Duration at) => PlayerHandle()
      ..report(at, const Duration(minutes: 100), isPlaying: true);

    test('warms at the position, probes, then switches the player', () async {
      final sim = SimTorrent(rate: 3 * 1.05 * (1 << 20));
      final h = playing(const Duration(minutes: 30));
      final probed = <Duration>[];
      UpgradeTarget? got;
      h.switcher = (t) async {
        got = t;
        return true;
      };
      final u = TorrentUpgrader(
        candidate: pick(),
        torrent: sim,
        handle: h,
        probe: (url, at) async {
          probed.add(at);
          return true;
        },
        tick: Duration.zero,
      );
      expect(await u.run(), isTrue);
      expect(u.phase, UpgradePhase.done);
      expect(sim.focusAt, greaterThan(0));
      expect(probed.single, const Duration(minutes: 30));
      expect(got!.url, 'http://127.0.0.1:1/tok/stream/sim');
      expect(got!.qualityLabel, '4K');
      expect(got!.label, 'Torrentio · 4K');
      expect(sim.closed, isFalse);
    });

    test('a probe that cannot play it: abandoned, torrent closed', () async {
      final sim = SimTorrent(rate: 5e6);
      final h = playing(const Duration(minutes: 30))
        ..switcher = (_) async => fail('must not switch');
      final u = TorrentUpgrader(
          candidate: pick(),
          torrent: sim,
          handle: h,
          probe: (_, __) async => false,
          tick: Duration.zero);
      expect(await u.run(), isFalse);
      expect(u.phase, UpgradePhase.abandoned);
      expect(sim.closed, isTrue);
    });

    test('a stalled swarm: abandoned, the built-in stream plays on', () async {
      final sim = SimTorrent(rate: 0);
      var switched = false;
      final h = playing(const Duration(minutes: 30))
        ..switcher = (_) async => switched = true;
      final u = TorrentUpgrader(
          candidate: pick(),
          torrent: sim,
          handle: h,
          probe: (_, __) async => true,
          tick: Duration.zero);
      expect(await u.run(), isFalse);
      expect(u.reason, 'stalled');
      expect(switched, isFalse);
      expect(sim.closed, isTrue);
    });

    test('no peers at all: abandoned at start', () async {
      final sim = SimTorrent(rate: 0, startFails: true);
      final u = TorrentUpgrader(
          candidate: pick(),
          torrent: sim,
          handle: playing(const Duration(minutes: 3)),
          probe: (_, __) async => true,
          tick: Duration.zero);
      expect(await u.run(), isFalse);
      expect(u.reason, contains('No peers'));
    });

    test('a seek re-aims the download at the new position', () async {
      final sim = SimTorrent(rate: 1.6 * 1.05 * (1 << 20));
      final h = playing(const Duration(minutes: 10));
      var ticks = 0;
      final u = TorrentUpgrader(
          candidate: pick(),
          torrent: sim,
          handle: h,
          probe: (_, __) async => true,
          tick: Duration.zero);
      h.switcher = (_) async => true;
      // Seek forward after a few samples.
      final run = u.run();
      while (u.phase == UpgradePhase.warming && ticks < 5) {
        await Future<void>.delayed(Duration.zero);
        ticks++;
      }
      h.report(const Duration(minutes: 60), const Duration(minutes: 100),
          isPlaying: true);
      expect(await run, isTrue);
      expect(sim.focuses, greaterThanOrEqualTo(2));
    });

    test('this close to the end: not worth it', () async {
      final sim = SimTorrent(rate: 5e6);
      final u = TorrentUpgrader(
          candidate: pick(),
          torrent: sim,
          handle: playing(const Duration(minutes: 98)),
          probe: (_, __) async => true,
          tick: Duration.zero);
      expect(await u.run(), isFalse);
      expect(u.reason, 'near the end');
    });

    test('cancelled while a sample is on its way: no probe, torrent closed',
        () async {
      final sim = _CancelOnSample(rate: 5.0 * (1 << 20), cancelAt: 4);
      var probes = 0;
      final h = playing(const Duration(minutes: 30))
        ..switcher = (_) async => fail('must not switch');
      final u = TorrentUpgrader(
          candidate: pick(),
          torrent: sim,
          handle: h,
          probe: (_, __) async {
            probes++;
            return true;
          },
          tick: Duration.zero);
      sim.upgrader = u;
      expect(await u.run(), isFalse);
      expect(probes, 0);
      expect(u.reason, 'cancelled');
      expect(sim.closed, isTrue);
    });

    test('cancelled during the in-place switch: the torrent does not stay open',
        () async {
      final sim = SimTorrent(rate: 5e6);
      late TorrentUpgrader u;
      final h = playing(const Duration(minutes: 30))
        ..switcher = (_) async {
          u.cancel(); // the player closes while it switches
          return true;
        };
      u = TorrentUpgrader(
          candidate: pick(),
          torrent: sim,
          handle: h,
          probe: (_, __) async => true,
          tick: Duration.zero);
      expect(await u.run(), isFalse);
      expect(u.phase, UpgradePhase.abandoned);
      expect(sim.closed, isTrue);
    });

    test('watched time counts played seconds, not seeks', () {
      final h = PlayerHandle();
      const d = Duration(minutes: 100);
      for (var s = 0; s <= 30; s++) {
        h.report(Duration(seconds: s), d, isPlaying: true);
      }
      h.report(const Duration(minutes: 40), d, isPlaying: true); // seek
      h.report(const Duration(minutes: 40, seconds: 1), d, isPlaying: false);
      expect(h.watched, const Duration(seconds: 30));
    });
  });

  group('SmartPlaybackHost upgrade', () {
    testWidgets(
        'switches the same player in place, toasts, falls back on a stall',
        (tester) async {
      final fake = _FakeEngine(rate: 4.0 * (1 << 20));
      final engine = TorrentEngine(_Native(), client: fake.client);
      await tester.runAsync(() => engine.ensureStarted(
          const TorrentEngineConfig(cacheDir: '.dart_tool/fqt-upgrade')));
      final rt = _Runtime(engine);
      final prefs = PlaybackPrefs()
        ..resetForTest()
        ..torrentNoticeAccepted = true;
      final b = builtIn(<String>['720p']);
      final t = torrent('Film 2160p WEB-DL\n👤 90 💾 6 GB');
      final ranked = rankCandidates(<SourceCandidate>[b, t], en);
      final rb = ranked.firstWhere((r) => r.candidate == b);
      final later = Completer<List<RankedCandidate>>();
      final players = <_PlayerState>[];
      final launches = <PlayerLaunch>[];
      final probes = <String>[];
      final key = GlobalKey<SmartPlaybackHostState>();
      await tester.pumpWidget(MaterialApp(
        home: SmartPlaybackHost(
          key: key,
          choice: SourceChoice(rb, <RankedCandidate>[rb], prefs: en),
          title: 'Film',
          prefs: prefs,
          runtime: rt,
          upgrade: UpgradeOptions(ranked: later.future, prefs: en),
          upgradeProbe: (url, at) async {
            probes.add(url);
            return true;
          },
          builder: (_, l) {
            launches.add(l);
            return _Player(l, onState: players.add);
          },
        ),
      ));
      await tester.pump();
      expect(find.text('PLAYING VixSrc'), findsOneWidget);
      final h = key.currentState!.handle;
      h.report(const Duration(minutes: 20), const Duration(minutes: 100),
          isPlaying: true);
      later.complete(ranked);
      // Torrent added, warmed, gate needs 60 s ahead at >1.3x for 3 polls.
      for (var i = 0; i < 40 && probes.isEmpty; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump();
      expect(
          probes.single, 'http://127.0.0.1:1/tok/stream/${t.stream!.infoHash}');
      expect(fake.focusOffsets, isNotEmpty);
      expect(fake.focusOffsets.first, greaterThan(1 << 30));
      expect(players.length, 1, reason: 'switched in place, not rebuilt');
      expect(players.single.switchedTo, probes.single);
      expect(key.currentState!.current, t);
      expect(key.currentState!.upgradedFrom, b);
      expect(find.text('Upgraded to 4K'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('Upgraded to 4K'), findsNothing);

      // The torrent stalls after the switch: back to the built-in stream at
      // the same spot.
      h.report(const Duration(minutes: 24), const Duration(minutes: 100),
          isPlaying: true);
      bool? took;
      unawaited(
          launches.last.onSourceFailure('stalled', null).then((v) => took = v));
      for (var i = 0; i < 50 && took == null; i++) {
        await tester.pump(const Duration(milliseconds: 300));
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
      }
      expect(took, isTrue);
      expect(key.currentState!.current, b);
      expect(launches.last.resumeAt, const Duration(minutes: 24));
      expect(find.text('Torrent too slow, back to VixSrc'), findsOneWidget);
      expect(fake.removed, contains(t.stream!.infoHash));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('no upgrade before the torrent notice was ever accepted',
        (tester) async {
      final fake = _FakeEngine(rate: 4.0 * (1 << 20));
      final engine = TorrentEngine(_Native(), client: fake.client);
      final rt = _Runtime(engine);
      final prefs = PlaybackPrefs()..resetForTest();
      final b = builtIn(<String>['720p']);
      final t = torrent('Film 2160p WEB-DL\n👤 90 💾 6 GB');
      final ranked = rankCandidates(<SourceCandidate>[b, t], en);
      final rb = ranked.firstWhere((r) => r.candidate == b);
      await tester.pumpWidget(MaterialApp(
        home: SmartPlaybackHost(
          choice: SourceChoice(rb, <RankedCandidate>[rb], prefs: en),
          title: 'Film',
          prefs: prefs,
          runtime: rt,
          upgrade: UpgradeOptions(ranked: Future.value(ranked), prefs: en),
          upgradeProbe: (_, __) async => true,
          builder: (_, l) => _Player(l, onState: (_) {}),
        ),
      ));
      await tester.pump(const Duration(seconds: 5));
      expect(rt.opened, isEmpty);
      expect(fake.calls, isEmpty);
    });
  });
}

class _Native implements TorrentNative {
  @override
  ({int port, String token}) start(String configJson) =>
      (port: 1, token: 'tok');
  @override
  void stop() {}
}

/// The engine's HTTP API for a 6 GB file downloading at [rate] bytes/s
/// from the focus point (one second per status poll with an offset).
class _FakeEngine {
  _FakeEngine({required this.rate});
  final double rate;
  final List<String> calls = <String>[];
  final List<int> focusOffsets = <int>[];
  final Set<String> removed = <String>{};
  int focusAt = -1;
  int ahead = 0;
  static const size = 6 << 30;

  Map<String, Object?> status(String id, int? at) {
    if (at != null && focusAt >= 0) ahead += rate.round();
    final from = at == null || focusAt < 0 ? -1 : at - focusAt;
    return <String, Object?>{
      'id': id,
      'hasInfo': true,
      'file': 'Film.2160p.mkv',
      'fileSize': size,
      'startBytes': 6 << 20,
      'startReady': 6 << 20,
      'bufferPercent': 100,
      'ready': true,
      'peers': 30,
      'seeds': 20,
      'downSpeed': rate,
      'streamPath': '/tok/stream/$id',
      if (at != null) 'at': at,
      'aheadBytes': from < 0 ? 0 : (ahead - from).clamp(0, size),
    };
  }

  late final http.Client client = MockClient((req) async {
    final p = req.url.path;
    calls.add('${req.method} $p');
    if (p == '/tok/api/add') {
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      return http.Response(
          jsonEncode(status(b['infoHash'] as String, null)), 200);
    }
    if (p.startsWith('/tok/api/status/')) {
      final at = int.tryParse(req.url.queryParameters['at'] ?? '');
      return http.Response(jsonEncode(status(p.split('/').last, at)), 200);
    }
    if (p.startsWith('/tok/api/focus/')) {
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      focusAt = b['offset'] as int;
      focusOffsets.add(focusAt);
      ahead = 0;
      return http.Response('{"ok":true}', 200);
    }
    if (req.method == 'DELETE' && p.startsWith('/tok/api/torrent/')) {
      removed.add(p.split('/').last);
      return http.Response('{}', 200);
    }
    return http.Response('{"error":"not found"}', 404);
  });
}

class _Runtime extends TorrentRuntime {
  _Runtime(this.e) : super(cacheDirOverride: '/nonexistent');
  final TorrentEngine e;
  final List<TorrentSession> opened = <TorrentSession>[];

  @override
  Future<TorrentEngine> engine(PlaybackPrefs p) async => e;

  @override
  Future<TorrentSession> open(StremioStream s, PlaybackPrefs p) async {
    final session = TorrentSession(
        e, TorrentRequest(infoHash: s.infoHash, fileIdx: s.fileIdx),
        pollEvery: const Duration(milliseconds: 200));
    opened.add(session);
    return session;
  }

  @override
  Future<void> close(TorrentSession s, {bool? keep}) => s.stop(keep: keep);
}

/// Stands in for PlayerOne: registers the in-place switch.
class _Player extends StatefulWidget {
  const _Player(this.launch, {required this.onState});
  final PlayerLaunch launch;
  final void Function(_PlayerState) onState;
  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  String? switchedTo;

  @override
  void initState() {
    super.initState();
    widget.onState(this);
    widget.launch.handle?.switcher = (t) async {
      setState(() => switchedTo = t.url);
      return true;
    };
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Text(switchedTo == null
            ? 'PLAYING ${widget.launch.candidate.originName}'
            : 'PLAYING $switchedTo'),
      );
}
