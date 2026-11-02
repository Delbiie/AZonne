// 4.3.0 item 10: before/after numbers for the add-on client and lists.
// Writes /workspace/probe/v430/perf.json when that folder exists.
import 'dart:convert';
import 'dart:io';

import 'package:flixquest/addons/addon_discovery.dart';
import 'package:flixquest/addons/addon_taxonomy.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/perf/perf_tuning.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_list.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _out = <String, Object?>{};

String _torrentioBody(int n) => jsonEncode(<String, Object?>{
      'streams': <Object>[
        for (var i = 0; i < n; i++)
          <String, Object?>{
            'name': 'Torrentio\n${i.isEven ? '4k HDR' : '1080p'}',
            'title': 'Film.2023.${i.isEven ? '2160p' : '1080p'}.BluRay.REMUX.'
                'HEVC.DV.TrueHD.Atmos.7.1-GROUP$i\n👤 ${i * 3} 💾 ${i % 60}.2 GB '
                '⚙️ ThePirateBay 🇬🇧 / 🇮🇹',
            'infoHash': i.toRadixString(16).padLeft(40, 'a'),
            'fileIdx': i % 7,
            'behaviorHints': <String, Object?>{
              'bingeGroup': 'torrentio|4k|HDR|DV',
              'filename': 'Film.2023.2160p.$i.mkv',
            },
            'sources': <String>[
              for (var t = 0; t < 8; t++)
                'tracker:udp://tracker$t.example:1337',
              'dht:${i.toRadixString(16).padLeft(40, 'a')}',
            ],
          },
      ],
    });

void main() {
  tearDownAll(() {
    final dir = Directory('/workspace/probe/v430');
    if (dir.existsSync()) {
      File('${dir.path}/perf.json')
          .writeAsStringSync(const JsonEncoder.withIndent('  ').convert(_out));
    }
  });

  test('big stream answers decode off the UI isolate', () async {
    final bytes = utf8.encode(_torrentioBody(900));
    expect(bytes.length, greaterThan(StremioClient.isolateDecodeBytes));
    // Before: jsonDecode on the UI isolate blocks it for the whole parse.
    final sw = Stopwatch()..start();
    for (var i = 0; i < 5; i++) {
      jsonDecode(utf8.decode(bytes));
    }
    final blockedBefore = sw.elapsedMicroseconds / 5 / 1000;
    // After: the UI isolate only hands the bytes over.
    sw.reset();
    final futures = <Future<Object?>>[];
    for (var i = 0; i < 5; i++) {
      futures.add(StremioClient.decodeBytes(bytes));
    }
    final blockedAfter = sw.elapsedMicroseconds / 5 / 1000;
    final decoded = await Future.wait(futures);
    expect((decoded.first! as Map)['streams'], hasLength(900));
    expect(blockedAfter, lessThan(blockedBefore));
    _out['jsonDecode'] = <String, Object?>{
      'bodyKB': bytes.length ~/ 1024,
      'uiBlockedMsBefore': blockedBefore,
      'uiBlockedMsAfter': blockedAfter,
    };
  });

  test('stale-while-revalidate and shared in-flight requests', () async {
    var calls = 0;
    MockClient slow() => MockClient((req) async {
          calls++;
          await Future<void>.delayed(const Duration(milliseconds: 120));
          return http.Response(
              jsonEncode(<String, Object?>{
                'metas': <Object>[
                  <String, Object?>{'id': 'tt1', 'type': 'movie', 'name': 'A'},
                ],
              }),
              200);
        });
    Future<(int, int)> run(bool cache) async {
      calls = 0;
      final c = StremioClient(client: slow(), cacheResponses: cache);
      final sw = Stopwatch()..start();
      // Home opened, a details page and back: the same row 10 times.
      for (var i = 0; i < 10; i++) {
        await c.catalog('https://cat.example', 'movie', 'top');
      }
      // Six rows asking for the same catalog at once.
      await Future.wait(<Future<Object?>>[
        for (var i = 0; i < 6; i++)
          c.catalog('https://cat.example', 'movie', 'new'),
      ]);
      return (sw.elapsedMilliseconds, calls);
    }

    final (msBefore, callsBefore) = await run(false);
    final (msAfter, callsAfter) = await run(true);
    expect(callsBefore, 16);
    expect(callsAfter, 2);
    expect(msAfter, lessThan(msBefore));
    _out['addonRequests'] = <String, Object?>{
      'requests': 16,
      'networkCallsBefore': callsBefore,
      'networkCallsAfter': callsAfter,
      'msBefore': msBefore,
      'msAfter': msAfter,
    };

    // Policy: streams are never served stale.
    expect(StremioClient.policyFor('https://x/stream/movie/tt1.json').$2,
        Duration.zero);
    expect(StremioClient.policyFor('https://x/catalog/movie/top.json').$2,
        const Duration(hours: 24));
  });

  test('discover filter and source list stay fast at scale', () {
    final addons = <DiscoveredAddon>[
      for (var i = 0; i < 2000; i++)
        DiscoveredAddon.stremio(
          manifestUrl: 'https://a$i.example/manifest.json',
          manifest: StremioManifest.fromJson(<String, Object?>{
            'id': 'a$i',
            'version': '1.0.0',
            'name': 'Addon $i ${i.isEven ? 'Torrents' : 'Catalog'}',
            'description': i % 3 == 0 ? 'Film italiani in italiano' : 'Movies',
            'resources': i.isEven ? <Object>['stream'] : <Object>['catalog'],
            'types': <Object>['movie', 'series'],
            'catalogs': i.isEven
                ? <Object>[]
                : <Object>[
                    <String, Object?>{'type': 'movie', 'id': 'c', 'name': 'C'},
                  ],
          }),
          sources: const <String>['x'],
        ),
    ];
    final sw = Stopwatch()..start();
    final r = filterAddons(
        addons, const AddonFilter(query: 'torrents', language: 'it'));
    final filterMs = sw.elapsedMilliseconds;
    expect(r, isNotEmpty);
    expect(filterMs, lessThan(800));

    final json = jsonDecode(_torrentioBody(600)) as Map;
    final cands = <SourceCandidate>[
      for (final s in json['streams'] as List)
        SourceCandidate.addon(
            StremioStream.fromJson(s, addonName: 'Torrentio')),
    ];
    sw.reset();
    final ranked = rankCandidates(cands, const RankingPrefs());
    final rankMs = sw.elapsedMilliseconds;
    sw.reset();
    final shown = applySourceFilter(ranked,
        const SourceFilter(res: {ResBucket.uhd}, sort: SourceSort.size));
    SourceFacets(ranked);
    final listMs = sw.elapsedMilliseconds;
    expect(shown, isNotEmpty);
    _out['lists'] = <String, Object?>{
      'discoverFilter2000AddonsMs': filterMs,
      'rank600StreamsMs': rankMs,
      'filterSortFacets600Ms': listMs,
    };
  });

  test('image cache tuned for poster grids', () {
    final c = ImageCache();
    expect(c.maximumSizeBytes, 100 << 20);
    applyImageCacheTuning(c);
    expect(c.maximumSize, imageCacheMaxEntries);
    expect(c.maximumSizeBytes, imageCacheMaxBytes);
    _out['imageCache'] = <String, Object?>{
      'before': '1000 images / 100 MB',
      'after': '$imageCacheMaxEntries images / ${imageCacheMaxBytes >> 20} MB',
    };
  });
}
