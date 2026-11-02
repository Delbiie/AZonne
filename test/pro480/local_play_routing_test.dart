// 4.8.0 B5: one resolver at the play choke point (smartPick). A title or
// episode on this PC plays from every entry point without asking; its
// siblings that are not local use the normal sources.
import 'dart:io';

import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/local/local_library.dart';
import 'package:flixquest/local/local_models.dart';
import 'package:flixquest/local/local_resolver.dart';
import 'package:flixquest/local/tmdb_lookup.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/pro_device.dart';
import 'package:flixquest/sources/resume_cache.dart';
import 'package:flixquest/sources/smart_play.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/source_search.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Harry Potter and the Chamber of Secrets: TMDB 672, IMDb tt0295297.
const hp1 = 671, hp2 = 672, hp3 = 673;
const hp2Imdb = 'tt0295297';
// Breaking Bad: TMDB 1396, IMDb tt0903747.
const bb = 1396;
const bbImdb = 'tt0903747';

class FakeTmdb implements TmdbLookup {
  int finds = 0;
  @override
  Future<(String, int)?> findByImdb(String imdbId) async {
    finds++;
    return imdbId == bbImdb ? ('tv', bb) : null;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

late Directory tmp;
late LocalLibrary lib;
late String hp2Path, s2e3Path;
final gone = <String>{};

Future<void> setUpLibrary() async {
  tmp = await Directory.systemTemp.createTemp('fq_local_route');
  hp2Path = '${tmp.path}/Harry.Potter.and.the.Chamber.of.Secrets.2002.mkv';
  s2e3Path = '${tmp.path}/Breaking Bad/Staffel 2/Breaking.Bad.S02E03.mkv';
  await File(hp2Path).writeAsBytes(List<int>.filled(4096, 1));
  await File(s2e3Path).create(recursive: true);
  await File(s2e3Path).writeAsBytes(List<int>.filled(4096, 2));
  lib = LocalLibrary(storePath: '${tmp.path}/lib.json', minBytes: 1);
  await lib.addFiles(<String>[hp2Path, s2e3Path]);
  lib.assignManual(
      hp2Path,
      const LocalMatch(
          tmdbId: hp2,
          type: 'movie',
          imdbId: hp2Imdb,
          title: 'Harry Potter and the Chamber of Secrets',
          confidence: 1,
          method: MatchMethod.manual));
  // Matched before its IMDb id was known: the /find lookup maps it.
  lib.assignManual(
      s2e3Path,
      const LocalMatch(
          tmdbId: bb,
          type: 'tv',
          season: 2,
          episode: 3,
          title: 'Breaking Bad',
          confidence: 1,
          method: MatchMethod.manual));
}

void main() {
  late FakeTmdb tmdb;

  setUp(() async {
    debugIsDesktopOverride = true;
    gone.clear();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    ProDevice.debugNetwork = const NetworkInfo('wifi');
    ProDevice.debugCapabilities =
        const DeviceCapabilities(hevc: true, hdr10: true, maxHeight: 2160);
    await setUpLibrary();
    tmdb = FakeTmdb();
    LocalResolver.instance =
        LocalResolver(lib, exists: (p) async => !gone.contains(p), tmdb: tmdb);
  });

  tearDown(() async {
    debugIsDesktopOverride = null;
    LocalResolver.instance = LocalResolver(LocalLibrary.instance);
    await lib.save();
    lib.dispose();
    await tmp.delete(recursive: true);
  });

  group('resolver', () {
    test('Stremio ids parse', () {
      expect(parseStremioId('tt0903747:2:3'),
          (imdb: 'tt0903747', tmdb: null, season: 2, episode: 3));
      expect(parseStremioId('tmdb:1396:2:3'),
          (imdb: null, tmdb: 1396, season: 2, episode: 3));
      expect(parseStremioId('tt0295297'),
          (imdb: 'tt0295297', tmdb: null, season: null, episode: null));
      expect(parseStremioId('kitsu:123').imdb, isNull);
    });

    test('by TMDB id, IMDb id, add-on ids; siblings miss', () async {
      final r = LocalResolver.instance;
      Future<String?> p(LocalQuery q) async => (await r.resolve(q))?.path;
      expect(await p(const LocalQuery(type: 'movie', tmdbId: hp2)), hp2Path);
      expect(
          await p(const LocalQuery(type: 'movie', imdbId: hp2Imdb)), hp2Path);
      expect(await p(const LocalQuery(type: 'movie', ids: <String>[hp2Imdb])),
          hp2Path);
      expect(await p(const LocalQuery(type: 'movie', tmdbId: hp1)), isNull);
      expect(await p(const LocalQuery(type: 'movie', tmdbId: hp3)), isNull);
      expect(
          await p(
              const LocalQuery(type: 'tv', tmdbId: bb, season: 2, episode: 3)),
          s2e3Path);
      expect(
          await p(
              const LocalQuery(type: 'series', ids: <String>['tmdb:1396:2:3'])),
          s2e3Path);
      // tt…:2:3 with no IMDb id on the match: TMDB /find maps it.
      expect(
          await p(
              const LocalQuery(type: 'series', ids: <String>['$bbImdb:2:3'])),
          s2e3Path);
      expect(tmdb.finds, 1);
      expect(
          await p(
              const LocalQuery(type: 'series', ids: <String>['$bbImdb:2:4'])),
          isNull);
      expect(
          await p(
              const LocalQuery(type: 'tv', tmdbId: bb, season: 1, episode: 3)),
          isNull);
      // A movie id never matches an episode and back.
      expect(await p(const LocalQuery(type: 'tv', tmdbId: hp2)), isNull);
    });

    test('a missing file is marked and falls back', () async {
      gone.add(hp2Path);
      final f = await LocalResolver.instance
          .resolve(const LocalQuery(type: 'movie', tmdbId: hp2));
      expect(f, isNull);
      expect(lib.file(hp2Path)!.missing, isTrue);
    });

    test('Android: never local', () async {
      debugIsDesktopOverride = false;
      expect(
          await LocalResolver.instance
              .resolve(const LocalQuery(type: 'movie', tmdbId: hp2)),
          isNull);
      expect(playableOffline(type: 'movie', tmdbId: hp2), isFalse);
    });

    test('offline Play for local titles only', () {
      expect(playableOffline(type: 'movie', tmdbId: hp2), isTrue);
      expect(playableOffline(type: 'movie', tmdbId: hp1), isFalse);
      expect(playableOffline(type: 'tv', tmdbId: bb, season: 2, episode: 3),
          isTrue);
      expect(playableOffline(type: 'tv', tmdbId: bb, season: 2, episode: 4),
          isFalse);
    });

    test('local ranks first and is never remembered as a last source', () {
      final local = SourceCandidate.local(path: hp2Path, label: 'x');
      final web = SourceCandidate.addon(const StremioStreamForTest().s);
      final ranked = rankCandidates(<SourceCandidate>[web, local],
          const RankingPrefs(preferredLanguages: <String>['en']));
      expect(ranked.first.candidate.isLocal, isTrue);
      expect(local.playable, isTrue);
      expect(
          LastSource.forCandidate(local,
              titleKey: 'movie:672', now: DateTime(2026)),
          isNull);
    });
  });

  // Every entry point ends in smartPick with these argument shapes:
  // home rows / hero / search / watchlist / details / direct Play go
  // through MovieVideoLoader or TVVideoLoader (tmdbId + season/episode),
  // add-on catalog items through smartPlayAddonTitle (ids only),
  // Continue Watching through the loaders with a remembered last source.
  group('entry points', () {
    Future<SmartPlayOutcome?> pick(
      WidgetTester tester, {
      required String type,
      int? tmdbId,
      int? season,
      int? episode,
      List<String>? knownIds,
      List<String> ids = const <String>[],
      LastSource? last,
    }) async {
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      final context = tester.element(find.byType(SizedBox));
      return await tester.runAsync<SmartPlayOutcome?>(() => smartPick(
            context,
            title: 't',
            stremioType: type,
            ids: Future<List<String>>.value(ids),
            knownIds: knownIds,
            tmdbId: tmdbId,
            season: season,
            episode: episode,
            providers: const <VideoProvider>[],
            loadProvider: (_) async => ProviderLoadResult(),
            store: AddonStore(MemoryAddonStorage()),
            prefs: PlaybackPrefs.instance,
            cache: SourceSearchCache(),
            last: last,
            openImmediately: true,
          ));
    }

    void expectLocal(SmartPlayOutcome? o, String path) {
      expect(o, isNotNull);
      final c = o!.choice.chosen!.candidate;
      expect(c.isLocal, isTrue);
      expect(c.stream!.url, path);
      expect(o.resumed, isTrue, reason: 'no chooser, plays at once');
    }

    void expectNormal(SmartPlayOutcome? o) {
      // No add-ons or providers in the test: the normal search ran and
      // found nothing, so the "no stream" outcome comes back.
      expect(o, isNotNull);
      expect(o!.choice.chosen, isNull);
    }

    for (final entry in <String>[
      'home row',
      'hero',
      'search result',
      'watchlist',
      'details page',
      'direct Play'
    ]) {
      testWidgets('$entry: film 2 local, films 1 and 3 normal', (tester) async {
        expectLocal(await pick(tester, type: 'movie', tmdbId: hp2), hp2Path);
        expectNormal(await pick(tester, type: 'movie', tmdbId: hp1));
        expectNormal(await pick(tester, type: 'movie', tmdbId: hp3));
      });
    }

    testWidgets('source list behind the player: "Lokal" is the top entry',
        (tester) async {
      final o = await pick(tester, type: 'movie', tmdbId: hp2);
      final list = await tester.runAsync(() => o!.later!);
      expect(list!.first.candidate.isLocal, isTrue);
      expect(list.first.candidate.stream!.url, hp2Path);
    });

    testWidgets('add-on catalog item with an IMDb id', (tester) async {
      expectLocal(
          await pick(tester,
              type: 'movie',
              knownIds: <String>[hp2Imdb],
              ids: <String>[hp2Imdb]),
          hp2Path);
      expectNormal(await pick(tester,
          type: 'movie',
          knownIds: <String>['tt0241527'],
          ids: <String>['tt0241527']));
    });

    testWidgets('add-on episode id tt…:2:3', (tester) async {
      expectLocal(
          await pick(tester,
              type: 'series',
              knownIds: <String>['$bbImdb:2:3'],
              ids: <String>['$bbImdb:2:3']),
          s2e3Path);
      expectNormal(await pick(tester,
          type: 'series',
          knownIds: <String>['$bbImdb:2:4'],
          ids: <String>['$bbImdb:2:4']));
    });

    testWidgets('episode list: S2E3 local, S2E4 normal', (tester) async {
      expectLocal(
          await pick(tester, type: 'series', tmdbId: bb, season: 2, episode: 3),
          s2e3Path);
      expectNormal(await pick(tester,
          type: 'series', tmdbId: bb, season: 2, episode: 4));
    });

    testWidgets('movie loader: IMDb id arrives later via ids', (tester) async {
      // Only the IMDb id in the (late) ids, a TMDB id the catalogue lacks.
      expectLocal(
          await pick(tester,
              type: 'movie', tmdbId: 999, ids: <String>[hp2Imdb]),
          hp2Path);
    });

    testWidgets('continue watching: local beats the remembered source',
        (tester) async {
      final last = LastSource(
        titleKey: 'movie:$hp2',
        kind: LastSourceKind.direct,
        savedAt: DateTime.now(),
        stream: const <String, Object?>{
          'url': 'https://cdn.example/hp2.mp4',
          'name': 'Web'
        },
        originName: 'Web',
      );
      expectLocal(
          await pick(tester, type: 'movie', tmdbId: hp2, last: last), hp2Path);
    });

    testWidgets('missing file: marked, normal sources', (tester) async {
      gone.add(hp2Path);
      expectNormal(await pick(tester, type: 'movie', tmdbId: hp2));
      expect(lib.file(hp2Path)!.missing, isTrue);
    });
  });
  // The choke point stays one: only these files build a player. Every
  // TMDB or add-on Play goes MovieVideoLoader / TVVideoLoader /
  // smartPlayAddonTitle -> smartPick; a new file here must use them too.
  test('players are only built behind smartPick', () {
    final builders = <String>{};
    for (final e in Directory('lib').listSync(recursive: true)) {
      if (e is! File || !e.path.endsWith('.dart')) continue;
      final src = e.readAsStringSync();
      if (RegExp(r'\b(PlayerOne|AddonPlayerScreen|SmartPlaybackHost)\(')
          .hasMatch(src)) {
        builders.add(e.path.replaceAll('\\', '/'));
      }
    }
    expect(builders, <String>{
      'lib/screens/movie/movie_video_loader.dart', // smartPick
      'lib/screens/tv/tv_video_loader.dart', // smartPick
      'lib/sources/addon_smart_play.dart', // smartPick
      'lib/sources/smart_playback_host.dart', // the host itself
      'lib/addons/ui/addon_player_screen.dart', // the add-on player
      'lib/screens/common/player.dart', // in-player provider switch
      'lib/addons/ui/addon_streams.dart', // a stream the user picked
      'lib/desktop/desktop_app.dart', // a dropped / opened file
      // An unmatched file (no TMDB id to resolve) played from Local files;
      // matched ones go MobilePlayback -> smartPick.
      'lib/local/ui/local_files_screen.dart',
    });
    for (final f in <String>[
      'lib/screens/movie/movie_video_loader.dart',
      'lib/screens/tv/tv_video_loader.dart',
      'lib/sources/addon_smart_play.dart',
    ]) {
      expect(File(f).readAsStringSync(), contains('smartPick('), reason: f);
    }
  });
}

class StremioStreamForTest {
  const StremioStreamForTest();
  StremioStream get s => const StremioStream(
      url: 'https://cdn.example/a.mp4', name: 'Web', addonName: 'Web');
}
