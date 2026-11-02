import 'dart:convert';
import 'dart:io';

import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/local/archive_addons.dart';
import 'package:flixquest/addons/local/bencode.dart';
import 'package:flixquest/addons/local/built_in_addons.dart';
import 'package:flixquest/addons/local/local_host.dart';
import 'package:flixquest/addons/local/more_addons.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

LocalAddonHost _host(Future<http.Response> Function(http.Request) h) =>
    LocalAddonHost(
        client: MockClient(h),
        tmdbKey: () => 'k',
        addons: builtInLocalAddons());

Future<Object?> _get(String key, String path) =>
    LocalAddonHost.instance.getJson('flixquest-local://$key/$path');

void main() {
  tearDown(() => LocalAddonHost.instance = LocalAddonHost());

  test('every built-in manifest parses, ids unique, local scheme', () {
    final ids = <String>{};
    for (final a in builtInLocalAddons()) {
      final m = StremioManifest.fromJson(a.manifest);
      expect(m.id, 'pro.local.${a.key}');
      expect(ids.add(m.id), isTrue);
      expect(m.resources, isNotEmpty);
      final url = LocalAddonHost.manifestUrlOf(a.key);
      expect(normalizeManifestUrl(url), url);
      expect(addonBaseUrl(url), 'flixquest-local://${a.key}');
    }
    expect(ids.length, greaterThanOrEqualTo(18));
  });

  test('routing: manifest, extras, unknown add-on', () async {
    final seen = <Uri>[];
    LocalAddonHost.instance = _host((req) async {
      seen.add(req.url);
      return http.Response(
          jsonEncode(<String, Object?>{
            'results': <Object?>[
              <String, Object?>{
                'id': 550,
                'title': 'Fight Club',
                'poster_path': '/p.jpg',
                'release_date': '1999-10-15',
                'genre_ids': <int>[18],
              },
            ],
          }),
          200);
    });
    final client = StremioClient();
    final m =
        await client.manifest(LocalAddonHost.manifestUrlOf('tmdb-genres'));
    expect(m.name, 'TMDB Genres');
    final metas = await client.catalog(
        'flixquest-local://tmdb-genres', 'movie', 'genres',
        extra: const <String, String>{'genre': 'Horror', 'skip': '40'});
    expect(metas.single.id, 'tmdb:550');
    expect(metas.single.tmdbId, 550);
    expect(metas.single.poster, 'https://image.tmdb.org/t/p/w342/p.jpg');
    final q = seen.single.queryParameters;
    expect(seen.single.path, '/3/discover/movie');
    expect(q['with_genres'], '27');
    expect(q['page'], '3');
    expect(q['api_key'], 'k');
    await expectLater(
        _get('nope', 'manifest.json'), throwsA(isA<AddonHttpException>()));
  });

  test('the store installs a local add-on like any other', () async {
    LocalAddonHost.instance = _host((_) async => http.Response('[]', 200));
    final store = AddonStore(MemoryAddonStorage());
    final a = await store
        .installFromUrl(LocalAddonHost.manifestUrlOf('open-movies-torrents'));
    expect(a.stremio!.id, 'pro.local.open-movies-torrents');
    final streams = await store.client.streams(
        'flixquest-local://open-movies-torrents', 'movie', 'tt1727587');
    expect(streams.single.kind, StreamKind.torrent);
    expect(streams.single.infoHash, '08ada5a7a6183aae1e09d831df6748d566095a10');
    expect(streams.single.fileIdx, 5);
    expect(streams.single.sources.first, startsWith('tracker:'));
  });

  test('torrent files: info-hash, files, trackers', () {
    final t =
        parseTorrent(File('test/fixtures/sintel.torrent').readAsBytesSync());
    expect(t.infoHash, '08ada5a7a6183aae1e09d831df6748d566095a10');
    expect(t.files, hasLength(11));
    expect(t.mainVideo!.$1, 5);
    expect(t.mainVideo!.$2, 'Sintel.mp4');
    expect(t.trackers, contains('udp://tracker.opentrackr.org:1337'));
  });

  test('archive: direct streams from item files, dark items skipped', () async {
    LocalAddonHost.instance = _host((req) async {
      if (req.url.path == '/metadata/film') {
        return http.Response(
            jsonEncode(<String, Object?>{
              'metadata': <String, Object?>{'title': 'A Film'},
              'files': <Object?>[
                <String, Object?>{'name': 'film_512kb.mp4', 'size': '100'},
                <String, Object?>{
                  'name': 'film.mp4',
                  'size': '900',
                  'height': '480'
                },
                <String, Object?>{'name': 'film.ogv', 'size': '300'},
                <String, Object?>{'name': 'film.en.srt'},
              ],
            }),
            200);
      }
      return http.Response(jsonEncode(<String, Object?>{'is_dark': true}), 200);
    });
    final s =
        await _get('archive-films', 'stream/movie/archive:film.json') as Map;
    final urls = [for (final x in s['streams'] as List) (x as Map)['url']];
    expect(urls.first, 'https://archive.org/download/film/film.mp4');
    expect(urls, hasLength(3));
    await expectLater(_get('archive-films', 'meta/movie/archive:gone.json'),
        throwsA(isA<AddonHttpException>()));
    final subs =
        await _get('archive-captions', 'subtitles/movie/archive:film.json')
            as Map;
    expect((subs['subtitles'] as List).single, containsPair('lang', 'eng'));
  });

  test('OpenSubtitles: three per language, raw UTF-8 downloads', () async {
    LocalAddonHost.instance = _host((req) async {
      expect(req.url.path, '/search/episode-2/imdbid-0944947/season-1');
      return http.Response(
          jsonEncode(<Object?>[
            for (var i = 0; i < 5; i++)
              <String, Object?>{
                'IDSubtitleFile': '$i',
                'SubFormat': 'srt',
                'SubLanguageID': 'eng',
                'SubDownloadsCnt': '$i',
              },
            <String, Object?>{
              'IDSubtitleFile': '9',
              'SubFormat': 'sub',
              'SubLanguageID': 'ger',
            },
          ]),
          200);
    });
    final r =
        await _get('opensubtitles-free', 'subtitles/series/tt0944947:1:2.json')
            as Map;
    final subs = r['subtitles'] as List;
    expect(subs, hasLength(3));
    expect((subs.first as Map)['url'],
        'https://dl.opensubtitles.org/en/download/subencoding-utf8/file/4');
  });

  test('M3U: geo-blocked, part-time and YouTube entries are left out', () {
    const text = '#EXTM3U\n'
        '#EXTINF:-1 tvg-id="a" tvg-logo="L" group-title="News",Alpha (720p)\n'
        'https://a/x.m3u8\n'
        '#EXTINF:-1 group-title="News",Beta [Geo-blocked]\nhttps://b/x.m3u8\n'
        '#EXTINF:-1 group-title="News",Gamma Ⓨ\nhttps://youtube.com/x\n'
        '#EXTINF:-1 group-title="News",Delta [Not 24/7]\nhttps://d/x.m3u8\n'
        '#EXTINF:-1 group-title="UK",Epsilon Ⓢ\nhttps://e/x.m3u8\n';
    final c = parseM3u(text);
    expect(c.map((c) => c.name), <String>['Alpha (720p)', 'Epsilon']);
    expect(c.first.logo, 'L');
    expect(c.first.tvgId, 'a');
  });

  test('iptv-org: catalog ids resolve back to their streams', () async {
    LocalAddonHost.instance = _host((req) async => http.Response(
        '#EXTM3U\n#EXTINF:-1 tvg-id="dw.de" group-title="News",DW\n'
        'https://dw/live.m3u8\n',
        200));
    final cat = await _get('iptv-org', 'catalog/tv/news.json') as Map;
    final id = ((cat['metas'] as List).single as Map)['id'] as String;
    expect(id, startsWith('iptvorg:news:'));
    final s = await _get('iptv-org', 'stream/tv/$id.json') as Map;
    expect(
        ((s['streams'] as List).single as Map)['url'], 'https://dw/live.m3u8');
  });

  test('open movies: catalog and direct + subtitle URLs', () async {
    LocalAddonHost.instance = _host((_) async => http.Response('{}', 200));
    final c =
        await _get('open-movies', 'catalog/movie/open-movies.json') as Map;
    expect((c['metas'] as List).length, OpenMovies.all.length);
    final s = await _get('open-movies', 'stream/movie/tt1727587.json') as Map;
    expect(((s['streams'] as List).first as Map)['url'],
        'https://webtorrent.io/torrents/Sintel/Sintel.mp4');
    final subs =
        await _get('archive-captions', 'subtitles/movie/tt1727587.json') as Map;
    expect((subs['subtitles'] as List).length, 9);
  });
}
