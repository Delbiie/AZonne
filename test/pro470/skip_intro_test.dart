// 4.7.0 item I: skip intro / credits for series and movies.
import 'dart:convert';

import 'package:flixquest/services/introdb_service.dart';
import 'package:flixquest/skip/skip_segments.dart';
import 'package:flixquest/sources/language_policy.dart' show AppLanguage;
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/ui/sources_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../sources/smart_play_ui_test.dart' show app;

const min = 60 * 1000;
const ep = 45 * min; // a 45 min episode
const movie = 120 * min;

IntroDbSegment seg(IntroDbSegmentType t, int a, int? b,
        [String src = 'introdb']) =>
    IntroDbSegment(type: t, startMs: a, endMs: b, source: src);

/// IntroDB / ani.zip / AniSkip, by host; counts requests.
class FakeNet {
  final Map<String, http.Response Function(Uri)> routes = {};
  final List<Uri> calls = [];
  bool down = false;
  late final client = MockClient((r) async {
    calls.add(r.url);
    if (down) throw http.ClientException('offline');
    final f = routes[r.url.host];
    return f == null ? http.Response('', 404) : f(r.url);
  });
  int hits(String host) => calls.where((u) => u.host == host).length;
}

http.Response introDb(
        {List<List<int?>> intro = const [],
        List<List<int?>> credits = const []}) =>
    http.Response(
        jsonEncode({
          'intro': [
            for (final r in intro) {'start_ms': r[0], 'end_ms': r[1]}
          ],
          'credits': [
            for (final r in credits) {'start_ms': r[0], 'end_ms': r[1]}
          ],
        }),
        200);

SegmentResolver resolver(FakeNet net, {DateTime Function()? now}) =>
    SegmentResolver(
      introDb: IntroDbService(client: net.client),
      aniSkip: AniSkipSource(client: net.client),
      store: SkipStore(now: now ?? DateTime.now),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('validation', () {
    test('clamps to the duration and keeps plausible ranges', () {
      final out = validateSegments([
        seg(IntroDbSegmentType.intro, -500, 90000),
        seg(IntroDbSegmentType.credits, 43 * min, 50 * min),
      ], ep);
      expect(out, hasLength(2));
      expect(out.first.startMs, 0);
      expect(out.last.endMs, ep);
    });

    test('drops garbage: no end, wrong half, too short, too long, past end',
        () {
      final out = validateSegments([
        seg(IntroDbSegmentType.intro, 1000, null), // where to?
        seg(IntroDbSegmentType.intro, 30 * min, 31 * min), // second half
        seg(IntroDbSegmentType.credits, 5 * min, 6 * min), // first half
        seg(IntroDbSegmentType.recap, 0, 2000), // 2 s
        seg(IntroDbSegmentType.intro, 0, 15 * min), // 15 min "intro"
        seg(IntroDbSegmentType.credits, 50 * min, 52 * min), // other cut
      ], ep);
      expect(out, isEmpty);
    });

    test('unknown duration trusts nothing', () {
      expect(validateSegments([seg(IntroDbSegmentType.intro, 0, 60000)], 0),
          isEmpty);
    });

    test('open-ended credits run to the end', () {
      final out = validateSegments(
          [seg(IntroDbSegmentType.credits, 42 * min, null)], ep);
      expect(out.single.endMs, ep);
    });
  });

  group('chapters', () {
    test('named chapters become ranges until the next chapter', () {
      final out = segmentsFromChapters(const [
        SkipChapter('Prologue', 0),
        SkipChapter('Opening', 90 * 1000),
        SkipChapter('Episode', 180 * 1000),
        SkipChapter('Ending', 43 * min),
      ], ep);
      expect(out.map((s) => s.type), [
        IntroDbSegmentType.intro,
        IntroDbSegmentType.credits,
      ]);
      expect(out.first.startMs, 90000);
      expect(out.first.endMs, 180000);
      expect(out.last.endMs, ep);
      expect(out.first.source, 'chapters');
    });

    test('German names: Vorspann, Rückblick, Abspann', () {
      final out = segmentsFromChapters(const [
        SkipChapter('Rückblick', 0),
        SkipChapter('Vorspann', 40000),
        SkipChapter('Kapitel 1', 100000),
        SkipChapter('Abspann', 44 * min),
      ], ep);
      expect(out.map((s) => s.type), [
        IntroDbSegmentType.recap,
        IntroDbSegmentType.intro,
        IntroDbSegmentType.credits,
      ]);
    });

    test('movie credits estimate: last 4 %, only for feature length', () {
      final e = estimateMovieCredits(movie)!;
      expect(e.endMs, movie);
      expect(movie - e.startMs, (movie * .04).round());
      expect(e.source, 'estimate');
      expect(estimateMovieCredits(22 * min), isNull);
    });
  });

  group('AniSkip', () {
    test('MAL id via ani.zip, op/ed mapped, other cuts dropped', () async {
      final net = FakeNet();
      net.routes['api.ani.zip'] = (_) => http.Response(
          jsonEncode({
            'mappings': {'mal_id': 21},
            'episodes': {
              '13': {'seasonNumber': 2, 'episodeNumber': 1},
            },
          }),
          200);
      net.routes['api.aniskip.com'] = (u) {
        expect(u.path, '/v2/skip-times/21/13');
        return http.Response(
            jsonEncode({
              'found': true,
              'results': [
                {
                  'interval': {'startTime': 60.5, 'endTime': 150.0},
                  'skipType': 'op',
                  'episodeLength': 1420.0
                },
                {
                  'interval': {'startTime': 1300.0, 'endTime': 1390.0},
                  'skipType': 'ed',
                  'episodeLength': 1421.0
                },
                {
                  'interval': {'startTime': 10.0, 'endTime': 90.0},
                  'skipType': 'op',
                  'episodeLength': 1500.0 // another cut
                },
              ],
            }),
            200);
      };
      final out = await AniSkipSource(client: net.client)
          .fetch(const SkipKey.episode(9, 2, 1, isAnime: true), 1420 * 1000);
      expect(out.map((s) => s.type),
          [IntroDbSegmentType.intro, IntroDbSegmentType.credits]);
      expect(out.first.startMs, 60500);
      expect(out.first.source, 'aniskip');
    });
  });

  group('resolver', () {
    const key = SkipKey.episode(1399, 1, 2);

    test('IntroDB first, then cached (no second request)', () async {
      final net = FakeNet()
        ..routes['api.theintrodb.org'] = (_) => introDb(intro: [
              [5000, 106000]
            ], credits: [
              [42 * min, null]
            ]);
      final r = resolver(net);
      final a = await r.resolve(key, ep);
      expect(a.map((s) => s.type),
          [IntroDbSegmentType.intro, IntroDbSegmentType.credits]);
      final b = await r.resolve(key, ep);
      expect(b, a);
      expect(net.hits('api.theintrodb.org'), 1);
    });

    test('network errors are not cached and never throw', () async {
      final net = FakeNet()..down = true;
      final r = resolver(net);
      expect(await r.resolve(key, ep), isEmpty);
      net.down = false;
      net.routes['api.theintrodb.org'] = (_) => introDb(intro: [
            [5000, 60000]
          ]);
      expect(await r.resolve(key, ep), hasLength(1));
    });

    test('no data is cached for a day', () async {
      var now = DateTime(2026, 10, 1);
      final net = FakeNet();
      final r = resolver(net, now: () => now);
      await r.resolve(key, ep);
      await r.resolve(key, ep);
      expect(net.hits('api.theintrodb.org'), 1);
      now = now.add(const Duration(days: 2));
      await r.resolve(key, ep);
      expect(net.hits('api.theintrodb.org'), 2);
    });

    test('anime without IntroDB intro: AniSkip', () async {
      final net = FakeNet()
        ..routes['api.ani.zip'] = ((_) => http.Response(
            jsonEncode({
              'mappings': {'mal_id': 5}
            }),
            200))
        ..routes['api.aniskip.com'] = (_) => http.Response(
            jsonEncode({
              'found': true,
              'results': [
                {
                  'interval': {'startTime': 30, 'endTime': 120},
                  'skipType': 'op',
                  'episodeLength': 0
                }
              ]
            }),
            200);
      final out = await resolver(net)
          .resolve(const SkipKey.episode(9, 1, 3, isAnime: true), 24 * min);
      expect(out.single.source, 'aniskip');
      // Not anime: AniSkip is not asked.
      await resolver(net).resolve(const SkipKey.episode(10, 1, 3), 24 * min);
      expect(net.hits('api.aniskip.com'), 1);
    });

    test('chapters fill what the source lacks, never mix a kind', () async {
      final net = FakeNet()
        ..routes['api.theintrodb.org'] = (_) => introDb(intro: [
              [5000, 60000]
            ]);
      final out = await resolver(net).resolve(key, ep, chapters: const [
        SkipChapter('Intro', 0),
        SkipChapter('Main', 70000),
        SkipChapter('Credits', 43 * min),
      ]);
      expect(out.map((s) => '${s.type.name}:${s.source}'),
          ['intro:introdb', 'credits:chapters']);
    });

    test('movie without data: credits estimate', () async {
      final out =
          await resolver(FakeNet()).resolve(const SkipKey.movie(603), movie);
      expect(out.single.type, IntroDbSegmentType.credits);
      expect(out.single.source, 'estimate');
    });
  });

  group('session', () {
    Future<(SkipSession, List<Duration>)> open(SkipKey key, FakeNet net,
        {bool auto = true, int dur = ep}) async {
      final seeks = <Duration>[];
      final s = SkipSession(
          key: key,
          resolver: resolver(net),
          autoSkipIntro: auto,
          seek: (to) async => seeks.add(to));
      await s.load(dur);
      return (s, seeks);
    }

    FakeNet withIntro() => FakeNet()
      ..routes['api.theintrodb.org'] = (_) => introDb(intro: [
            [5000, 95000]
          ], credits: [
            [43 * min, null]
          ]);

    test('first episode of a season: intro plays, Skip button', () async {
      final (s, seeks) =
          await open(const SkipKey.episode(1, 2, 1), withIntro());
      expect(s.autoSkips, isFalse);
      s.onPosition(const Duration(seconds: 10), const Duration(minutes: 45));
      expect(s.active?.type, IntroDbSegmentType.intro);
      expect(seeks, isEmpty);
      expect(s.skip(), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(seeks.single, const Duration(milliseconds: 95000));
    });

    test('later episodes of that season skip the intro by themselves',
        () async {
      final net = withIntro();
      await open(const SkipKey.episode(1, 2, 1), net);
      final (s, seeks) = await open(const SkipKey.episode(1, 2, 2), net);
      expect(s.autoSkips, isTrue);
      s.onPosition(const Duration(seconds: 6), const Duration(minutes: 45));
      await Future<void>.delayed(Duration.zero);
      expect(seeks.single, const Duration(milliseconds: 95000));
      expect(s.autoSkipped.value, 1);
      expect(s.active, isNull);
      // Going back to watch it: no second auto-skip, the button is there.
      s.onPosition(const Duration(seconds: 1), const Duration(minutes: 45));
      s.onPosition(const Duration(seconds: 7), const Duration(minutes: 45));
      expect(seeks, hasLength(1));
      expect(s.active?.type, IntroDbSegmentType.intro);
    });

    test('starting a season at episode 3: 3 plays it, 1 and 4 skip', () async {
      final net = withIntro();
      expect((await open(const SkipKey.episode(1, 3, 3), net)).$1.autoSkips,
          isFalse);
      expect((await open(const SkipKey.episode(1, 3, 1), net)).$1.autoSkips,
          isTrue);
      expect((await open(const SkipKey.episode(1, 3, 4), net)).$1.autoSkips,
          isTrue);
      // Re-watching the first one: plays again.
      expect((await open(const SkipKey.episode(1, 3, 3), net)).$1.autoSkips,
          isFalse);
      // Another season starts fresh.
      expect((await open(const SkipKey.episode(1, 4, 5), net)).$1.autoSkips,
          isFalse);
    });

    test('Auto-skip intro off: only the manual button', () async {
      final net = withIntro();
      await open(const SkipKey.episode(1, 2, 1), net, auto: false);
      final (s, seeks) =
          await open(const SkipKey.episode(1, 2, 2), net, auto: false);
      s.onPosition(const Duration(seconds: 10), const Duration(minutes: 45));
      expect(seeks, isEmpty);
      expect(s.active?.type, IntroDbSegmentType.intro);
    });

    test('movies never auto-skip; credits estimate ends the movie', () async {
      final (s, seeks) =
          await open(const SkipKey.movie(603), FakeNet(), dur: movie);
      expect(s.autoSkips, isFalse);
      s.onPosition(const Duration(minutes: 117), const Duration(minutes: 120));
      expect(s.creditsActive, isTrue);
      expect(s.active?.type, IntroDbSegmentType.credits);
      expect(s.skip(), isFalse); // the caller closes the player
      expect(seeks, isEmpty);
    });

    test('credits mid-episode (post-credits scene) seek to their end',
        () async {
      final net = FakeNet()
        ..routes['api.theintrodb.org'] = (_) => introDb(credits: [
              [40 * min, 43 * min]
            ]);
      final (s, seeks) = await open(const SkipKey.episode(2, 1, 1), net);
      s.onPosition(const Duration(minutes: 41), const Duration(minutes: 45));
      expect(s.creditsActive, isTrue);
      expect(s.skip(), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(seeks.single, const Duration(minutes: 43));
    });

    test('a hand-skipped intro is learned for the season', () async {
      final net = FakeNet();
      final (s1, _) = await open(const SkipKey.episode(3, 1, 1), net);
      await s1.onUserSeek(
          const Duration(seconds: 40), const Duration(seconds: 125));
      final (s2, seeks) = await open(const SkipKey.episode(3, 1, 2), net);
      expect(s2.segments.single.source, 'learned');
      s2.onPosition(const Duration(seconds: 41), const Duration(minutes: 45));
      await Future<void>.delayed(Duration.zero);
      expect(seeks.single, const Duration(seconds: 125));
    });

    test('tiny or late seeks are not learned', () async {
      final net = FakeNet();
      final (s1, _) = await open(const SkipKey.episode(4, 1, 1), net);
      await s1.onUserSeek(
          const Duration(seconds: 40), const Duration(seconds: 50));
      await s1.onUserSeek(
          const Duration(minutes: 20), const Duration(minutes: 21));
      final (s2, _) = await open(const SkipKey.episode(4, 1, 2), net);
      expect(s2.segments, isEmpty);
    });

    test('never seeks past the end', () async {
      final net = FakeNet()
        ..routes['api.theintrodb.org'] = (_) => introDb(credits: [
              [40 * min, 50 * min]
            ]);
      final (s, seeks) = await open(const SkipKey.episode(5, 1, 1), net);
      s.onPosition(const Duration(minutes: 41), const Duration(minutes: 45));
      // Clamped to the episode end: that is the end of the video.
      expect(s.active?.endMs, ep);
      expect(s.skip(), isFalse);
      expect(seeks, isEmpty);
    });
  });

  group('settings', () {
    test('defaults ON and saved', () {
      final p = PlaybackPrefs()..resetForTest();
      expect(p.autoSkipIntro, isTrue);
      expect(p.autoSkipCredits, isTrue);
    });

    for (final lang in ['en', 'de']) {
      testWidgets('Auto-skip intro toggle ($lang)', (tester) async {
        AppLanguage.current = lang;
        addTearDown(() => AppLanguage.current = 'en');
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.6;
        addTearDown(tester.view.reset);
        final prefs = PlaybackPrefs()..resetForTest();
        await tester.pumpWidget(app(SourcesSettingsScreen(prefs: prefs)));
        await tester.pump();
        final row = find.byKey(const ValueKey<String>('pref-auto-skip-intro'));
        await tester.scrollUntilVisible(row, 200,
            scrollable: find.byType(Scrollable).first);
        expect(
            find.text(lang == 'de'
                ? 'Intro automatisch überspringen'
                : 'Auto-skip intro'),
            findsOneWidget);
        await tester.ensureVisible(row);
        await tester.pump();
        await tester.tap(row);
        await tester.pump();
        expect(prefs.autoSkipIntro, isFalse);
        final credits =
            find.byKey(const ValueKey<String>('pref-auto-skip-credits'));
        await tester.ensureVisible(credits);
        await tester.pump();
        await tester.tap(credits);
        await tester.pump();
        expect(prefs.autoSkipCredits, isFalse);
      });
    }
  });
}
