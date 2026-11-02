// 4.5.0 item 7: early decision, soft/hard deadlines, the per-title cache,
// the provider-list cache and the chooser deciding before every source has
// answered.
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/source_search.dart';
import 'package:flixquest/sources/ui/source_chooser.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

var _n = 0;
SourceCandidate torrent(String title) => SourceCandidate.addon(StremioStream(
      name: 'Torrents',
      title: title,
      infoHash: (_n++).toRadixString(16).padLeft(40, '0'),
      addonName: 'Torrents',
    ));
SourceCandidate builtIn(String q) => SourceCandidate.builtIn(
      VideoProvider(codeName: 'b$_n', fullName: 'B', content: 'all'),
      ProviderLoadResult(success: true, videoLinks: <RegularVideoLinks>[
        RegularVideoLinks(url: 'https://b/${_n++}.m3u8', quality: q),
      ]),
    );

const de = RankingPrefs(
    preferredLanguages: <String>['de', 'en'],
    originalLanguage: 'en',
    allowTorrents: true);

RankedCandidate? bestOf(List<SourceCandidate> c, RankingPrefs p) =>
    bestCandidate(rankCandidates(c, p));

GatherSnapshot snap(List<SourceCandidate> c,
        {bool complete = false, bool soft = false}) =>
    GatherSnapshot(c, const <JobStatus>[],
        complete: complete, softExpired: soft);

SourceJob job(String key, Duration after, List<SourceCandidate> Function() r) =>
    SourceJob(
        key: key,
        name: key,
        fetch: () => Future<List<SourceCandidate>>.delayed(after, r));

void main() {
  group('decideSearch', () {
    test('German 1080p torrent in a German app: decide at once', () {
      final c = <SourceCandidate>[torrent('Film German 1080p WEB\n👤 80')];
      expect(decideSearch(snap(c), bestOf(c, de), de), SearchReason.good);
    });

    test('English 4K in a German app is not enough: wait', () {
      final c = <SourceCandidate>[torrent('Film 2160p WEB\n👤 400')];
      expect(decideSearch(snap(c), bestOf(c, de), de), SearchReason.wait);
    });

    test('...until the soft deadline, then the best so far', () {
      final c = <SourceCandidate>[torrent('Film 2160p WEB\n👤 400')];
      expect(decideSearch(snap(c, soft: true), bestOf(c, de), de),
          SearchReason.soft);
    });

    test('German 720p waits for better, unless an upgrade can follow', () {
      final c = <SourceCandidate>[torrent('Film German 720p\n👤 80')];
      expect(decideSearch(snap(c), bestOf(c, de), de), SearchReason.wait);
      final b = <SourceCandidate>[builtIn('720p')];
      const en = RankingPrefs(
          preferredLanguages: <String>['en'], originalLanguage: 'en');
      expect(decideSearch(snap(b), bestOf(b, en), en), SearchReason.wait);
      expect(decideSearch(snap(b), bestOf(b, en), en, upgradeLater: true),
          SearchReason.good,
          reason: 'built-in first, the torrent upgrade comes later');
    });

    test('a cap below 1080p lowers the bar', () {
      const capped = RankingPrefs(
          preferredLanguages: <String>['en'],
          originalLanguage: 'en',
          maxHeight: 720);
      final c = <SourceCandidate>[torrent('Film 720p WEB\n👤 80')];
      expect(
          decideSearch(snap(c), bestOf(c, capped), capped), SearchReason.good);
    });

    test('a CAM never ends the wait early', () {
      final c = <SourceCandidate>[torrent('Film German 1080p HDCAM\n👤 900')];
      expect(decideSearch(snap(c), bestOf(c, de), de), SearchReason.wait);
      expect(decideSearch(snap(c, soft: true), bestOf(c, de), de),
          SearchReason.wait);
      expect(decideSearch(snap(c, complete: true), bestOf(c, de), de),
          SearchReason.complete);
    });
  });

  test('gatherer: soft deadline flags the snapshot, hard limit ends jobs', () {
    fakeAsync((fa) {
      final g = SourceGatherer(<SourceJob>[
        job('fast', const Duration(seconds: 1), () => <SourceCandidate>[]),
        SourceJob(
            key: 'never',
            name: 'never',
            fetch: () => Completer<List<SourceCandidate>>().future),
      ],
          timeout: const Duration(seconds: 8),
          softTimeout: const Duration(seconds: 4));
      final seen = <GatherSnapshot>[];
      g.updates.listen(seen.add);
      GatherSnapshot? done;
      g.run().then((s) => done = s);
      fa.elapse(const Duration(milliseconds: 3900));
      expect(g.snapshot.softExpired, isFalse);
      fa.elapse(const Duration(milliseconds: 200));
      expect(g.snapshot.softExpired, isTrue);
      expect(seen.last.softExpired, isTrue);
      expect(done, isNull);
      fa.elapse(const Duration(seconds: 4));
      expect(done?.complete, isTrue);
      expect(done!.jobs[1].state, JobState.timedOut);
    });
  });

  test('prefs: 8 s hard limit by default, the old 15 s default migrates',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'fqpro_playback_v1': '{"sourceTimeoutSeconds":15,"autoPlay":true}',
    });
    final p = PlaybackPrefs();
    await p.load();
    expect(p.sourceTimeoutSeconds, 8);
    expect(p.softTimeoutSeconds, 4);
    expect(p.autoUpgrade, isTrue);
    await p.update((p) => p.sourceTimeoutSeconds = 15);
    final q = PlaybackPrefs();
    await q.load();
    expect(q.sourceTimeoutSeconds, 15, reason: 'chosen after 4.5.0: kept');
    expect(PlaybackPrefs().sourceTimeoutSeconds, 8);
  });

  group('SourceSearchCache', () {
    late DateTime now;
    late SourceSearchCache cache;
    var made = 0;
    SearchSession make(DateTime at, {List<SourceCandidate>? result}) {
      made++;
      return SearchSession(
        key: 'k',
        gatherer: SourceGatherer(<SourceJob>[
          SourceJob(
              key: 'a',
              name: 'a',
              fetch: () async => result ?? <SourceCandidate>[builtIn('1080p')]),
        ]),
        prefetched: <String, Future<ProviderLoadResult>>{},
        ids: Future<List<String>>.value(const <String>[]),
        created: at,
        subtitles:
            Future<List<StremioSubtitle>>.value(const <StremioSubtitle>[]),
      );
    }

    setUp(() {
      now = DateTime(2026, 10, 18, 12);
      made = 0;
      cache = SourceSearchCache(now: () => now);
    });

    test('Play after the details page reuses the running search', () async {
      final a = cache.obtain('movie:1|x', make);
      now = now.add(const Duration(minutes: 3));
      final b = cache.obtain('movie:1|x', make);
      expect(identical(a, b), isTrue);
      expect(made, 1);
      expect(cache.hits, 1);
    });

    test('older than four minutes: searched again', () {
      final a = cache.obtain('movie:1|x', make);
      now = now.add(const Duration(minutes: 4, seconds: 1));
      final b = cache.obtain('movie:1|x', make);
      expect(identical(a, b), isFalse);
      expect(made, 2);
    });

    test('a search that found nothing playable is not reused', () async {
      final a = cache.obtain(
          'movie:2|x', (t) => make(t, result: const <SourceCandidate>[]));
      await a.gatherer.run();
      final b = cache.obtain('movie:2|x', make);
      expect(identical(a, b), isFalse);
    });

    test('the key covers title, episode and the sources asked', () {
      final k1 = searchKey(
          type: 'series',
          tmdbId: 1,
          season: 1,
          episode: 2,
          jobKeys: ['b', 'a']);
      final k2 = searchKey(
          type: 'series',
          tmdbId: 1,
          season: 1,
          episode: 2,
          jobKeys: ['a', 'b']);
      final k3 = searchKey(
          type: 'series',
          tmdbId: 1,
          season: 1,
          episode: 3,
          jobKeys: ['a', 'b']);
      final k4 = searchKey(
          type: 'series', tmdbId: 1, season: 1, episode: 2, jobKeys: ['a']);
      expect(k1, k2);
      expect(k1, isNot(k3));
      expect(k1, isNot(k4));
    });
  });

  test('ProviderListCache: shared for ten minutes, failures not kept',
      () async {
    var now = DateTime(2026);
    final c = ProviderListCache(now: () => now);
    var calls = 0;
    Future<List<VideoProvider>> load() async {
      calls++;
      return <VideoProvider>[VideoProvider.directVixSrc];
    }

    await c.get(load);
    await c.get(load);
    expect(calls, 1);
    now = now.add(const Duration(minutes: 11));
    await c.get(load);
    expect(calls, 2);
    c.clear();
    await expectLater(
        c.get(() async => throw Exception('down')), throwsException);
    await c.get(load);
    expect(calls, 3);
  });

  testWidgets('chooser starts the countdown on a good match, not at the end',
      (tester) async {
    final updates = StreamController<GatherSnapshot>();
    SourceChoice? got;
    SourceChooserState? state;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SourceChooser(
      initial: snap(<SourceCandidate>[torrent('Film 2160p WEB\n👤 400')]),
      updates: updates.stream,
      prefs: de,
      title: 'Film',
      countdownSeconds: 2,
      onChoice: (c) => got = c,
    ))));
    await tester.pump();
    state = tester.state<SourceChooserState>(find.byType(SourceChooser));
    expect(state.remaining, isNull, reason: 'English only: still waiting');
    updates.add(snap(<SourceCandidate>[
      torrent('Film 2160p WEB\n👤 400'),
      torrent('Film German DL 1080p BluRay\n👤 150'),
    ]));
    await tester.pump();
    expect(state.remaining, 2);
    expect(state.decidedBy, SearchReason.good);
    await tester.pump(const Duration(seconds: 2));
    expect(got?.chosen?.candidate.detail, contains('German'));
    await updates.close();
  });
}
