import 'dart:io';
import 'dart:convert';

import 'package:flixquest/addons/addon_aggregate.dart';
import 'package:flixquest/addons/addon_classify.dart';
import 'package:flixquest/addons/addon_discovery.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/flixquest_addon.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const cinemetaLike = {
  'id': 'com.linvo.cinemeta',
  'version': '3.0.13',
  'name': 'Cinemeta',
  'resources': [
    'catalog',
    {
      'name': 'meta',
      'types': ['movie', 'series'],
      'idPrefixes': ['tt']
    },
    'addon_catalog'
  ],
  'types': ['movie', 'series'],
  'idPrefixes': ['tt'],
  'catalogs': [
    {
      'type': 'movie',
      'id': 'top',
      'name': 'Popular',
      'extra': [
        {
          'name': 'genre',
          'options': ['Action', 'Drama']
        },
        {'name': 'search'},
        {'name': 'skip'}
      ]
    },
    {
      'type': 'series',
      'id': 'calendar-videos',
      'name': 'Calendar',
      'extra': [
        {'name': 'calendarVideosIds', 'isRequired': true}
      ]
    },
    {
      'type': 'movie',
      'id': 'legacy',
      'extraSupported': ['search', 'genre'],
      'extraRequired': ['search']
    }
  ],
  'behaviorHints': {'p2p': false}
};

void main() {
  group('manifest parsing', () {
    test('parses resources, catalogs, extras', () {
      final m = StremioManifest.fromJson(cinemetaLike);
      expect(m.id, 'com.linvo.cinemeta');
      expect(m.catalogs, hasLength(3));
      final top = m.catalogs.first;
      expect(top.supportsSearch, isTrue);
      expect(top.genres, ['Action', 'Drama']);
      expect(top.isBrowsable, isTrue);
      expect(m.catalogs[1].isBrowsable, isFalse);
      final legacy = m.catalogs[2];
      expect(legacy.name, 'legacy');
      expect(legacy.supportsSearch, isTrue);
      expect(legacy.isBrowsable, isFalse);
      expect(legacy.requiresExtraOtherThan({'search'}), isFalse);
    });

    test('supports() honours types and idPrefixes', () {
      final m = StremioManifest.fromJson(cinemetaLike);
      expect(m.supports('meta', 'movie', 'tt0111161'), isTrue);
      expect(m.supports('meta', 'movie', 'kitsu:1'), isFalse);
      expect(m.supports('meta', 'channel', 'tt1'), isFalse);
      expect(m.supports('stream', 'movie', 'tt1'), isFalse);
      expect(m.supports('catalog', 'movie'), isTrue);
    });

    test('rejects non-objects and missing id; tolerates junk', () {
      expect(() => StremioManifest.fromJson([]),
          throwsA(isA<ManifestFormatException>()));
      expect(() => StremioManifest.fromJson({'name': 'x'}),
          throwsA(isA<ManifestFormatException>()));
      final m = StremioManifest.fromJson({
        'id': 'x',
        'resources': [1, null, 'stream'],
        'catalogs': [
          null,
          {'id': 'a'},
          'bad'
        ],
        'types': 'movie',
      });
      expect(m.resources.map((r) => r.name), ['stream']);
      expect(m.catalogs, isEmpty);
      expect(m.types, ['movie']);
    });

    test('stream kinds and magnet', () {
      final http = StremioStream.fromJson({
        'url': 'https://x/y.mp4',
        'name': 'A',
        'behaviorHints': {
          'proxyHeaders': {
            'request': {'Referer': 'https://r'}
          }
        }
      });
      expect(http.kind, StreamKind.http);
      expect(http.headers['Referer'], 'https://r');
      final t = StremioStream.fromJson({
        'infoHash': 'ABC',
        'name': 'T',
        'sources': ['tracker:udp://t:1', 'dht:abc']
      });
      expect(t.kind, StreamKind.torrent);
      expect(t.magnet, 'magnet:?xt=urn:btih:abc&dn=T&tr=udp%3A%2F%2Ft%3A1');
      expect(StremioStream.fromJson({'ytId': 'q'}).externalTarget,
          'https://www.youtube.com/watch?v=q');
      expect(StremioStream.fromJson({'externalUrl': 'https://e'}).kind,
          StreamKind.external);
      expect(StremioStream.fromJson({}).kind, StreamKind.unknown);
    });

    test('meta with videos -> seasons/episodes', () {
      final meta = StremioMeta.fromJson({
        'id': 'tt1',
        'type': 'series',
        'name': 'S',
        'links': [
          {'name': 'Drama', 'category': 'Genres'}
        ],
        'videos': [
          {'id': 'tt1:2:1', 'season': 2, 'episode': 1},
          {'id': 'tt1:0:1', 'season': 0, 'episode': 1},
          {'id': 'tt1:1:2', 'season': '1', 'number': 2, 'name': 'Two'},
          {'id': 'tt1:1:1', 'season': 1, 'episode': 1},
        ]
      });
      expect(meta.genres, ['Drama']);
      expect(meta.seasons, [1, 2, 0]);
      expect(meta.episodesOf(1).map((v) => v.episode), [1, 2]);
      expect(meta.episodesOf(1)[1].title, 'Two');
      expect(meta.imdbId, 'tt1');
    });
  });

  group('urls', () {
    test('normalize and base', () {
      expect(normalizeManifestUrl('stremio://a.b/x/manifest.json'),
          'https://a.b/x/manifest.json');
      expect(normalizeManifestUrl('a.b'), 'https://a.b/manifest.json');
      expect(normalizeManifestUrl('https://a.b/cfg/'),
          'https://a.b/cfg/manifest.json');
      expect(addonBaseUrl('https://a.b/cfg%7B%7D/manifest.json'),
          'https://a.b/cfg%7B%7D');
      expect(addonBaseUrl('https://a.b/manifest.json'), 'https://a.b');
    });

    test('resource url with extras', () {
      expect(
          resourceUrl('https://a.b', 'catalog', 'movie', 'top',
              {'genre': 'Sci-Fi & Fantasy', 'skip': '100'}),
          'https://a.b/catalog/movie/top/genre=Sci-Fi%20%26%20Fantasy&skip=100.json');
      expect(resourceUrl('https://a.b/', 'stream', 'series', 'tt1:1:2'),
          'https://a.b/stream/series/tt1%3A1%3A2.json');
    });
  });

  group('flixquest add-on', () {
    test('parses theme, sounds, layout leniently', () {
      final a = AZonneAddon.fromJson({
        'flixquest': 1,
        'id': 'x.neon',
        'theme': {
          'accent': '#f0f',
          'background': '0x101010',
          'mode': 'AMOLED',
          'fontFamily': 'Comic Sans',
          'cardStyle': {'radius': 99, 'showTitles': true}
        },
        'sounds': {'intro': 'https://s/i.mp3', 'tap': 'file:///x', 'volume': 3},
        'layout': {
          'home': ['hero', '*', 'top_10'],
          'hide': ['ads'],
        }
      });
      expect(a.theme.accent, 0xffff00ff);
      expect(a.theme.background, 0xff101010);
      expect(a.theme.mode, 'amoled');
      expect(a.theme.fontFamily, isNull);
      expect(a.theme.card.radius, 40);
      expect(a.sounds.intro, 'https://s/i.mp3');
      expect(a.sounds.tap, isNull);
      expect(a.sounds.volume, 1);
      expect(a.provides, ['theme', 'sounds', 'layout']);
    });

    test('rejects missing marker / bad version / no id', () {
      expect(() => AZonneAddon.fromJson({'id': 'x'}),
          throwsA(isA<AZonneAddonFormatException>()));
      expect(() => AZonneAddon.fromJson({'flixquest': 2, 'id': 'x'}),
          throwsA(isA<AZonneAddonFormatException>()));
      expect(() => AZonneAddon.fromJson({'flixquest': 1}),
          throwsA(isA<AZonneAddonFormatException>()));
    });

    test('layout apply: order, star, hide, strict, addon prefix', () {
      const avail = [
        'hero',
        'top_10',
        'trending',
        'addon:a/movie/top',
        'addon:a/series/top',
        'addon:b/movie/x',
        'my_list',
      ];
      expect(
          const AddonLayout(order: ['my_list', 'addon:a'], hide: {'top_10'})
              .apply(avail),
          [
            'my_list',
            'addon:a/movie/top',
            'addon:a/series/top',
            'hero',
            'trending',
            'addon:b/movie/x'
          ]);
      expect(const AddonLayout(order: ['trending', '*', 'hero']).apply(avail), [
        'trending',
        'top_10',
        'addon:a/movie/top',
        'addon:a/series/top',
        'addon:b/movie/x',
        'my_list',
        'hero'
      ]);
      expect(
          const AddonLayout(order: ['addon:b/movie/x', 'hero'], strict: true)
              .apply(avail),
          ['addon:b/movie/x', 'hero']);
      expect(const AddonLayout(hide: {'addon:a'}).apply(avail),
          ['hero', 'top_10', 'trending', 'addon:b/movie/x', 'my_list']);
    });

    test('example add-ons in docs parse', () {
      for (final f in [
        'docs/addons/neon-noir.flixquest.json',
        'docs/addons/minimal-home.flixquest.json',
        'docs/addons/cinemeta-starter-bundle.flixquest.json',
        'docs/addons/cartoon-sounds.flixquest.json',
      ]) {
        final a =
            AZonneAddon.fromJson(jsonDecode(File(f).readAsStringSync()));
        expect(a.provides, isNotEmpty, reason: f);
      }
    });
  });

  group('store', () {
    test('install, persist, reload, toggle, reorder, delete, merge', () async {
      final storage = MemoryAddonStorage();
      final client = StremioClient(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/manifest.json')) {
            return http.Response(jsonEncode(cinemetaLike), 200);
          }
          return http.Response('nope', 404);
        }),
      );
      final store = AddonStore(storage, client: client);
      await store.load();
      await store
          .installFromUrl('stremio://v3-cinemeta.strem.io/manifest.json');
      await store.installJson(jsonEncode({
        'flixquest': 1,
        'id': 'one',
        'theme': {'accent': '#ff0000', 'background': '#000000'},
        'layout': {
          'hide': ['ads']
        }
      }));
      await store.installJson({
        'flixquest': 1,
        'id': 'two',
        'theme': {'accent': '#00ff00', 'surface': '#111111'},
        'layout': {
          'home': ['hero'],
          'hide': ['top_10']
        }
      });
      expect(store.all.map((a) => a.id), ['com.linvo.cinemeta', 'one', 'two']);
      // Designs are exclusive (4.3.0): installing "two" made it the active
      // design and turned "one" off; "one" stays installed for Revert.
      expect(store.all.firstWhere((a) => a.id == 'one').enabled, isFalse);
      expect(store.theme.accent, 0xff00ff00);
      expect(store.theme.surface, 0xff111111);
      expect(store.layout.hide, {'top_10'});
      expect(store.layout.order, ['hero']);
      expect(store.previousFor(LookSlot.design)!.id, 'one');

      await store.reorder(2, 0); // two to the top
      expect(store.all.map((a) => a.id), ['two', 'com.linvo.cinemeta', 'one']);
      expect(store.theme.accent, 0xff00ff00);
      await store.reorder(0, 3); // and to the bottom
      expect(store.all.map((a) => a.id), ['com.linvo.cinemeta', 'one', 'two']);

      await store.setEnabled('flixquest:one', false);
      expect(store.theme.accent, 0xff00ff00);
      expect(store.catalogs().map((c) => c.rowId),
          ['addon:com.linvo.cinemeta/movie/top']);
      expect(
          store.searchCatalogs().map((c) => c.catalog.id), ['top', 'legacy']);

      // Re-installing keeps place and enabled state.
      await store.installJson({'flixquest': 1, 'id': 'one', 'name': 'One v2'});
      expect(store.all[1].name, 'One v2');
      expect(store.all[1].enabled, isFalse);

      final reloaded = AddonStore(storage, client: client);
      await reloaded.load();
      expect(reloaded.all.map((a) => a.key), store.all.map((a) => a.key));
      expect(reloaded.all[1].enabled, isFalse);
      expect(
          reloaded.all.first.url, 'https://v3-cinemeta.strem.io/manifest.json');

      await reloaded.remove('flixquest:two');
      expect(reloaded.all, hasLength(2));
    });

    test('bad input gives readable errors; corrupt records survive', () async {
      final storage = MemoryAddonStorage(jsonEncode([
        {
          'kind': 'stremio',
          'json': {'no': 'id'},
          'url': 'https://x/manifest.json'
        },
        {
          'kind': 'flixquest',
          'json': {'flixquest': 1, 'id': 'ok'}
        },
      ]));
      final store = AddonStore(storage,
          client: StremioClient(
              client: MockClient((_) async => http.Response('<html>', 200))));
      await store.load();
      expect(store.all.map((a) => a.id), ['ok']);
      expect(store.corrupt, hasLength(1));
      await expectLater(
          store.installJson('{nope'), throwsA(isA<AddonInstallException>()));
      await expectLater(
          store.installJson({
            'id': 'x',
            'resources': ['stream']
          }),
          throwsA(isA<AddonInstallException>()));
      await expectLater(store.installFromUrl('https://x/manifest.json'),
          throwsA(isA<AddonInstallException>()));
      await store.setEnabled('flixquest:ok', false);
      expect(jsonDecode(storage.value!), hasLength(2));
    });
  });

  group('aggregate', () {
    test('stremioIdsFor', () {
      expect(stremioIdsFor(imdbId: 'tt1', tmdbId: 5), ['tt1', 'tmdb:5']);
      expect(stremioIdsFor(imdbId: 'tt1', tmdbId: 5, season: 1, episode: 2),
          ['tt1:1:2', 'tmdb:5:1:2']);
      expect(
          stremioIdsFor(
              nativeId: 'tt1:1:2', imdbId: 'tt1', season: 1, episode: 2),
          ['tt1:1:2']);
    });
    test('pickSubtitles caps and orders', () {
      final subs = [
        for (var i = 0; i < 5; i++)
          StremioSubtitle(id: 'f$i', url: 'u', lang: 'fre'),
        for (var i = 0; i < 5; i++)
          StremioSubtitle(id: 'e$i', url: 'u', lang: 'eng'),
      ];
      final p = pickSubtitles(subs, perLanguage: 2);
      expect(p.map((s) => s.id), ['e0', 'e1', 'f0', 'f1']);
    });
  });

  group('discovery parsers', () {
    test('both shapes, dedupe, skip junk, search', () {
      final a = parseAddonCollection([
        {
          'transportUrl': 'https://a/manifest.json',
          'manifest': {
            'id': 'a',
            'name': 'Alpha Torrents',
            'types': ['movie']
          }
        },
        {
          'transportUrl': 'http://127.0.0.1:11470/local/manifest.json',
          'manifest': {'id': 'l'}
        },
        {
          'transportUrl': 'https://b/manifest.json',
          'manifest': {'name': 'no id'}
        },
        {
          'manifest': {'id': 'c'}
        },
        'junk',
      ], 'S1');
      expect(a.map((x) => x.id), ['a']);
      final b = parseAddonCollection({
        'addons': [
          {
            'transportUrl': 'https://a/manifest.json',
            'manifest': {'id': 'a', 'name': 'Alpha'}
          },
          {
            'transportUrl': 'https://d/manifest.json',
            'manifest': {
              'id': 'd',
              'name': 'Delta subs',
              'description': 'torrents too',
              'behaviorHints': {'adult': true}
            }
          },
        ]
      }, 'S2');
      final merged = mergeDiscovered([a, b]);
      expect(merged.map((x) => x.id), ['a', 'd']);
      expect(merged.first.sources, ['S1', 'S2']);
      expect(searchDiscovered(merged, 'torrents').map((x) => x.id), ['a']);
      expect(
          searchDiscovered(merged, 'torrents', includeAdult: true)
              .map((x) => x.id),
          ['a', 'd']);
      expect(parseAddonCollection({'nope': 1}, 'x'), isEmpty);
    });
  });

  group('classification', () {
    StremioManifest m(List<Object> resources,
            [List<Map<String, Object>> catalogs = const []]) =>
        StremioManifest.fromJson({
          'id': 'x',
          'resources': resources,
          'types': ['movie'],
          'catalogs': catalogs
        });
    const browsable = {'type': 'movie', 'id': 'top'};
    const searchOnly = {
      'type': 'movie',
      'id': 's',
      'extra': [
        {'name': 'search', 'isRequired': true}
      ]
    };
    test('stremio rules', () {
      var c = classifyStremio(m(['catalog', 'meta'], [browsable]));
      expect(c.primary, AddonCategory.playlists);
      expect(c.tags, {AddonCategory.playlists, AddonCategory.plugins});
      c = classifyStremio(m(['stream']));
      expect(c.primary, AddonCategory.plugins);
      c = classifyStremio(m(['subtitles']));
      expect(c.primary, AddonCategory.plugins);
      c = classifyStremio(m(['catalog', 'stream'], [searchOnly]));
      expect(c.primary, AddonCategory.plugins);
      expect(c.has(AddonCategory.playlists), isTrue);
      c = classifyStremio(m(['catalog'], [searchOnly]));
      expect(c.primary, AddonCategory.playlists);
      c = classifyStremio(m(['addon_catalog']));
      expect(c.primary, AddonCategory.features);
      // catalog resource but no catalogs listed: not a playlist.
      c = classifyStremio(m(['catalog', 'meta']));
      expect(c.primary, AddonCategory.plugins);
    });
    test('flixquest rules', () {
      expect(
          classifyAZonne(AZonneAddon.fromJson({
            'flixquest': 1,
            'id': 'a',
            'theme': {'accent': '#fff'},
            'sounds': {'tap': 'https://x/t.ogg'}
          })).tags,
          {AddonCategory.designs, AddonCategory.features});
      expect(
          classifyAZonne(AZonneAddon.fromJson({
            'flixquest': 1,
            'id': 'a',
            'layout': {
              'hide': ['ads']
            }
          })).primary,
          AddonCategory.features);
      expect(
          classifyAZonne(AZonneAddon.fromJson({
            'flixquest': 1,
            'id': 'a',
            'sounds': {'tap': 'asset:addons/sounds/soft_tap.wav'}
          })).primary,
          AddonCategory.features);
      expect(
          AZonneAddon.fromJson({
            'flixquest': 1,
            'id': 'a',
            'sounds': {'tap': 'asset:../../x'}
          }).sounds.tap,
          isNull);
    });
    test('layout addon_rows token in strict layouts', () {
      expect(
          const AddonLayout(order: ['hero', 'addon_rows'], strict: true)
              .apply(['hero', 'top_10', 'addon:a/movie/x', 'addon:b/series/y']),
          ['hero', 'addon:a/movie/x', 'addon:b/series/y']);
    });
  });

  group('sources', () {
    test('built-in AZonne catalog parses, classifies, is complete', () {
      final list = parseAddonCollection(
          jsonDecode(
              File('assets/addons/flixquest_catalog.json').readAsStringSync()),
          'picks');
      expect(list.length, greaterThanOrEqualTo(15));
      final by = <AddonCategory, int>{};
      for (final a in list) {
        expect(a.isAZonne, isTrue);
        by[a.classification.primary] = (by[a.classification.primary] ?? 0) + 1;
        for (final u in [
          a.flixquest!.sounds.intro,
          a.flixquest!.sounds.tap,
          a.flixquest!.sounds.navigate
        ]) {
          if (u != null && u.startsWith('asset:')) {
            expect(File('assets/${u.substring(6)}').existsSync(), isTrue,
                reason: u);
          }
        }
      }
      expect(by[AddonCategory.designs], greaterThanOrEqualTo(6));
      expect(by[AddonCategory.features], greaterThanOrEqualTo(6));
    });

    test('flixquest entries in collections, url wrapper, merge by key', () {
      final a = parseAddonCollection({
        'addons': [
          {
            'flixquest': 1,
            'id': 't1',
            'theme': {'accent': '#f00'}
          },
          {
            'url': 'https://x/t2.json',
            'addon': {
              'flixquest': 1,
              'id': 't2',
              'layout': {
                'hide': ['ads']
              }
            }
          },
          {'flixquest': 9, 'id': 'bad'},
        ]
      }, 'S');
      expect(a.map((x) => x.key), ['flixquest:t1', 'https://x/t2.json']);
      expect(a[1].classification.primary, AddonCategory.features);
    });

    test('addonCatalogRequests prefers all-typed catalogs', () {
      expect(
          addonCatalogRequests({
            'addonCatalogs': [
              {'type': 'all', 'id': 'official'},
              {'type': 'movie', 'id': 'official'},
              {'type': 'movie', 'id': 'other'},
              {'id': 'broken'},
            ]
          }),
          [('all', 'official'), ('movie', 'other')]);
    });

    test(
        'discovery: asset + collection + addon_catalog manifest + custom + installed, failures isolated',
        () async {
      final client = StremioClient(client: MockClient((req) async {
        final u = req.url.toString();
        if (u == 'https://col/list.json') {
          return http.Response(
              jsonEncode([
                {
                  'transportUrl': 'https://a/manifest.json',
                  'manifest': {
                    'id': 'a',
                    'resources': ['stream']
                  }
                }
              ]),
              200);
        }
        if (u == 'https://reg/manifest.json') {
          return http.Response(
              jsonEncode({
                'id': 'reg',
                'resources': ['addon_catalog'],
                'addonCatalogs': [
                  {'type': 'all', 'id': 'c'}
                ]
              }),
              200);
        }
        if (u == 'https://reg/addon_catalog/all/c.json') {
          return http.Response(
              jsonEncode({
                'addons': [
                  {
                    'transportUrl': 'https://a/manifest.json',
                    'manifest': {
                      'id': 'a',
                      'resources': ['stream']
                    }
                  },
                  {
                    'transportUrl': 'https://b/manifest.json',
                    'manifest': {
                      'id': 'b',
                      'resources': ['catalog'],
                      'catalogs': [
                        {'type': 'movie', 'id': 'x'}
                      ]
                    }
                  },
                ]
              }),
              200);
        }
        if (u == 'https://custom/c.json') {
          return http.Response(
              jsonEncode({
                'flixquestCatalog': 1,
                'addons': [
                  {
                    'flixquest': 1,
                    'id': 'c',
                    'sounds': {'tap': 'https://s/t.ogg'}
                  }
                ]
              }),
              200);
        }
        return http.Response('down', 503);
      }));
      final store = AddonStore(MemoryAddonStorage(), client: client);
      await store.load();
      await store.put(InstalledAddon(
          kind: AddonKind.stremio,
          url: 'https://reg/manifest.json',
          json: {
            'id': 'reg',
            'resources': ['addon_catalog'],
            'addonCatalogs': [
              {'type': 'all', 'id': 'c'}
            ]
          }));
      await store.addCustomSource('https://custom/c.json');
      final d = AddonDiscovery(
        client,
        sources: const [
          DiscoverySource('asset', 'a.json', kind: SourceKind.asset),
          DiscoverySource('col', 'https://col/list.json'),
          DiscoverySource('dead', 'https://dead/x.json'),
        ],
        loadAsset: (_) async => jsonEncode([
          {
            'flixquest': 1,
            'id': 'th',
            'theme': {'accent': '#0f0'}
          }
        ]),
        extraSources: () => [
          for (final u in store.customSources)
            DiscoverySource(u, u, custom: true)
        ],
        installed: () => store.enabled,
      );
      final r = await d.fetchAll();
      expect(r.addons.map((a) => a.key).toSet(), {
        'flixquest:th',
        'https://a/manifest.json',
        'https://b/manifest.json',
        'flixquest:c'
      });
      expect(r.failures.keys, ['dead']);
      expect(r.addons.firstWhere((a) => a.id == 'a').sources, ['col', 'reg']);
      expect(
          searchDiscovered(r.addons, '', category: AddonCategory.designs)
              .map((a) => a.id),
          ['th']);
      expect(
          searchDiscovered(r.addons, '', category: AddonCategory.playlists)
              .map((a) => a.id),
          ['b']);
      // Installing from discovery works for both kinds.
      await r.addons.firstWhere((a) => a.id == 'th').installInto(store);
      expect(r.addons.firstWhere((a) => a.id == 'th').isInstalledIn(store),
          isTrue);
      // Custom sources persist.
      final again = AddonStore(MemoryAddonStorage(), client: client);
      expect(again.customSources, isEmpty);
      await expectLater(store.addCustomSource('ftp://x'),
          throwsA(isA<AddonInstallException>()));
    });
  });
}
