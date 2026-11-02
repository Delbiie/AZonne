// The Play flow's screens: the source chooser (countdown, Choose another,
// progressive results), the playback host (fallback, torrent buffering with
// a fake engine, cleanup, the one-time notice) and Settings › Sources &
// torrents. Goldens are copied to /workspace/screens/v4 when updated.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/smart_playback_host.dart';
import 'package:flixquest/sources/ui/source_chooser.dart';
import 'package:flixquest/sources/ui/sources_settings_screen.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/torrent_runtime.dart';
import 'package:flixquest/torrent/torrent_session.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flixquest/mobile/widgets/settings_kit.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

var _n = 0;
String _hash() => (++_n).toRadixString(16).padLeft(40, 'a');

SourceCandidate torrent(String title, {String addon = 'Torrentio'}) =>
    SourceCandidate.addon(StremioStream(
      name: '$addon\n${RegExp(r'\d{3,4}p').firstMatch(title)?.group(0) ?? ''}',
      title: title,
      infoHash: _hash(),
      fileIdx: 0,
      addonName: addon,
      sources: const <String>['tracker:udp://tracker.example:1337/announce'],
    ))
      ..order = _n;

SourceCandidate direct(String title, {String addon = 'Direct'}) =>
    SourceCandidate.addon(StremioStream(
      name: addon,
      title: title,
      url: 'https://cdn.example/${++_n}.mp4',
      addonName: addon,
    ))
      ..order = _n;

SourceCandidate builtIn(String code, String name, List<String> qualities) =>
    SourceCandidate.builtIn(
      VideoProvider(codeName: code, fullName: name, content: 'all'),
      ProviderLoadResult(success: true, videoLinks: <RegularVideoLinks>[
        for (final q in qualities)
          RegularVideoLinks(
              url: 'https://$code.example/$q.m3u8', quality: q, isM3U8: true),
      ]),
      order: ++_n,
    );

SourceJob job(String key, String name) => SourceJob(
    key: key, name: name, fetch: () async => const <SourceCandidate>[]);

GatherSnapshot snap(List<SourceCandidate> c,
        {bool complete = true, List<JobStatus>? jobs}) =>
    GatherSnapshot(
      c,
      jobs ??
          <JobStatus>[
            JobStatus(job('builtin:a', 'Server A'), JobState.done, count: 1),
            JobStatus(job('addon:torrentio', 'Torrentio'), JobState.done,
                count: c.length - 1),
            JobStatus(job('addon:slow', 'Slow add-on'), JobState.timedOut,
                error: 'No answer in 15 s'),
          ],
      complete: complete,
    );

List<SourceCandidate> sample() => <SourceCandidate>[
      torrent(
          'Big Buck Bunny 2008 1080p BluRay x264\n👤 120 💾 1.2 GB ⚙️ ThePirateBay'),
      torrent(
          'Big Buck Bunny 2008 2160p WEB-DL HEVC HDR\n👤 45 💾 8.1 GB ⚙️ YTS'),
      torrent('Big Buck Bunny 2008 HDCAM 1080p\n👤 900 💾 1.5 GB'),
      direct('Big Buck Bunny 720p WEB-DL', addon: 'Public Domain Movies'),
      torrent('Big Buck Bunny 2008 720p WEBRip\n👤 1 💾 600 MB'),
      builtIn('flixhq', 'FlixHQ', <String>['1080p', '720p']),
    ];

const prefsNoCaps = RankingPrefs(
    capabilities: DeviceCapabilities(hevc: true, hdr10: true, maxHeight: 2160));

// --- fonts, app, screenshots ------------------------------------------------

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(Future<ByteData>.value(
          ByteData.view(File(f).readAsBytesSync().buffer)));
    }
    await loader.load();
  }

  await load('Roboto', <String>['assets/fonts/Figtree/Figtree-Medium.ttf']);
  await load('FigtreeBold', <String>['assets/fonts/Figtree/Figtree-Bold.ttf']);
  await load(
      'FigtreeSB', <String>['assets/fonts/Figtree/Figtree-SemiBold.ttf']);
  await load('Figtree', <String>['assets/fonts/Figtree/Figtree-Regular.ttf']);
  final root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable)
          .parent
          .parent
          .parent
          .parent
          .parent
          .parent
          .path;
  final icons = File(
      '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) await load('MaterialIcons', <String>[icons.path]);
}

Widget app(Widget home) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFFF57C00),
        fontFamily: 'Roboto',
      ),
      home: home,
    );

Widget sheet(Widget chooser) => Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: Material(
          elevation: 8,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: chooser,
        ),
      ),
    );

Future<void> phone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

Future<void> shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  final f = File('test/sources/goldens/$name.png');
  if (f.existsSync() && Directory('/workspace/screens/v4').existsSync()) {
    f.copySync('/workspace/screens/v4/$name.png');
  }
}

// --- fake engine -------------------------------------------------------------

class FakeNative implements TorrentNative {
  int starts = 0, stops = 0;
  @override
  ({int port, String token}) start(String configJson) {
    starts++;
    return (port: 1, token: 'tok');
  }

  @override
  void stop() => stops++;
}

/// Answers the engine's HTTP API: metadata on the 2nd poll, then the start
/// buffer fills 25% per poll.
class FakeEngineHttp {
  final List<String> calls = <String>[];
  final Map<String, int> polls = <String, int>{};
  final Set<String> removed = <String>{};
  bool neverReady = false;

  Map<String, Object?> status(String id) {
    final n = polls[id] ?? 0;
    final info = n >= 1;
    final pct = neverReady ? 40.0 : (n - 1).clamp(0, 4) * 25.0;
    return <String, Object?>{
      'id': id,
      'name': 'Big Buck Bunny',
      'hasInfo': info,
      'file': info ? 'Big Buck Bunny.mp4' : '',
      'fileSize': info ? 276134947 : 0,
      'startBytes': 6 << 20,
      'startReady': (pct / 100 * (6 << 20)).round(),
      'bufferPercent': pct,
      'ready': pct >= 100,
      'peers': info ? 14 : 2,
      'seeds': info ? 9 : 0,
      'downSpeed': 3.4 * 1024 * 1024,
      'streamPath': '/tok/stream/$id',
    };
  }

  late final http.Client client = MockClient((req) async {
    final p = req.url.path;
    calls.add('${req.method} $p');
    if (p == '/tok/api/add') {
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      final id = b['infoHash'] as String;
      return http.Response(jsonEncode(status(id)), 200);
    }
    if (p.startsWith('/tok/api/status/')) {
      final id = p.split('/').last;
      polls[id] = (polls[id] ?? 0) + 1;
      return http.Response(jsonEncode(status(id)), 200);
    }
    if (req.method == 'DELETE' && p.startsWith('/tok/api/torrent/')) {
      removed.add(p.split('/').last);
      return http.Response('{}', 200);
    }
    return http.Response('{"error":"not found"}', 404);
  });
}

class FakeRuntime extends TorrentRuntime {
  FakeRuntime(this.e, {this.cache = 0})
      : super(cacheDirOverride: '/nonexistent');
  final TorrentEngine e;
  int cache;
  int cleared = 0;
  final List<TorrentSession> opened = <TorrentSession>[];
  final List<TorrentSession> closed = <TorrentSession>[];

  @override
  Future<TorrentEngine> engine(PlaybackPrefs p) async => e;

  @override
  Future<TorrentSession> open(StremioStream s, PlaybackPrefs p) async {
    final reason = await blockedReason(p);
    if (reason != null) throw TorrentUnavailableException(reason);
    final session = TorrentSession(
      e,
      TorrentRequest(
          infoHash: s.infoHash, fileIdx: s.fileIdx, sources: s.sources),
      pollEvery: const Duration(milliseconds: 500),
    );
    opened.add(session);
    return session;
  }

  @override
  Future<void> close(TorrentSession s, {bool? keep}) async {
    closed.add(s);
    await s.stop(keep: keep);
  }

  @override
  Future<int> cacheSize(PlaybackPrefs p) async => cache;

  @override
  Future<int> clearCache(PlaybackPrefs p) async {
    cleared++;
    final n = cache;
    cache = 0;
    return n;
  }
}

/// Stands in for PlayerOne.
class FakePlayer extends StatelessWidget {
  const FakePlayer(this.launch, {super.key});
  final PlayerLaunch launch;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
            Text('PLAYING ${launch.candidate.originName} #${launch.attempt}'),
            Text('URL ${launch.url}'),
            TextButton(
              key: const ValueKey<String>('fail'),
              onPressed: () => launch.onSourceFailure(
                  'stalled', const Duration(seconds: 42)),
              child: const Text('fail'),
            ),
          ]),
        ),
      );
}

void main() {
  setUpAll(_loadFonts);
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('SourceChooser', () {
    testWidgets('counts down and auto-plays the best source', (tester) async {
      await phone(tester);
      SourceChoice? got;
      await tester.pumpWidget(app(sheet(SourceChooser(
        initial: snap(sample()),
        prefs: prefsNoCaps,
        title: 'Big Buck Bunny (2008)',
        onChoice: (c) => got = c,
      ))));
      await tester.pump();
      expect(find.text('Playing in 5'), findsOneWidget);
      expect(
          find.textContaining('7 streams from 2 of 3 sources'), findsNothing);
      expect(find.text('6 streams from 2 of 3 sources'), findsOneWidget);
      await shot(tester, 'chooser_countdown');
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Playing in 4'), findsOneWidget);
      expect(got, isNull);
      await tester.pump(const Duration(seconds: 4));
      expect(got, isNotNull);
      // 4.4.0: AZonne's own 1080p stream beats the 4K torrent.
      expect(got!.chosen!.candidate.quality.height, 1080);
      expect(got!.chosen!.candidate.origin, CandidateOrigin.builtIn);
      expect(got!.ranked.length, 6);
    });

    testWidgets(
        'Choose another stops the countdown and lists every source in order',
        (tester) async {
      await phone(tester);
      SourceChoice? got;
      final cands = sample();
      await tester.pumpWidget(app(sheet(SourceChooser(
        initial: snap(cands),
        prefs: prefsNoCaps,
        title: 'Big Buck Bunny (2008)',
        onChoice: (c) => got = c,
      ))));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('choose-another')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 8));
      expect(got, isNull, reason: 'no auto-play once the list is open');
      final tiles = tester
          .widgetList(find.byWidgetPredicate((w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('cand-')))
          .map((t) => (t.key! as ValueKey<String>).value.substring(5))
          .toList();
      final expected = rankCandidates(cands, prefsNoCaps)
          .map((r) => r.candidate.id)
          .toList();
      expect(tiles, expected);
      // Built-in 1080p first, then 2160p; CAM and the 1-seeder torrent last.
      expect(tiles.first, cands[5].id);
      expect(tiles[1], cands[1].id);
      expect(tiles.sublist(tiles.length - 2).toSet(),
          <String>{cands[2].id, cands[4].id});
      expect(find.textContaining('Cinema recording (CAM/TS)'), findsOneWidget);
      expect(find.text('Slow add-on'), findsOneWidget);
      await shot(tester, 'chooser_list');
      await tester.tap(find.byKey(ValueKey<String>('cand-${cands[3].id}')));
      await tester.pump();
      expect(got!.chosen!.candidate.id, cands[3].id);
    });

    testWidgets(
        'results arrive progressively; the countdown waits for all sources',
        (tester) async {
      await phone(tester);
      final updates = StreamController<GatherSnapshot>();
      addTearDown(updates.close);
      SourceChoice? got;
      final a = builtIn('flixhq', 'FlixHQ', <String>['720p']);
      final b = torrent('Film 1080p WEB-DL\n👤 80');
      final jA = job('builtin:flixhq', 'FlixHQ'),
          jB = job('addon:torrentio', 'Torrentio');
      await tester.pumpWidget(app(sheet(SourceChooser(
        initial: GatherSnapshot(const <SourceCandidate>[], <JobStatus>[
          JobStatus(jA, JobState.loading),
          JobStatus(jB, JobState.loading),
        ]),
        updates: updates.stream,
        prefs: prefsNoCaps,
        title: 'Film',
        countdownSeconds: 2,
        onChoice: (c) => got = c,
      ))));
      await tester.pump();
      expect(find.text('Searching 0 of 2 sources · 0 streams found'),
          findsOneWidget);
      updates.add(GatherSnapshot(<SourceCandidate>[
        a
      ], <JobStatus>[
        JobStatus(jA, JobState.done, count: 1),
        JobStatus(jB, JobState.loading),
      ]));
      await tester.pump();
      expect(find.text('Searching 1 of 2 sources · 1 streams found'),
          findsOneWidget);
      expect(find.text('Play now'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(got, isNull);
      updates.add(GatherSnapshot(<SourceCandidate>[
        a,
        b
      ], <JobStatus>[
        JobStatus(jA, JobState.done, count: 1),
        JobStatus(jB, JobState.done, count: 1),
      ], complete: true));
      await tester.pump();
      expect(find.text('Playing in 2'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(got!.chosen!.candidate.id, b.id,
          reason: '1080p torrent beats 720p');
    });

    testWidgets('nothing playable: returns no choice', (tester) async {
      SourceChoice? got;
      await tester.pumpWidget(app(sheet(SourceChooser(
        initial: snap(<SourceCandidate>[
          SourceCandidate.addon(const StremioStream(
              name: 'Trailer', ytId: 'abc', addonName: 'X')),
        ]),
        prefs: prefsNoCaps,
        title: 'Film',
        onChoice: (c) => got = c,
      ))));
      await tester.pump();
      expect(got, isNotNull);
      expect(got!.chosen, isNull);
    });

    testWidgets('auto-play off opens the list and never picks by itself',
        (tester) async {
      SourceChoice? got;
      await tester.pumpWidget(app(sheet(SourceChooser(
        initial: snap(sample()),
        prefs: prefsNoCaps,
        title: 'Film',
        autoPlay: false,
        onChoice: (c) => got = c,
      ))));
      await tester.pump(const Duration(seconds: 10));
      expect(got, isNull);
      expect(
          find.byKey(const ValueKey<String>('choose-another')), findsNothing);
    });
  });

  group('SmartPlaybackHost', () {
    late PlaybackPrefs prefs;
    setUp(() {
      prefs = PlaybackPrefs()..resetForTest();
    });

    SourceChoice choiceOf(List<SourceCandidate> c) {
      final ranked = rankCandidates(c, prefsNoCaps);
      return SourceChoice(bestCandidate(ranked), ranked, prefs: prefsNoCaps);
    }

    testWidgets(
        'falls back to the next source when the player fails, then reports',
        (tester) async {
      final c = <SourceCandidate>[
        direct('Film 1080p WEB-DL', addon: 'Alpha'),
        direct('Film 720p WEB-DL', addon: 'Beta'),
      ];
      final launches = <PlayerLaunch>[];
      await tester.pumpWidget(app(SmartPlaybackHost(
        choice: choiceOf(c),
        title: 'Film',
        prefs: prefs,
        runtime: FakeRuntime(TorrentEngine(FakeNative())),
        builder: (_, l) {
          launches.add(l);
          return FakePlayer(l);
        },
      )));
      await tester.pump();
      expect(find.text('PLAYING Alpha #0'), findsOneWidget);
      expect(find.text('URL ${c[0].stream!.url}'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('fail')));
      await tester.pump();
      await tester.pump();
      expect(find.text('PLAYING Beta #1'), findsOneWidget);
      expect(launches.last.resumeAt, const Duration(seconds: 42));
      expect(find.textContaining('Alpha did not play (stalled). Trying Beta'),
          findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('fail')));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('No other source worked'), findsOneWidget);
      expect(find.text('Choose another'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets(
        'repeated buffering switches to a lighter stream at the same spot',
        (tester) async {
      final c = <SourceCandidate>[
        direct('Film 2160p WEB-DL', addon: 'Alpha'),
        direct('Film 2160p WEBRip', addon: 'Beta'),
        direct('Film 720p WEB-DL', addon: 'Gamma'),
      ];
      final launches = <PlayerLaunch>[];
      await tester.pumpWidget(app(SmartPlaybackHost(
        choice: choiceOf(c),
        title: 'Film',
        prefs: prefs,
        runtime: FakeRuntime(TorrentEngine(FakeNative())),
        builder: (_, l) {
          launches.add(l);
          return FakePlayer(l);
        },
      )));
      await tester.pump();
      expect(find.text('PLAYING Alpha #0'), findsOneWidget);
      final taken = launches.last.onSourceFailure(
          'Buffering repeatedly (3 times in 2 min)',
          const Duration(minutes: 31));
      await tester.pump();
      await tester.pump();
      expect(await taken, isTrue);
      // Beta is as heavy as Alpha: skipped for the 720p one.
      expect(find.text('PLAYING Gamma #1'), findsOneWidget);
      expect(launches.last.resumeAt, const Duration(minutes: 31));
      expect(find.textContaining('kept buffering. Switching to a lighter 720p'),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets(
        'torrent: notice once, buffering stats, plays the engine URL, cleans up',
        (tester) async {
      await phone(tester);
      final fake = FakeEngineHttp();
      final engine = TorrentEngine(FakeNative(), client: fake.client);
      await tester.runAsync(() => engine.ensureStarted(
          const TorrentEngineConfig(cacheDir: '.dart_tool/fqt-test')));
      final rt = FakeRuntime(engine);
      final t =
          torrent('Big Buck Bunny 2008 1080p BluRay x264\n👤 120 💾 263 MB');
      final ih = t.stream!.infoHash!;
      await tester.pumpWidget(app(SmartPlaybackHost(
        choice: choiceOf(<SourceCandidate>[t]),
        title: 'Big Buck Bunny (2008)',
        prefs: prefs,
        runtime: rt,
        builder: (_, l) => FakePlayer(l),
      )));
      await tester.pump();
      expect(find.textContaining('responsible for what you stream'),
          findsOneWidget);
      await tester
          .tap(find.byKey(const ValueKey<String>('torrent-notice-accept')));
      await tester.pump();
      await tester.pump();
      expect(prefs.torrentNoticeAccepted, isTrue);
      expect(fake.calls.first, 'POST /tok/api/add');
      await tester.pump(); // metadata
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      // 4.7.0 item T: the pre-flight speed check runs first; 4.7.5 W:
      // it reads as a warm-up, never "too slow" while waiting.
      expect(find.textContaining('Gaining speed… 14 peers, 3.4 MB/s'),
          findsOneWidget);
      expect(find.text('14 peers · 9 seeds'), findsOneWidget);
      expect(find.text('3.4 MB/s'), findsOneWidget);
      expect(find.text('Big Buck Bunny.mp4'), findsOneWidget);
      await shot(tester, 'torrent_buffering');
      // Healthy (3.4 MB/s vs. a 1080p file) after the 5 s minimum.
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      await tester.pump();
      expect(
          find.text('URL http://127.0.0.1:1/tok/stream/$ih'), findsOneWidget);
      expect(find.text('PLAYING Torrentio #0'), findsOneWidget);
      // Leaving playback stops the torrent and deletes its data.
      await tester.pumpWidget(app(const SizedBox()));
      await tester.pump();
      expect(rt.closed, hasLength(1));
      expect(fake.removed, <String>{ih});
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('notice accepted earlier is not shown again', (tester) async {
      await prefs.update((p) => p.torrentNoticeAccepted = true);
      final fake = FakeEngineHttp();
      final engine = TorrentEngine(FakeNative(), client: fake.client);
      await tester.runAsync(() => engine.ensureStarted(
          const TorrentEngineConfig(cacheDir: '.dart_tool/fqt-test')));
      await tester.pumpWidget(app(SmartPlaybackHost(
        choice: choiceOf(<SourceCandidate>[torrent('Film 1080p\n👤 50')]),
        title: 'Film',
        prefs: prefs,
        runtime: FakeRuntime(engine),
        builder: (_, l) => FakePlayer(l),
      )));
      await tester.pump();
      expect(find.byKey(const ValueKey<String>('torrent-notice-accept')),
          findsNothing);
      expect(fake.calls, contains('POST /tok/api/add'));
      await tester.pumpWidget(app(const SizedBox()));
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('declining the notice skips torrents to a direct source',
        (tester) async {
      final fake = FakeEngineHttp();
      final engine = TorrentEngine(FakeNative(), client: fake.client);
      await tester.runAsync(() => engine.ensureStarted(
          const TorrentEngineConfig(cacheDir: '.dart_tool/fqt-test')));
      final c = <SourceCandidate>[
        torrent('Film 2160p WEB-DL\n👤 50'),
        torrent('Film 1080p WEB-DL\n👤 50'),
        direct('Film 720p WEB-DL', addon: 'Direct'),
      ];
      await tester.pumpWidget(app(SmartPlaybackHost(
        choice: choiceOf(c),
        title: 'Film',
        prefs: prefs,
        runtime: FakeRuntime(engine),
        builder: (_, l) => FakePlayer(l),
      )));
      await tester.pump();
      await tester.tap(find.text('Not now'));
      await tester.pump();
      await tester.pump();
      expect(find.text('PLAYING Direct #1'), findsOneWidget);
      expect(fake.calls, isEmpty);
      expect(prefs.torrentNoticeAccepted, isFalse);
    });

    testWidgets(
        'Wi-Fi only on mobile data / torrents off: moves to the next source',
        (tester) async {
      await prefs.update((p) {
        p.torrentNoticeAccepted = true;
        p.torrentsEnabled = false;
      });
      final c = <SourceCandidate>[
        torrent('Film 2160p WEB-DL\n👤 50'),
        direct('Film 720p WEB-DL', addon: 'Direct'),
      ];
      await tester.pumpWidget(app(SmartPlaybackHost(
        choice: choiceOf(c),
        title: 'Film',
        prefs: prefs,
        runtime: FakeRuntime(TorrentEngine(FakeNative())),
        builder: (_, l) => FakePlayer(l),
      )));
      await tester.pump();
      await tester.pump();
      expect(find.text('PLAYING Direct #1'), findsOneWidget);
      expect(find.textContaining('Torrent streaming is off'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('"Try another source" while buffering', (tester) async {
      await prefs.update((p) => p.torrentNoticeAccepted = true);
      final fake = FakeEngineHttp()..neverReady = true;
      final engine = TorrentEngine(FakeNative(), client: fake.client);
      await tester.runAsync(() => engine.ensureStarted(
          const TorrentEngineConfig(cacheDir: '.dart_tool/fqt-test')));
      final rt = FakeRuntime(engine);
      final c = <SourceCandidate>[
        torrent('Film 1080p WEB-DL\n👤 50'),
        builtIn('flixhq', 'FlixHQ', <String>['720p']),
      ];
      await tester.pumpWidget(app(SmartPlaybackHost(
        choice: choiceOf(c),
        title: 'Film',
        prefs: prefs,
        runtime: rt,
        builder: (_, l) => FakePlayer(l),
      )));
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('Buffering 40%'), findsOneWidget);
      await tester.tap(find.text('Try another source'));
      // MockClient's response completes on the real event loop.
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('PLAYING FlixHQ #1'), findsOneWidget);
      expect(find.text('URL null'), findsOneWidget,
          reason: 'built-in links travel in the result');
      expect(fake.removed, hasLength(1));
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('PLAYING FlixHQ #1'), findsOneWidget,
          reason: 'the skipped session must not advance again');
    });
  });

  group('Settings › Sources & torrents', () {
    testWidgets('shows every setting and saves changes', (tester) async {
      await phone(tester);
      final prefs = PlaybackPrefs()..resetForTest();
      final rt = FakeRuntime(TorrentEngine(FakeNative()), cache: 734003200);
      await tester
          .pumpWidget(app(SourcesSettingsScreen(prefs: prefs, runtime: rt)));
      await tester.pump();
      await tester.pump();
      expect(find.text('Auto-play the best source'), findsOneWidget);
      expect(find.text('Highest quality on mobile data'), findsOneWidget);
      expect(find.text('1080p'), findsOneWidget);
      await shot(tester, 'sources_settings');

      await tester.tap(find.byKey(const ValueKey<String>('pref-autoplay')));
      await tester.pump();
      expect(prefs.autoPlay, isFalse);
      final saved = jsonDecode((await SharedPreferences.getInstance())
          .getString('fqpro_playback_v1')!) as Map<String, dynamic>;
      expect(saved['autoPlay'], false);

      await tester.tap(find.byKey(const ValueKey<String>('pref-mobile-cap')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('720p').last);
      await tester.pumpAndSettle();
      expect(prefs.maxHeightOnMobileData, 720);

      await tester.scrollUntilVisible(
          find.byKey(const ValueKey<String>('pref-wifi-only')), 200,
          scrollable: find.byType(Scrollable).first);
      await tester
          .ensureVisible(find.byKey(const ValueKey<String>('pref-wifi-only')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('pref-wifi-only')));
      await tester.pump();
      expect(prefs.wifiOnly, isTrue);
      expect(
          tester
              .widget<SwitchRow>(
                  find.byKey(const ValueKey<String>('pref-wifi-only')))
              .value,
          isTrue);
      await tester.scrollUntilVisible(
          find.byKey(const ValueKey<String>('pref-seed')), 200,
          scrollable: find.byType(Scrollable).first);
      await tester
          .ensureVisible(find.byKey(const ValueKey<String>('pref-seed')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('pref-seed')));
      await tester.pump();
      expect(prefs.seedAfterFinish, isTrue);

      await tester.scrollUntilVisible(
          find.byKey(const ValueKey<String>('pref-clear')), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('In use: 700 MB'), findsOneWidget);
      await tester.pumpAndSettle();
      await shot(tester, 'sources_settings_torrents');
      await tester.tap(find.byKey(const ValueKey<String>('pref-clear')));
      await tester.pumpAndSettle();
      if (find.text('Clear').evaluate().isNotEmpty) {
        await tester.tap(find.text('Clear').last);
        await tester.pumpAndSettle();
      }
      expect(rt.cleared, 1);
      expect(find.text('In use: 0 B'), findsOneWidget);
    });

    test('startup cleanup clears leftovers only with "Clear after watching"',
        () async {
      final dir = Directory.systemTemp.createTempSync('fqtclean');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      File('${dir.path}/${'d' * 40}/movie.mkv')
        ..createSync(recursive: true)
        ..writeAsBytesSync(List<int>.filled(1000, 7));
      final rt = TorrentRuntime(cacheDirOverride: dir.path);
      final keep = PlaybackPrefs()
        ..resetForTest()
        ..autoClearCache = false;
      expect(await rt.startupCleanup(keep), 0);
      expect(await rt.cacheSize(keep), 1000);
      final clear = PlaybackPrefs()..resetForTest();
      expect(clear.autoClearCache, isTrue);
      expect(await rt.startupCleanup(clear), 1000);
      expect(await rt.cacheSize(clear), 0);
    });

    test('prefs survive a restart and map onto the engine config', () async {
      final a = PlaybackPrefs()..resetForTest();
      await a.update((p) {
        p.uploadLimitKBs = 0;
        p.seedAfterFinish = false;
        p.maxConnections = 30;
        p.cacheMaxMb = 2048;
        p.preferredLanguages = <String>['de', 'en'];
        p.maxHeight = 1080;
        p.maxHeightOnMobileData = 720;
      });
      final b = PlaybackPrefs();
      await b.load();
      expect(b.toJson(), a.toJson());
      expect(b.capFor(mobileData: true), 720);
      expect(b.capFor(mobileData: false), 1080);
      final cfg = await TorrentRuntime(cacheDirOverride: '/tmp/x').configFor(b);
      expect(cfg.cacheMaxBytes, 2048 * 1024 * 1024);
      expect(cfg.maxConnsPerTorrent, 30);
      expect(cfg.seedAfterComplete, isFalse);
      final unlimited = PlaybackPrefs()
        ..resetForTest()
        ..uploadLimitKBs = -1;
      expect(
          (await TorrentRuntime(cacheDirOverride: '/tmp/x')
                  .configFor(unlimited))
              .uploadLimit,
          -1);
    });
  });
}
