// 4.7.5 T2/F3 in the host: a torrent with no playable file is skipped
// before any payload; a healthy but slow best source starts a lighter one
// first (same audio language) and is switched to at the same position;
// the background download pauses while the playing torrent is short.
import 'dart:async';

import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/smart_playback_host.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/torrent_health.dart';
import 'package:flixquest/sources/ui/source_chooser.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/torrent_runtime.dart';
import 'package:flixquest/torrent/torrent_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'multi_sim.dart';

const mb = 1024 * 1024;
const caps = DeviceCapabilities(hevc: true, hdr10: true, maxHeight: 2160);
const de = RankingPrefs(
    capabilities: caps,
    preferredLanguages: <String>['de', 'en'],
    originalLanguage: 'en');

var _n = 0;
SourceCandidate torrent(String title) => SourceCandidate.addon(StremioStream(
      name: 'Torrentio\n${RegExp(r'\d{3,4}p').firstMatch(title)?.group(0)}',
      title: title,
      infoHash: (++_n).toRadixString(16).padLeft(40, 'c'),
      fileIdx: 0,
      addonName: 'Torrentio',
    ))
      ..order = _n;

String hashOf(SourceCandidate c) => c.stream!.infoHash!.toLowerCase();

class SimRuntime extends TorrentRuntime {
  SimRuntime(this.sim, this.e) : super(cacheDirOverride: '/nonexistent');
  final MultiSim sim;
  final TorrentEngine e;
  final List<TorrentSession> opened = <TorrentSession>[];

  @override
  Future<TorrentEngine> engine(PlaybackPrefs p) async => e;

  @override
  Future<TorrentSession> open(StremioStream s, PlaybackPrefs p) async {
    final t = sim.torrents[s.infoHash!.toLowerCase()]!;
    final session = TorrentSession(
      e,
      TorrentRequest(infoHash: s.infoHash, fileIdx: s.fileIdx),
      pollEvery: const Duration(seconds: 1),
      clock: t.now,
    );
    opened.add(session);
    return session;
  }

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
      body: Text('PLAYING ${widget.launch.candidate.quality.height}'
          '${switchedTo == null ? '' : ' -> $switchedTo'}'));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    TorrentHealthBook.instance.clear();
  });

  Future<(SimRuntime, GlobalKey<SmartPlaybackHostState>, List<PlayerLaunch>)>
      host(WidgetTester tester, List<SourceCandidate> c, MultiSim sim,
          {Duration? startAt}) async {
    final e = sim.engine();
    await tester.runAsync(() =>
        e.ensureStarted(const TorrentEngineConfig(cacheDir: '/tmp/fq-sim')));
    final rt = SimRuntime(sim, e);
    final prefs = PlaybackPrefs()
      ..resetForTest()
      ..torrentNoticeAccepted = true;
    final ranked = rankCandidates(c, de);
    final key = GlobalKey<SmartPlaybackHostState>();
    final launches = <PlayerLaunch>[];
    await tester.pumpWidget(MaterialApp(
      home: SmartPlaybackHost(
        key: key,
        choice: SourceChoice(bestCandidate(ranked), ranked, prefs: de),
        title: 'Film',
        prefs: prefs,
        runtime: rt,
        startAt: startAt,
        upgradeProbe: (_, __) async => true,
        builder: (_, l) {
          launches.add(l);
          return _Player(l);
        },
      ),
    ));
    return (rt, key, launches);
  }

  Future<void> run(WidgetTester tester, int seconds,
      {bool Function()? until}) async {
    for (var i = 0; i < seconds && !(until?.call() ?? false); i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('no playable file: skipped before any payload, next plays',
      (tester) async {
    final c = <SourceCandidate>[
      torrent('Film 2160p GERMAN WEB-DL\n👤 50 💾 20 GB'),
      torrent('Film 1080p GERMAN WEB-DL\n👤 40 💾 2 GB'),
    ];
    final sim = MultiSim(<String, SimTorrent>{
      hashOf(c[0]): SimTorrent(<(String, int)>[
        ('Film.rar', 20000 * mb),
        ('Film.exe', 2 * mb),
      ]),
      hashOf(c[1]): SimTorrent(<(String, int)>[('Film.1080p.mkv', 2048 * mb)],
          rate: 3.0 * mb),
    });
    final (_, key, launches) = await host(tester, c, sim);
    await run(tester, 30, until: () => launches.isNotEmpty);
    expect(launches.single.candidate.id, c[1].id);
    expect(sim.torrents[hashOf(c[0])]!.selects, isEmpty,
        reason: 'not one payload byte of the rar torrent');
    expect(sim.torrents[hashOf(c[0])]!.removed, isTrue);
    expect(key.currentState!.pendingUpgrade, isNull);
    await end(tester);
  });

  testWidgets(
      'slow best: the lighter same-language source plays first, then the '
      'switch to the best at the same spot', (tester) async {
    final c = <SourceCandidate>[
      torrent('Film 2160p GERMAN WEB-DL\n👤 50 💾 20 GB'),
      torrent('Film 1080p GERMAN WEB-DL\n👤 40 💾 2 GB'),
    ];
    final best = SimTorrent(<(String, int)>[('Film.2160p.mkv', 20480 * mb)],
        rate: 2.0 * mb);
    final light = SimTorrent(<(String, int)>[('Film.1080p.mkv', 2048 * mb)],
        rate: 3.0 * mb);
    final sim = MultiSim(<String, SimTorrent>{
      hashOf(c[0]): best,
      hashOf(c[1]): light,
    });
    final (_, key, launches) = await host(tester, c, sim);
    await run(tester, 40, until: () => launches.isNotEmpty);
    expect(launches, isNotEmpty);
    expect(launches.last.candidate.id, c[1].id);
    expect(key.currentState!.pendingUpgrade?.id, c[0].id);
    expect(best.removed, isFalse, reason: 'keeps downloading');
    expect(best.selects, isNotEmpty);
    // The swarm picks up: the upgrade switches the same player.
    key.currentState!.handle.report(
        const Duration(seconds: 30), const Duration(minutes: 100),
        isPlaying: true);
    best.rate = 80.0 * mb;
    await run(tester, 120,
        until: () => key.currentState!.current.id == c[0].id);
    expect(key.currentState!.current.id, c[0].id);
    expect(key.currentState!.pendingUpgrade, isNull);
    expect(find.textContaining('-> http://127.0.0.1:1/tok/stream/'),
        findsOneWidget);
    expect(light.removed, isTrue);
    await end(tester);
  });

  testWidgets(
      'English plays first for a slow German best (the one allowed change)',
      (tester) async {
    final c = <SourceCandidate>[
      torrent('Film 2160p GERMAN WEB-DL\n👤 50 💾 20 GB'),
      torrent('Film 1080p WEB-DL\n👤 40 💾 2 GB'),
    ];
    final sim = MultiSim(<String, SimTorrent>{
      hashOf(c[0]): SimTorrent(<(String, int)>[('Film.2160p.mkv', 20480 * mb)],
          rate: 2.0 * mb),
      hashOf(c[1]): SimTorrent(<(String, int)>[('Film.1080p.mkv', 2048 * mb)],
          rate: 3.0 * mb),
    });
    final (_, key, launches) = await host(tester, c, sim);
    await run(tester, 40, until: () => launches.isNotEmpty);
    expect(launches.last.candidate.id, c[1].id);
    expect(key.currentState!.pendingUpgrade?.id, c[0].id,
        reason: 'English -> app language is allowed');
    await end(tester);
  });

  testWidgets('never from the app language to English', (tester) async {
    final c = <SourceCandidate>[
      torrent('Film 2160p WEB-DL\n👤 50 💾 20 GB'),
      torrent('Film 1080p GERMAN WEB-DL\n👤 40 💾 2 GB'),
    ];
    final sim = MultiSim(<String, SimTorrent>{
      hashOf(c[0]): SimTorrent(<(String, int)>[('Film.2160p.mkv', 20480 * mb)],
          rate: 2.0 * mb),
      hashOf(c[1]): SimTorrent(<(String, int)>[('Film.1080p.mkv', 2048 * mb)],
          rate: 3.0 * mb),
    });
    final ranked = rankCandidates(c, de);
    final (_, key, _) = await host(tester, c, sim);
    final en4k = ranked.firstWhere((r) => r.candidate == c[0]).candidate;
    expect(key.currentState!.fastStartFallback(en4k), isNull,
        reason: 'a German start would have to switch to English');
    expect(key.currentState!.fastStartFallback(c[1]), isNull,
        reason: 'nothing lighter than the German 1080p');
    await end(tester);
  });

  testWidgets('the background download pauses while the playing one is short',
      (tester) async {
    final c = <SourceCandidate>[
      torrent('Film 2160p GERMAN WEB-DL\n👤 50 💾 20 GB'),
      torrent('Film 1080p GERMAN WEB-DL\n👤 40 💾 2 GB'),
    ];
    final best = SimTorrent(<(String, int)>[('Film.2160p.mkv', 20480 * mb)],
        rate: 2.0 * mb);
    final light = SimTorrent(<(String, int)>[('Film.1080p.mkv', 2048 * mb)],
        rate: 3.0 * mb);
    final sim = MultiSim(<String, SimTorrent>{
      hashOf(c[0]): best,
      hashOf(c[1]): light,
    });
    final (_, key, launches) = await host(tester, c, sim);
    await run(tester, 40, until: () => launches.isNotEmpty);
    expect(launches.last.candidate.id, c[1].id);
    light.rate = .05 * mb;
    key.currentState!.handle.report(
        const Duration(seconds: 30), const Duration(minutes: 100),
        isPlaying: true);
    await run(tester, 30, until: () => best.paused);
    expect(best.pauses, contains(true));
    light.rate = 6.0 * mb;
    await run(tester, 60, until: () => !best.paused);
    expect(best.paused, isFalse);
    await end(tester);
  });

  // ---- 4.7.5 G glitch pass ----------------------------------------------

  testWidgets(
      'fast start on a direct (non-torrent) stream still switches to the '
      'best torrent', (tester) async {
    final c = <SourceCandidate>[
      torrent('Film 2160p GERMAN WEB-DL\n👤 50 💾 20 GB'),
      SourceCandidate.addon(const StremioStream(
        name: 'Debrid\n1080p',
        title: 'Film 1080p GERMAN WEB-DL\n💾 2 GB',
        url: 'https://cdn.example/film.1080p.mkv',
        addonName: 'Debrid',
      ))
        ..order = ++_n,
    ];
    final best = SimTorrent(<(String, int)>[('Film.2160p.mkv', 20480 * mb)],
        rate: 2.0 * mb);
    final sim = MultiSim(<String, SimTorrent>{hashOf(c[0]): best});
    final (_, key, launches) = await host(tester, c, sim);
    await run(tester, 40, until: () => launches.isNotEmpty);
    expect(launches.last.candidate.id, c[1].id);
    expect(launches.last.url, 'https://cdn.example/film.1080p.mkv');
    expect(key.currentState!.pendingUpgrade?.id, c[0].id);
    expect(key.currentState!.upgrader, isNotNull,
        reason: 'the upgrade waits for the best torrent');
    key.currentState!.handle.report(
        const Duration(seconds: 30), const Duration(minutes: 100),
        isPlaying: true);
    best.rate = 80.0 * mb;
    await run(tester, 120,
        until: () => key.currentState!.current.id == c[0].id);
    expect(key.currentState!.current.id, c[0].id);
    expect(find.textContaining('-> http://127.0.0.1:1/tok/stream/'),
        findsOneWidget);
    await end(tester);
  });

  testWidgets(
      'the lighter source fails: the best one keeps downloading, is not '
      'left paused and still takes over', (tester) async {
    final c = <SourceCandidate>[
      torrent('Film 2160p GERMAN WEB-DL\n👤 50 💾 20 GB'),
      torrent('Film 1080p GERMAN WEB-DL\n👤 40 💾 2 GB'),
      torrent('Film 1080p GERMAN BluRay\n👤 30 💾 3 GB'),
    ];
    final best = SimTorrent(<(String, int)>[('Film.2160p.mkv', 20480 * mb)],
        rate: 2.0 * mb);
    final light = SimTorrent(<(String, int)>[('Film.1080p.mkv', 2048 * mb)],
        rate: 3.0 * mb);
    final other = SimTorrent(<(String, int)>[('Film.1080p.mkv', 3072 * mb)],
        rate: 4.0 * mb);
    final sim = MultiSim(<String, SimTorrent>{
      hashOf(c[0]): best,
      hashOf(c[1]): light,
      hashOf(c[2]): other,
    });
    final (_, key, launches) = await host(tester, c, sim);
    await run(tester, 40, until: () => launches.isNotEmpty);
    final first = launches.last;
    expect(first.candidate.id, isNot(c[0].id));
    expect(key.currentState!.pendingUpgrade?.id, c[0].id);
    // The playing one runs short: the best one yields...
    (first.candidate.id == c[1].id ? light : other).rate = .05 * mb;
    key.currentState!.handle.report(
        const Duration(seconds: 30), const Duration(minutes: 100),
        isPlaying: true);
    await run(tester, 30, until: () => best.paused);
    expect(best.paused, isTrue);
    // ...then that source dies.
    unawaited(first.onSourceFailure('error', const Duration(seconds: 30)));
    await run(tester, 60,
        until: () => launches.last.candidate.id != first.candidate.id);
    expect(launches.last.candidate.id, isNot(first.candidate.id));
    expect(best.removed, isFalse, reason: 'not dropped with the fallback');
    expect(best.paused, isFalse, reason: 'no stuck pause');
    expect(key.currentState!.pendingUpgrade?.id, c[0].id);
    key.currentState!.handle.report(
        const Duration(seconds: 40), const Duration(minutes: 100),
        isPlaying: true);
    best.rate = 80.0 * mb;
    await run(tester, 120,
        until: () => key.currentState!.current.id == c[0].id);
    expect(key.currentState!.current.id, c[0].id);
    await end(tester);
  });

  testWidgets('leaving during the warm-up: the prewarmed next torrents go too',
      (tester) async {
    final c = <SourceCandidate>[
      torrent('Film 2160p GERMAN WEB-DL\n👤 50 💾 20 GB'),
      torrent('Film 1080p GERMAN WEB-DL\n👤 40 💾 2 GB'),
      torrent('Film 720p GERMAN WEB-DL\n👤 30 💾 1 GB'),
    ];
    final best = SimTorrent(<(String, int)>[('Film.2160p.mkv', 20480 * mb)],
        rate: 0, seeds: 0)
      ..peers = 0;
    final sim = MultiSim(<String, SimTorrent>{
      hashOf(c[0]): best,
      hashOf(c[1]): SimTorrent(<(String, int)>[('a.mkv', 2048 * mb)]),
      hashOf(c[2]): SimTorrent(<(String, int)>[('b.mkv', 1024 * mb)]),
    });
    final (rt, _, launches) = await host(tester, c, sim);
    await run(tester, 10);
    expect(launches, isEmpty, reason: 'still warming up');
    expect(sim.torrents[hashOf(c[1])]!.added, isTrue, reason: 'prewarmed');
    expect(sim.torrents[hashOf(c[1])]!.selects, isEmpty, reason: 'no payload');
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(best.removed, isTrue);
    expect(sim.torrents[hashOf(c[1])]!.removed, isTrue);
    expect(sim.torrents[hashOf(c[2])]!.removed, isTrue);
    expect(rt.prewarmed, isEmpty);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Continue Watching: the prebuffer is taken at the resume spot',
      (tester) async {
    final c = <SourceCandidate>[
      torrent('Film 1080p GERMAN WEB-DL\n👤 40 💾 2 GB'),
    ];
    final t = SimTorrent(<(String, int)>[('Film.1080p.mkv', 2048 * mb)],
        rate: 6.0 * mb);
    final sim = MultiSim(<String, SimTorrent>{hashOf(c[0]): t});
    final (_, _, _) =
        await host(tester, c, sim, startAt: const Duration(minutes: 50));
    // (The sim downloads from byte 0, so it never gets ready there.)
    await run(tester, 10, until: () => t.focuses.isNotEmpty);
    expect(t.focuses, isNotEmpty);
    expect(t.focuses.first['offset'] as int, greaterThan(500 * mb),
        reason: 'about 50 of ~100 minutes into the 2 GB file');
    await end(tester);
  });
}
