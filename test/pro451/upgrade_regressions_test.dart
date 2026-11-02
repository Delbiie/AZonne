// 4.5.1 item 6: seamless upgrade failures. Regression tests for each cause
// found, and the `[Upgrade]` decision log:
//  - a paused player (or a complete focus window) with a minute+ ready was
//    called "stalled" after 45 s and the upgrade dropped for good;
//  - one dead torrent ended the upgrade: the next candidate is now tried;
//  - a ready torrent was abandoned when the player was mid provider switch
//    or pre-roll: the upgrader now waits for it;
//  - the add-on search taking over 20 s meant no upgrade at all (now 90 s);
//  - when the first built-in failed and another built-in took over, the
//    upgrade (cancelled with the first) never restarted.
import 'dart:async';
import 'dart:convert';

import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/bitrate.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/smart_playback_host.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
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
String _hash(String c) => (++_n).toRadixString(16).padLeft(40, c);

SourceCandidate torrent(String title, {String hashChar = 'c'}) =>
    SourceCandidate.addon(StremioStream(
      name: 'Torrentio\n${RegExp(r'\d{3,4}p').firstMatch(title)?.group(0)}',
      title: title,
      infoHash: _hash(hashChar),
      fileIdx: 0,
      addonName: 'Torrentio',
    ))
      ..order = ++_n;

SourceCandidate builtIn(String q, {String code = 'vixsrc', String? name}) =>
    SourceCandidate.builtIn(
      VideoProvider(codeName: code, fullName: name ?? 'VixSrc', content: 'all'),
      ProviderLoadResult(success: true, videoLinks: <RegularVideoLinks>[
        RegularVideoLinks(
            url: 'https://$code.example/$q.m3u8', quality: q, isM3U8: true),
      ]),
      order: ++_n,
    );

const caps = DeviceCapabilities(hevc: true, hdr10: true, maxHeight: 2160);
const en = RankingPrefs(capabilities: caps, preferredLanguages: <String>['en']);
const length = Duration(minutes: 100);
const size = 6000 << 20;

void main() {
  final logs = <String>[];
  late void Function(String) savedLog;
  setUp(() {
    NetworkMeter.instance.reset();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    logs.clear();
    savedLog = upgradeLog;
    upgradeLog = (m) {
      logs.add(m);
      if (const bool.fromEnvironment('UPLOG')) debugPrint(m);
    };
  });
  tearDown(() => upgradeLog = savedLog);

  group('UpgradeGate', () {
    final fileRate = UpgradeGate.fileRate(size, length);
    UpgradeSample at(int s, double aheadSec, double rateFactor) =>
        UpgradeSample(
            at: DateTime(2026).add(Duration(seconds: s)),
            aheadBytes: (aheadSec * fileRate).round(),
            bytesPerSecond: rateFactor * fileRate,
            fileSize: size);

    test('paused with 100 s ready and nothing left to fetch: not stalled', () {
      final g = UpgradeGate();
      // Before 4.5.1 this gave "stalled" at second 47.
      for (var s = 1; s <= 300; s++) {
        expect(g.feed(at(s, 100, 0), length), UpgradeVerdict.wait,
            reason: 'second $s');
      }
      // Playback resumes, the window re-aims, the rate is back: ready.
      g.resetProgress();
      var v = UpgradeVerdict.wait;
      for (var s = 301; s <= 310 && v == UpgradeVerdict.wait; s++) {
        v = g.feed(at(s, 70 + (s - 300) * 2.0, 3), length);
      }
      expect(v, UpgradeVerdict.ready);
    });

    test('short of a minute ready and no progress: still stalled', () {
      final g = UpgradeGate();
      var v = UpgradeVerdict.wait;
      var s = 0;
      while (v == UpgradeVerdict.wait && s < 120) {
        v = g.feed(at(++s, 20, 0), length);
      }
      expect(v, UpgradeVerdict.stalled);
      expect(s, 92, reason: '4.7.5 W: 90 s without progress (was 45 s)');
    });
  });

  group('pickUpgrade', () {
    test('skips torrents already tried, logs why nothing is left', () {
      final b = builtIn('720p');
      final t1 = torrent('Film 2160p WEB-DL\n👤 90 💾 6 GB');
      final t2 = torrent('Film 1080p BluRay\n👤 150 💾 2 GB');
      final ranked = rankCandidates(<SourceCandidate>[b, t1, t2], en);
      final cur = ranked.firstWhere((r) => r.candidate == b);
      expect(pickUpgrade(ranked, cur, en)!.candidate, t1);
      expect(logs.last, startsWith('pick Torrentio'));
      expect(logs.last, contains('higher tier'));
      expect(pickUpgrade(ranked, cur, en, exclude: <String>{t1.id})!.candidate,
          t2);
      expect(pickUpgrade(ranked, cur, en, exclude: <String>{t1.id, t2.id}),
          isNull);
      expect(logs.last, contains('2 already tried'));
    });
  });

  group('TorrentUpgrader', () {
    RankedCandidate pick() => rankCandidates(
            <SourceCandidate>[torrent('Film 2160p WEB-DL\n👤 90')], en)
        .first;

    test('waits for a busy player, then switches', () async {
      final h = PlayerHandle()
        ..report(const Duration(minutes: 30), length, isPlaying: true);
      var busyFor = 5;
      h.switchBusy = () => busyFor-- > 0;
      UpgradeTarget? got;
      h.switcher = (t) async {
        got = t;
        return true;
      };
      final u = TorrentUpgrader(
        candidate: pick(),
        torrent: _Sim(rate: 3.2 * (1 << 20)),
        handle: h,
        probe: (_, __) async => true,
        tick: Duration.zero,
      );
      expect(await u.run(), isTrue);
      expect(got, isNotNull);
      expect(logs, contains('player busy, waiting to switch'));
      expect(logs.where((l) => l.startsWith('gate UpgradeVerdict.ready')),
          hasLength(1));
      expect(logs.last, startsWith('switched to Torrentio 4K'));
    });

    test('a player that stays busy: abandoned with a reason', () async {
      final h = PlayerHandle()
        ..report(const Duration(minutes: 30), length, isPlaying: true)
        ..switchBusy = (() => true)
        ..switcher = ((_) async => true);
      final sim = _Sim(rate: 3.2 * (1 << 20));
      final u = TorrentUpgrader(
        candidate: pick(),
        torrent: sim,
        handle: h,
        probe: (_, __) async => true,
        tick: const Duration(milliseconds: 1),
      )..busyWait = const Duration(milliseconds: 20);
      expect(await u.run(), isFalse);
      expect(u.reason, 'the player stayed busy');
      expect(sim.closed, isTrue);
      expect(logs.last, contains('abandoned Torrentio 4K'));
    });
  });

  group('SmartPlaybackHost', () {
    Future<void> pumpUntil(WidgetTester tester, bool Function() done,
        {int max = 200}) async {
      for (var i = 0; i < max && !done(); i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      await tester.pump();
    }

    testWidgets(
        'a dead first torrent: the next one upgrades; search over 20 s still '
        'counts', (tester) async {
      final dead = torrent('Film 2160p REMUX\n👤 400 💾 6 GB', hashChar: 'd');
      final good = torrent('Film 2160p WEB-DL\n👤 90 💾 6 GB', hashChar: 'e');
      final fake = _FakeEngine(rates: <String, double>{
        // A dead link: the engine cannot add it (stalls are covered by
        // the gate tests; the host samples on the wall clock).
        dead.stream!.infoHash!: -1,
        good.stream!.infoHash!: 4.0 * (1 << 20),
      });
      final engine = TorrentEngine(_Native(), client: fake.client);
      await tester.runAsync(() => engine.ensureStarted(
          const TorrentEngineConfig(cacheDir: '.dart_tool/fqt-upgrade451')));
      final rt = _Runtime(engine);
      final prefs = PlaybackPrefs()
        ..resetForTest()
        ..torrentNoticeAccepted = true;
      final b = builtIn('720p');
      final ranked = rankCandidates(<SourceCandidate>[b, dead, good], en);
      expect(ranked.indexWhere((r) => r.candidate == dead),
          lessThan(ranked.indexWhere((r) => r.candidate == good)));
      final rb = ranked.firstWhere((r) => r.candidate == b);
      final later = Completer<List<RankedCandidate>>();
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
          builder: (_, l) => _Player(l),
        ),
      ));
      await tester.pump();
      key.currentState!.handle
          .report(const Duration(minutes: 20), length, isPlaying: true);
      // The add-on search ends after 30 s (4.5.0 gave up at 20 s).
      await tester.pump(const Duration(seconds: 30));
      later.complete(ranked);
      await pumpUntil(tester, () => probes.isNotEmpty);
      expect(probes.single, endsWith(good.stream!.infoHash!));
      expect(key.currentState!.current, good);
      expect(logs, contains('attempt 1/3'));
      expect(logs, contains('attempt 2/3'));
      expect(logs.any((l) => l.startsWith('abandoned Torrentio 4K')), isTrue);
      expect(find.text('Upgraded to 4K'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('the first built-in fails: the upgrade restarts on the next',
        (tester) async {
      final good = torrent('Film 2160p WEB-DL\n👤 90 💾 6 GB', hashChar: 'f');
      final fake = _FakeEngine(
          rates: <String, double>{good.stream!.infoHash!: 4.0 * (1 << 20)});
      final engine = TorrentEngine(_Native(), client: fake.client);
      await tester.runAsync(() => engine.ensureStarted(
          const TorrentEngineConfig(cacheDir: '.dart_tool/fqt-upgrade451b')));
      final rt = _Runtime(engine);
      final prefs = PlaybackPrefs()
        ..resetForTest()
        ..torrentNoticeAccepted = true;
      final b1 = builtIn('720p');
      final b2 = builtIn('720p', code: 'flixhq', name: 'FlixHQ');
      final ranked = rankCandidates(<SourceCandidate>[b1, b2, good], en);
      final r1 = ranked.firstWhere((r) => r.candidate == b1);
      final r2 = ranked.firstWhere((r) => r.candidate == b2);
      final later = Completer<List<RankedCandidate>>();
      final launches = <PlayerLaunch>[];
      final probes = <String>[];
      final key = GlobalKey<SmartPlaybackHostState>();
      await tester.pumpWidget(MaterialApp(
        home: SmartPlaybackHost(
          key: key,
          choice: SourceChoice(r1, <RankedCandidate>[r1, r2], prefs: en),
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
            return _Player(l);
          },
        ),
      ));
      await tester.pump();
      // VixSrc fails before the search is back: FlixHQ takes over.
      bool? took;
      unawaited(launches.last
          .onSourceFailure('HTTP 403', const Duration(minutes: 5))
          .then((v) => took = v));
      for (var i = 0; i < 20 && took == null; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
      expect(took, isTrue);
      expect(key.currentState!.current, b2);
      expect(logs, contains('fell back to FlixHQ: upgrade restarts'));
      key.currentState!.handle
          .report(const Duration(minutes: 5), length, isPlaying: true);
      later.complete(ranked);
      await pumpUntil(tester, () => probes.isNotEmpty);
      expect(probes.single, endsWith(good.stream!.infoHash!));
      expect(key.currentState!.current, good);
      expect(key.currentState!.upgradedFrom, b2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });
  });
}

/// Downloads at [rate] bytes/s from the focus point, one second a sample.
class _Sim implements UpgradeTorrent {
  _Sim({required this.rate});
  final double rate;
  DateTime clock = DateTime(2026, 10, 24, 20);
  int focusAt = -1;
  int ahead = 0;
  bool closed = false;

  @override
  Future<String> start() async => 'http://127.0.0.1:1/tok/stream/sim';

  @override
  Future<void> focus(int offset, int bytes) async {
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

class _Native implements TorrentNative {
  @override
  ({int port, String token}) start(String configJson) =>
      (port: 1, token: 'tok');
  @override
  void stop() {}
}

/// The engine's HTTP API; each torrent downloads at its own rate.
class _FakeEngine {
  _FakeEngine({required this.rates});
  final Map<String, double> rates;
  final Set<String> removed = <String>{};
  final Map<String, int> focusAt = <String, int>{};
  final Map<String, int> ahead = <String, int>{};
  static const fileSize = 6 << 30;

  Map<String, Object?> status(String id, int? at) {
    final rate = rates[id] ?? 0;
    final f = focusAt[id] ?? -1;
    if (at != null && f >= 0) ahead[id] = (ahead[id] ?? 0) + rate.round();
    final from = at == null || f < 0 ? -1 : at - f;
    return <String, Object?>{
      'id': id,
      'hasInfo': true,
      'file': 'Film.2160p.mkv',
      'fileSize': fileSize,
      'startBytes': 6 << 20,
      'startReady': 6 << 20,
      'bufferPercent': 100,
      'ready': true,
      'peers': 30,
      'seeds': 20,
      'downSpeed': rate,
      'streamPath': '/tok/stream/$id',
      if (at != null) 'at': at,
      'aheadBytes': from < 0 ? 0 : ((ahead[id] ?? 0) - from).clamp(0, fileSize),
    };
  }

  late final http.Client client = MockClient((req) async {
    final p = req.url.path;
    if (p == '/tok/api/add') {
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      final id = b['infoHash'] as String;
      if ((rates[id] ?? 0) < 0) {
        return http.Response('{"error":"no peers"}', 500);
      }
      return http.Response(jsonEncode(status(id, null)), 200);
    }
    if (p.startsWith('/tok/api/status/')) {
      final at = int.tryParse(req.url.queryParameters['at'] ?? '');
      return http.Response(jsonEncode(status(p.split('/').last, at)), 200);
    }
    if (p.startsWith('/tok/api/focus/')) {
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      final id = p.split('/').last;
      focusAt[id] = b['offset'] as int;
      ahead[id] = 0;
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

  @override
  Future<TorrentEngine> engine(PlaybackPrefs p) async => e;

  @override
  Future<TorrentSession> open(StremioStream s, PlaybackPrefs p) async =>
      TorrentSession(
          e, TorrentRequest(infoHash: s.infoHash, fileIdx: s.fileIdx),
          pollEvery: const Duration(milliseconds: 200));

  @override
  Future<void> close(TorrentSession s, {bool? keep}) => s.stop(keep: keep);
}

class _Player extends StatefulWidget {
  const _Player(this.launch);
  final PlayerLaunch launch;
  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  String? switchedTo;

  @override
  void initState() {
    super.initState();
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
