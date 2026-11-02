import 'dart:convert';

import 'package:flixquest/addons/addon_discovery.dart';
import 'package:flixquest/addons/addon_taxonomy.dart';
import 'package:flixquest/addons/local/built_in_addons.dart';
import 'package:flixquest/addons/local/local_host.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

DiscoveredAddon _addon(
  String id, {
  String name = '',
  String description = '',
  List<Object> resources = const <Object>['stream'],
  List<String> types = const <String>['movie', 'series'],
  List<Map<String, Object?>> catalogs = const <Map<String, Object?>>[],
  List<String>? idPrefixes = const <String>['tt'],
  Map<String, Object?>? behaviorHints,
  Map<String, Object?>? pro,
  String? url,
  List<String> sources = const <String>['Test'],
}) =>
    DiscoveredAddon.stremio(
      manifestUrl: url ?? 'https://$id.example/manifest.json',
      manifest: StremioManifest.fromJson(<String, Object?>{
        'id': id,
        'version': '1.0.0',
        'name': name.isEmpty ? id : name,
        'description': description,
        'resources': resources,
        'types': types,
        'catalogs': catalogs,
        if (idPrefixes != null) 'idPrefixes': idPrefixes,
        if (behaviorHints != null) 'behaviorHints': behaviorHints,
        if (pro != null) 'pro': pro,
      }),
      sources: sources,
    );

const _cat = <String, Object?>{'type': 'movie', 'id': 'top', 'name': 'Top'};
const _searchCat = <String, Object?>{
  'type': 'movie',
  'id': 'search',
  'name': 'Search',
  'extra': <Object>[
    <String, Object?>{'name': 'search', 'isRequired': true},
  ],
};

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));
  tearDown(() => LocalAddonHost.instance = LocalAddonHost());

  group('profileOf', () {
    test('torrent, debrid and direct stream add-ons', () {
      final torrentio = profileOf(_addon('com.stremio.torrentio.addon',
          name: 'Torrentio', description: 'Provides torrent streams'));
      expect(torrentio.primary, AddonPurpose.streamsTorrent);
      expect(torrentio.needsDebrid, isFalse);

      final comet = profileOf(_addon('comet.elfhosted.com', name: 'Comet'));
      expect(comet.primary, AddonPurpose.debrid);
      expect(comet.needsDebrid, isTrue);
      expect(comet.worksWithoutDebrid, isFalse);

      final rd = profileOf(
          _addon('x.rd', description: 'Instant Real-Debrid and TorBox links'));
      expect(rd.primary, AddonPurpose.debrid);

      final direct = profileOf(_addon('x.direct',
          description: 'Public domain films', pro: {'streams': 'direct'}));
      expect(direct.primary, AddonPurpose.streamsDirect);
    });

    test('a measured check overrides guesses', () {
      // Says debrid in the text, but the check saw raw torrents.
      final a = _addon('x.mixed', description: 'Works with Real-Debrid');
      expect(profileOf(a).needsDebrid, isTrue);
      final p = profileOf(a,
          check: const AddonCheck(
              at: 1, streams: 9, torrentStreams: 9, httpStreams: 0));
      expect(p.needsDebrid, isFalse);
      expect(p.primary, AddonPurpose.streamsTorrent);
      expect(p.verified, isTrue);
    });

    test('catalogs only when they return metas', () {
      final a = _addon('x.cat',
          resources: const <Object>['catalog', 'meta'],
          catalogs: const <Map<String, Object?>>[_cat]);
      expect(profileOf(a).primary, AddonPurpose.catalogs);
      final empty =
          profileOf(a, check: const AddonCheck(at: 1, catalogMetas: 0));
      expect(empty.has(AddonPurpose.catalogs), isFalse);
      expect(empty.verified, isFalse);
      final full =
          profileOf(a, check: const AddonCheck(at: 1, catalogMetas: 20));
      expect(full.primary, AddonPurpose.catalogs);
      expect(full.verified, isTrue);
    });

    test('search-only, subtitles, metadata, tv, anime, regional', () {
      expect(
          profileOf(_addon('x.s',
              resources: const <Object>['catalog', 'meta'],
              catalogs: const <Map<String, Object?>>[_searchCat])).primary,
          AddonPurpose.searchOnly);
      expect(
          profileOf(_addon('x.sub', resources: const <Object>['subtitles']))
              .primary,
          AddonPurpose.subtitles);
      expect(
          profileOf(_addon('x.meta', resources: const <Object>['meta']))
              .primary,
          AddonPurpose.metadata);
      final tv = profileOf(_addon('x.tv', resources: const <Object>[
        'catalog',
        'meta',
        'stream'
      ], types: const <String>[
        'tv'
      ], catalogs: const <Map<String, Object?>>[
        <String, Object?>{'type': 'tv', 'id': 'news', 'name': 'News'},
      ]));
      expect(tv.primary, AddonPurpose.tv);
      expect(tv.types, <String>{'tv'});
      final anime = profileOf(_addon('x.anime',
          name: 'Anime Kitsu',
          resources: const <Object>['catalog', 'meta'],
          catalogs: const <Map<String, Object?>>[_cat],
          idPrefixes: const <String>['kitsu']));
      expect(anime.has(AddonPurpose.anime), isTrue);
      expect(anime.types, contains('anime'));
      final it = profileOf(_addon('x.it',
          name: 'StreamItalia', description: 'Film e serie in italiano'));
      expect(it.has(AddonPurpose.regional), isTrue);
      expect(it.languages, contains('it'));
    });

    test('languagesOf picks names, flags and codes', () {
      expect(languagesOf('Torrents in Spanish and French'),
          containsAll(<String>['es', 'fr']));
      expect(languagesOf('🇩🇪 Deutsch'), contains('de'));
      expect(languagesOf('Big Buck Bunny 1080p'), isEmpty);
    });

    test('needs setup from hints or a placeholder check', () {
      final a = _addon('x.cfg', behaviorHints: const <String, Object?>{
        'configurable': true,
        'configurationRequired': true,
      });
      expect(profileOf(a).needsSetup, isTrue);
      final b = _addon('x.ph');
      expect(profileOf(b).needsSetup, isFalse);
      expect(
          profileOf(b, check: const AddonCheck(at: 1, placeholder: true))
              .needsSetup,
          isTrue);
    });

    test('every built-in lands in its category; two per category', () {
      final counts = <AddonPurpose, int>{};
      for (final a in builtInLocalAddons()) {
        final d = DiscoveredAddon.stremio(
          manifestUrl: LocalAddonHost.manifestUrlOf(a.key),
          manifest: StremioManifest.fromJson(a.manifest),
          sources: const <String>[builtInSourceName],
        );
        final p = profileOf(d);
        expect(p.needsDebrid, isFalse, reason: a.key);
        expect(p.needsSetup, isFalse, reason: a.key);
        for (final k in p.kinds) {
          counts[k] = (counts[k] ?? 0) + 1;
        }
      }
      for (final k in <AddonPurpose>[
        AddonPurpose.catalogs,
        AddonPurpose.streamsDirect,
        AddonPurpose.streamsTorrent,
        AddonPurpose.subtitles,
        AddonPurpose.metadata,
        AddonPurpose.searchOnly,
        AddonPurpose.tv,
        AddonPurpose.anime,
        AddonPurpose.regional,
      ]) {
        expect(counts[k] ?? 0, greaterThanOrEqualTo(2), reason: k.name);
      }
    });
  });

  group('filterAddons', () {
    final all = <DiscoveredAddon>[
      _addon('com.stremio.torrentio.addon',
          name: 'Torrentio', sources: const <String>['A', 'B']),
      _addon('comet.elfhosted.com', name: 'Comet ElfHosted'),
      _addon('x.sub',
          name: 'Alpha Subs', resources: const <Object>['subtitles']),
      _addon('x.es',
          name: 'Zeta Español',
          description: 'Películas en español',
          resources: const <Object>['catalog', 'meta'],
          catalogs: const <Map<String, Object?>>[_cat]),
      _addon('x.cfg',
          name: 'Configurable',
          behaviorHints: const <String, Object?>{
            'configurable': true,
            'configurationRequired': true,
          }),
      _addon('x.tv', name: 'Live News', resources: const <Object>[
        'catalog',
        'stream'
      ], types: const <String>[
        'tv'
      ], catalogs: const <Map<String, Object?>>[
        <String, Object?>{'type': 'tv', 'id': 'n', 'name': 'News'},
      ]),
    ];
    List<String> names(AddonFilter f,
            [AddonCheck? Function(DiscoveredAddon)? c]) =>
        filterAddons(all, f, checkOf: c).map((e) => e.$1.name).toList();

    test('debrid add-ons are hidden by default', () {
      expect(names(const AddonFilter()), isNot(contains('Comet ElfHosted')));
      expect(names(const AddonFilter(showDebrid: true)),
          contains('Comet ElfHosted'));
      expect(names(const AddonFilter(kind: AddonPurpose.debrid)),
          <String>['Comet ElfHosted']);
      expect(names(const AddonFilter(showDebrid: true, withoutDebrid: true)),
          isNot(contains('Comet ElfHosted')));
    });

    test('kind, type, language, setup and verified filters', () {
      expect(names(const AddonFilter(kind: AddonPurpose.subtitles)),
          <String>['Alpha Subs']);
      expect(names(const AddonFilter(type: 'tv')), <String>['Live News']);
      expect(
          names(const AddonFilter(language: 'es')), <String>['Zeta Español']);
      expect(
          names(const AddonFilter(needsSetup: true)), <String>['Configurable']);
      expect(names(const AddonFilter(needsSetup: false)),
          isNot(contains('Configurable')));
      expect(names(const AddonFilter(verifiedOnly: true)), isEmpty);
      expect(
          names(
              const AddonFilter(verifiedOnly: true),
              (a) => a.name == 'Alpha Subs'
                  ? const AddonCheck(at: 5, subtitles: 3)
                  : null),
          <String>['Alpha Subs']);
    });

    test('search ranks name hits, sort orders', () {
      expect(names(const AddonFilter(query: 'subs')), <String>['Alpha Subs']);
      expect(
          names(const AddonFilter(query: 'news live')), <String>['Live News']);
      // Popular: carried by two lists first.
      expect(names(const AddonFilter()).first, 'Torrentio');
      final byName = names(const AddonFilter(sort: AddonSort.name));
      expect(byName.first, 'Alpha Subs');
      expect(byName.last, 'Zeta Español');
      final byVerified = names(
          const AddonFilter(sort: AddonSort.verified),
          (a) => switch (a.name) {
                'Live News' => const AddonCheck(at: 9, catalogMetas: 3),
                'Alpha Subs' => const AddonCheck(at: 4, subtitles: 2),
                _ => null,
              });
      expect(byVerified.take(2), <String>['Live News', 'Alpha Subs']);
    });

    test('copyWith keeps and clears; activeCount', () {
      const f = AddonFilter(kind: AddonPurpose.tv, type: 'tv');
      expect(f.copyWith(query: 'x').kind, AddonPurpose.tv);
      expect(f.copyWith(kind: null).kind, isNull);
      expect(f.copyWith(type: null).type, isNull);
      expect(f.activeCount, 1);
      expect(f.copyWith(verifiedOnly: true, language: 'de').activeCount, 3);
    });
  });

  test('placeholder streams are recognised', () {
    StremioStream s(String name, String title, {String? hash}) =>
        StremioStream.fromJson(<String, Object?>{
          'name': name,
          'title': title,
          if (hash != null) 'infoHash': hash else 'url': 'https://x/y',
        });
    expect(isPlaceholderStream(s('Jackettio', 'Kindly configure the addon')),
        isTrue);
    expect(isPlaceholderStream(s('AIO', 'Please configure first')), isTrue);
    expect(isPlaceholderStream(s('Ratings', 'Needs 2 API keys')), isTrue);
    expect(isPlaceholderStream(s('Archive.org', 'Sintel 1080p')), isFalse);
    expect(isPlaceholderStream(s('Torrentio', 'configure', hash: 'a' * 40)),
        isFalse);
  });

  test('behaviorHints.torrentUrl reaches the engine request', () {
    final s = StremioStream.fromJson(<String, Object?>{
      'infoHash': 'c' * 40,
      'behaviorHints': <String, Object?>{
        'torrentUrl': 'https://webtorrent.io/torrents/sintel.torrent',
      },
    });
    expect(s.torrentUrl, 'https://webtorrent.io/torrents/sintel.torrent');
    expect(
        StremioStream.fromJson(<String, Object?>{
          'infoHash': 'c' * 40,
          'behaviorHints': <String, Object?>{'torrentUrl': 'file:///etc/x'},
        }).torrentUrl,
        isNull);
    final r = TorrentRequest(infoHash: s.infoHash, torrentUrl: s.torrentUrl);
    expect(r.toJson()['torrentUrl'], s.torrentUrl);
  });

  group('AddonChecker', () {
    MockClient mock() => MockClient((req) async {
          final u = req.url.toString();
          if (u.contains('good.example/catalog')) {
            return http.Response(
                jsonEncode(<String, Object?>{
                  'metas': <Object>[
                    <String, Object?>{
                      'id': 'tt1',
                      'type': 'movie',
                      'name': 'A'
                    },
                  ],
                }),
                200);
          }
          if (u.contains('good.example/stream')) {
            return http.Response(
                jsonEncode(<String, Object?>{
                  'streams': <Object>[
                    <String, Object?>{'infoHash': 'b' * 40, 'title': '1080p'},
                    <String, Object?>{'url': 'https://cdn/x.mp4'},
                  ],
                }),
                200);
          }
          if (u.contains('ph.example/stream')) {
            return http.Response(
                jsonEncode(<String, Object?>{
                  'streams': <Object>[
                    <String, Object?>{
                      'url': 'https://ph.example/configure',
                      'title': 'Kindly configure this addon',
                    },
                  ],
                }),
                200);
          }
          if (u.contains('locked.example')) return http.Response('no', 403);
          return http.Response('nope', 404);
        });

    test('checks catalogs and streams; detects placeholders; persists',
        () async {
      final c = AddonChecker(StremioClient(client: mock()));
      final good = _addon('x.good',
          url: 'https://good.example/manifest.json',
          resources: const <Object>['catalog', 'stream'],
          catalogs: const <Map<String, Object?>>[_cat]);
      final ph = _addon('x.ph', url: 'https://ph.example/manifest.json');
      final locked =
          _addon('x.locked', url: 'https://locked.example/manifest.json');
      await c.checkAll(<DiscoveredAddon>[good, ph, locked]);

      final g = c.checkOf(good)!;
      expect(g.catalogMetas, 1);
      expect(g.streams, 4);
      expect(g.torrentStreams, 2);
      expect(g.httpStreams, 2);
      expect(g.working, isTrue);
      expect(c.checkOf(ph)!.placeholder, isTrue);
      expect(c.checkOf(ph)!.working, isFalse);
      expect(profileOf(ph, check: c.checkOf(ph)).needsSetup, isTrue);
      expect(c.checkOf(locked)!.placeholder, isTrue);
      expect(const AddonCheck(at: 1).working, isFalse,
          reason: 'nothing returned is not verified');

      final again = AddonChecker(StremioClient(client: mock()));
      await again.load();
      expect(again.checkOf(good)!.streams, 4);
      expect(again.checkOf(ph)!.placeholder, isTrue);
    });

    test('AddonCheck json round-trip', () {
      const c = AddonCheck(
          at: 42,
          reachable: false,
          catalogMetas: 3,
          streams: 2,
          torrentStreams: 1,
          httpStreams: 1,
          subtitles: 4,
          meta: true,
          placeholder: true,
          error: 'x');
      final r = AddonCheck.fromJson(
          jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
      expect(r.toJson(), c.toJson());
    });
  });

  group('discovery', () {
    test('built-in source lists the local add-ons first; cache round-trip',
        () async {
      installLocalAddonHost(() => '');
      final remote = jsonEncode(<String, Object?>{
        'addons': <Object>[
          <String, Object?>{
            'transportUrl': 'https://far.example/manifest.json',
            'manifest': <String, Object?>{
              'id': 'far.addon',
              'version': '1.0.0',
              'name': 'Far Away',
              'resources': <Object>['stream'],
              'types': <Object>['movie'],
              'catalogs': <Object>[],
            },
          },
        ],
      });
      final d = AddonDiscovery(
        StremioClient(client: MockClient((_) async => http.Response('', 404))),
        sources: const <DiscoverySource>[
          DiscoverySource(builtInSourceName, 'flixquest-local://',
              kind: SourceKind.builtIn),
          DiscoverySource('Remote', 'remote', kind: SourceKind.asset),
        ],
        loadAsset: (_) async => remote,
      );
      final r = await d.fetchAll();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(r.failures, isEmpty);
      expect(r.addons.length, builtInLocalAddons().length + 1);
      final ranked = filterAddons(r.addons, const AddonFilter());
      expect(LocalAddonHost.isLocal(ranked.first.$1.manifestUrl!), isTrue);

      final fresh =
          AddonDiscovery(StremioClient(), sources: const <DiscoverySource>[
        DiscoverySource(builtInSourceName, 'flixquest-local://',
            kind: SourceKind.builtIn),
      ]);
      final c = await fresh.cached();
      expect(c, isNotNull);
      expect(c!.cachedAt, isNotNull);
      expect(c.addons.map((a) => a.name), contains('Far Away'));
      expect(c.addons.length, r.addons.length);
    });
  });
}
