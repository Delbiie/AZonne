// Live network tests against real public add-ons. Run with:
//   flutter test test/addons/addon_live_test.dart
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flixquest/addons/addon_aggregate.dart';
import 'package:flixquest/addons/addon_classify.dart';
import 'package:flixquest/addons/addon_discovery.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const cinemeta = 'https://v3-cinemeta.strem.io/manifest.json';
const opensubs = 'https://opensubtitles-v3.strem.io/manifest.json';

void main() {
  final client = StremioClient(timeout: const Duration(seconds: 30));

  test('Cinemeta manifest, catalog (redirect), search, genre, skip, meta',
      () async {
    final m = await client.manifest(cinemeta);
    expect(m.id, 'com.linvo.cinemeta');
    final top =
        m.catalogs.firstWhere((c) => c.type == 'movie' && c.id == 'top');
    expect(top.supportsSearch, isTrue);
    final base = addonBaseUrl(cinemeta);
    final popular = await client.catalog(base, 'movie', 'top');
    expect(popular.length, greaterThan(10));
    expect(popular.first.poster, isNotNull);
    final page2 =
        await client.catalog(base, 'movie', 'top', extra: {'skip': '100'});
    expect(page2.first.id, isNot(popular.first.id));
    final search = await client
        .catalog(base, 'movie', 'top', extra: {'search': 'the matrix'});
    expect(search.any((x) => x.id == 'tt0133093'), isTrue);
    final genre = top.genres.first;
    final byGenre =
        await client.catalog(base, 'movie', 'top', extra: {'genre': genre});
    expect(byGenre, isNotEmpty);
    final got = await client.meta(base, 'series', 'tt0944947');
    expect(got!.name, 'Game of Thrones');
    expect(got.seasons.first, 1);
    expect(got.episodesOf(1), hasLength(10));
    expect(got.episodesOf(1).first.id, 'tt0944947:1:1');
  });

  test('store + OpenSubtitles v3 subtitles via aggregator', () async {
    final store = AddonStore(MemoryAddonStorage(), client: client);
    await store.load();
    await store.installFromUrl(cinemeta);
    await store.installFromUrl(opensubs);
    expect(store.all, hasLength(2));
    final subs = await fetchSubtitles(store, 'movie', ['tt0137523']);
    expect(subs, hasLength(1));
    expect(subs.first.error, isNull);
    expect(subs.first.items, isNotEmpty);
    expect(subs.first.items.first.url, startsWith('http'));
    final ep = await fetchSubtitles(store, 'series',
        stremioIdsFor(imdbId: 'tt0944947', season: 1, episode: 1));
    expect(ep.first.items, isNotEmpty);
    final meta = await fetchMeta(store, 'movie', 'tt0137523');
    expect(meta!.name, 'Fight Club');
    // Cinemeta serves no streams; nothing asked, no crash.
    expect(await fetchStreams(store, 'movie', ['tt0137523']), isEmpty);
    expect(store.searchCatalogs(types: {'movie'}), isNotEmpty);
  });

  Future<String> diskAsset(String path) => File(path).readAsString();

  test('discovery: every source answers and parses', () async {
    final d = AddonDiscovery(client, loadAsset: diskAsset);
    final r = await d.fetchAll();
    // ignore: avoid_print
    print('counts ${r.counts} failures ${r.failures}');
    expect(r.failures, isEmpty, reason: r.failures.toString());
    // The built-in source lists the local add-ons only once the app has
    // installed their host (with a TMDB key); this test runs without it.
    for (final s in discoverySources
        .where((s) => s.kind != SourceKind.builtIn)) {
      expect(r.counts[s.name], greaterThan(0), reason: s.name);
    }
    expect(r.addons.length, greaterThan(100));
    for (final c in AddonCategory.values) {
      expect(r.addons.where((a) => a.classification.primary == c), isNotEmpty,
          reason: c.label);
    }
    final hits = searchDiscovered(r.addons, 'subtitles');
    expect(hits, isNotEmpty);
    // Built-in picks carry their manifest inline (no URL); network ones
    // link to it.
    final linked = hits.where((h) => h.manifestUrl != null);
    expect(linked, isNotEmpty);
    expect(linked.first.manifestUrl, startsWith('http'));
  });

  test('sampled add-ons from each source: manifest + first catalog parse',
      () async {
    final d = AddonDiscovery(client, loadAsset: diskAsset);
    var tried = 0, ok = 0;
    for (final s in discoverySources.where((s) => s.kind != SourceKind.asset)) {
      final list = (await d.fetchSource(s))
          .where((a) =>
              a.manifest != null &&
              !a.configurationRequired &&
              a.manifest!.catalogs.any((c) => c.isBrowsable))
          .take(4);
      for (final a in list) {
        tried++;
        try {
          final m = await client.manifest(a.manifestUrl!);
          final c = m.catalogs.firstWhere((c) => c.isBrowsable);
          final items =
              await client.catalog(addonBaseUrl(a.manifestUrl!), c.type, c.id);
          ok++;
          // ignore: avoid_print
          print(
              'OK  ${s.name} / ${a.name}: ${c.type}/${c.id} -> ${items.length}');
        } catch (e) {
          // ignore: avoid_print
          print('ERR ${s.name} / ${a.name}: $e');
        }
      }
    }
    expect(tried, greaterThan(8));
    // Third-party hosts die; the parser must cope with most that answer.
    expect(ok / tried, greaterThan(0.6));
  });

  test('Cinemeta addon_catalog lists installable add-ons', () async {
    final m = await client.getJson(cinemeta) as Map<String, dynamic>;
    final reqs = addonCatalogRequests(m);
    expect(reqs, isNotEmpty);
    final d = AddonDiscovery(client, sources: const <DiscoverySource>[
      DiscoverySource('Cinemeta registry', cinemeta,
          kind: SourceKind.addonCatalogManifest),
    ]);
    final r = await d.fetchAll();
    expect(r.addons.length, greaterThan(5));
    expect(r.addons.every((a) => a.manifestUrl!.startsWith('http')), isTrue);
  });

  test('curated catalog: sounds exist / answer with audio', () async {
    final list = parseAddonCollection(
        jsonDecode(await diskAsset(builtInCatalogAsset)), 'picks');
    final urls = <String>{
      for (final a in list)
        if (a.flixquest?.sounds case final s?)
          ...<String?>[s.tap, s.navigate, s.intro].whereType<String>(),
    };
    expect(urls, isNotEmpty);
    for (final u in urls) {
      if (u.startsWith('asset:')) {
        expect(File('assets/${u.substring(6)}').existsSync(), isTrue,
            reason: u);
      } else {
        final res = await http.get(Uri.parse(u));
        expect(res.statusCode, 200, reason: u);
        expect(res.headers['content-type'], startsWith('audio/'), reason: u);
      }
    }
  });

  test('a stream add-on from discovery returns parseable streams', () async {
    final d = AddonDiscovery(client);
    final r = await d.fetchAll();
    final streamAddons = r.addons
        .where((a) =>
            a.manifest != null &&
            a.manifest!.supports('stream', 'movie', 'tt0137523') &&
            !a.configurationRequired)
        .take(8)
        .toList();
    expect(streamAddons, isNotEmpty);
    var anyStreams = 0;
    for (final a in streamAddons) {
      try {
        final s = await client.streams(
            addonBaseUrl(a.manifestUrl!), 'movie', 'tt0137523',
            addonName: a.name);
        // ignore: avoid_print
        print(
            '${a.name}: ${s.length} streams ${s.map((x) => x.kind.name).toSet()}');
        anyStreams += s.length;
      } catch (e) {
        // ignore: avoid_print
        print('${a.name}: $e');
      }
    }
    expect(anyStreams, greaterThan(0));
  });

  test('stream aggregation: http (archive.org) + torrent (public domain)',
      () async {
    final store = AddonStore(MemoryAddonStorage(), client: client);
    await store.load();
    await store.installFromUrl(
        'https://dev.nebulawp.org/stremio/archive.org-addon/manifest.json');
    await store.installFromUrl(
        'https://caching.stremio.net/publicdomainmovies.now.sh/manifest.json');
    final answers = await fetchStreams(store, 'movie', ['tt0063350']);
    expect(answers, hasLength(2));
    final all = [for (final a in answers) ...a.items];
    final httpStream = all.firstWhere((s) => s.kind == StreamKind.http);
    final torrent = all.firstWhere((s) => s.kind == StreamKind.torrent);
    expect(torrent.magnet, startsWith('magnet:?xt=urn:btih:'));
    // The direct URL really serves video (follows archive.org redirects).
    final req = http.Request('GET', Uri.parse(httpStream.url!))
      ..headers['Range'] = 'bytes=0-1023';
    final res = await http.Client().send(req);
    // ignore: avoid_print
    print('http stream ${res.statusCode} ${res.headers['content-type']}');
    expect(res.statusCode, anyOf(200, 206));
    expect(res.headers['content-type'], startsWith('video/'));
  });
}
