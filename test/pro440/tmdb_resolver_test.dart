import 'dart:convert';
import 'package:flixquest/addons/addon_media.dart';
import 'package:flixquest/services/tmdb_response.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late List<Uri> calls;
  late Map<String, Object?> answers;
  TmdbIdResolver make([SharedPreferences? p]) => TmdbIdResolver(
        prefs: p,
        apiKey: () => 'k',
        fetch: (uri) async {
          calls.add(uri);
          for (final e in answers.entries) {
            if (uri.toString().contains(e.key)) return e.value;
          }
          return null;
        },
      );

  setUp(() {
    calls = <Uri>[];
    answers = <String, Object?>{};
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('IMDb id via /find, cached in memory and prefs', () async {
    answers['/find/tt0111161'] = <String, Object?>{
      'movie_results': <Object?>[
        <String, Object?>{'id': 278, 'poster_path': '/p.jpg'}
      ],
    };
    final prefs = await SharedPreferences.getInstance();
    final r = make(prefs);
    final m = await r.resolveId('tt0111161', 'movie');
    expect(m!.id, 278);
    expect(m.kind, MediaKind.movie);
    expect(m.posterPath, '/p.jpg');
    await r.resolveId('tt0111161', 'movie');
    expect(calls.length, 1);
    // A fresh resolver reads the prefs cache.
    final r2 = make(prefs);
    expect((await r2.resolveId('tt0111161', 'movie'))!.id, 278);
    expect(calls.length, 1);
  });

  test('episode ids resolve to the show', () async {
    answers['/find/tt0959621'] = <String, Object?>{
      'tv_episode_results': <Object?>[
        <String, Object?>{'id': 62085, 'show_id': 1396}
      ],
    };
    final m = await make().resolveId('tt0959621:1:1', 'series');
    expect(m!.id, 1396);
    expect(m.kind, MediaKind.series);
  });

  test('tmdb: ids and given tmdbId need no request', () async {
    final r = make();
    expect((await r.resolveId('tmdb:550', 'movie'))!.id, 550);
    expect((await r.resolveId('x', 'movie', tmdbId: 13))!.id, 13);
    expect(calls, isEmpty);
  });

  test('Kitsu via TVDB mapping', () async {
    answers['kitsu.io/api/edge/anime/1/mappings'] = <String, Object?>{
      'data': <Object?>[
        <String, Object?>{
          'attributes': <String, Object?>{
            'externalSite': 'thetvdb/series',
            'externalId': '76885'
          }
        }
      ],
    };
    answers['/find/76885'] = <String, Object?>{
      'tv_results': <Object?>[
        <String, Object?>{'id': 30991}
      ],
    };
    final m = await make().resolveId('kitsu:1', 'anime');
    expect(m!.id, 30991);
    expect(calls.last.queryParameters['external_source'], 'tvdb_id');
  });

  test('a failed optional Kitsu mapping still allows TMDB title lookup',
      () async {
    final r = TmdbIdResolver(
        apiKey: () => 'k',
        fetch: (uri) async {
          calls.add(uri);
          if (uri.host == 'kitsu.io') throw Exception('mapping unavailable');
          return {
            'results': [
              {'id': 63926, 'name': 'One Punch Man'}
            ]
          };
        });
    expect(
        (await r.resolveId('kitsu:210', 'anime',
                name: 'One Punch Man', releaseInfo: '2015'))
            ?.id,
        63926);
    expect(calls.last.path, '/3/search/tv');
  });

  test('title search: exact match, fuzzy only with a year, misses cached',
      () async {
    answers['/search/movie'] = <String, Object?>{
      'results': <Object?>[
        <String, Object?>{'id': 1, 'title': 'Something Else'},
        <String, Object?>{'id': 2, 'title': 'Night of the Living Dead'},
      ],
    };
    final r = make();
    expect(
        (await r.resolveId('pd:1', 'movie', name: 'Night of the Living Dead'))!
            .id,
        2);
    expect(await r.resolveId('pd:2', 'movie', name: 'Unknown Film'), isNull);
    final before = calls.length;
    expect(await r.resolveId('pd:2', 'movie', name: 'Unknown Film'), isNull);
    expect(calls.length, before, reason: 'miss is cached');
    expect(
        (await r.resolveId('pd:3', 'movie',
                name: 'Unknown Film', releaseInfo: '1968'))!
            .id,
        1);
  });

  test('nativeItemFor turns an add-on item into a native TMDB item', () async {
    answers['/find/tt1'] = <String, Object?>{
      'tv_results': <Object?>[
        <String, Object?>{'id': 77}
      ],
    };
    const meta =
        StremioMeta(id: 'tt1', type: 'series', name: 'Show', imdbId: 'tt1');
    final item = mediaItemForMeta(meta);
    expect(item.fromAddon, isTrue);
    expect(item.hasTmdbId, isFalse);
    final n = await nativeItemFor(item, resolver: make());
    expect(n!.id, 77);
    expect(n.kind, MediaKind.series);
    expect(n.fromAddon, isFalse);
  });

  test('legacy negative cache recovers after the metadata key was repaired',
      () async {
    SharedPreferences.setMockInitialValues({
      'pro.addons.tmdbmap.v1':
          jsonEncode({'s|tt4508902': '-', 'm|tt1': 'movie:278:/p.jpg:'}),
    });
    answers['/find/tt4508902'] = {
      'tv_results': [
        {'id': 63926}
      ]
    };
    final r = make(await SharedPreferences.getInstance());
    expect(r.cached('tt1', 'movie')?.id, 278);
    expect((await r.resolveId('tt4508902', 'series'))?.id, 63926);
    expect(calls, hasLength(1));
  });

  test('a rejected request is retried; a confirmed miss expires', () async {
    var now = DateTime(2026, 11, 2);
    var count = 0;
    final r = TmdbIdResolver(
        apiKey: () => 'k',
        now: () => now,
        fetch: (_) async {
          count++;
          if (count == 1)
            throw const TmdbRequestException(TmdbFailureKind.access,
                statusCode: 401);
          return count < 3
              ? {'tv_results': []}
              : {
                  'tv_results': [
                    {'id': 63926}
                  ]
                };
        });
    expect(await r.resolveId('tt4508902', 'series'), isNull);
    expect(await r.resolveId('tt4508902', 'series'), isNull);
    expect(count, 2);
    expect(r.cached('tt4508902', 'series'), isNull);
    expect(await r.resolveId('tt4508902', 'series'), isNull);
    expect(count, 2);
    now = now.add(const Duration(minutes: 11));
    expect((await r.resolveId('tt4508902', 'series'))?.id, 63926);
    expect(count, 3);
  });
}
