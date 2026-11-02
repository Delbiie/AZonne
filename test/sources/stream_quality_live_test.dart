// Live: fetches fresh /stream answers for titles NOT in the fixture and
// checks the parser against what each add-on states in its own structured
// way (the same oracles as stream_quality_live_fixture_test.dart).
// FQ_REFRESH_FIXTURE=1 also rewrites test/fixtures/sources/live_streams.json
// with the fixture's own titles.
@Tags(<String>['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flixquest/sources/stream_quality.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'stream_quality_live_fixture_test.dart' as fx;

const addons = <String, String>{
  'Torrentio': 'https://torrentio.strem.fun',
  'Comet': 'https://comet.feels.legal',
  'Peerflix': 'https://peerflix.mov',
  'TorrentsDB': 'https://torrentsdb.com',
  'Hydra Torrents': 'https://hydra-torrent.noe359866.workers.dev',
};

const freshTitles = <String>[
  'movie/tt0468569', 'movie/tt0133093', 'movie/tt4154796', 'movie/tt9362722',
  'movie/tt0110912', 'series/tt0108778:1:1', 'series/tt2861424:1:1',
  'series/tt7366338:1:1',
];

const fixtureTitles = <String>[
  'movie/tt0111161', 'movie/tt1375666', 'movie/tt15398776', 'movie/tt6718170',
  'movie/tt0816692', 'movie/tt1517268', 'series/tt0903747:1:1',
  'series/tt0944947:8:3', 'series/tt11280740:1:1', 'movie/tt22022452',
];

Future<Map<String, Map<String, List<Object?>>>> fetch(List<String> titles) async {
  final client = http.Client();
  final out = <String, Map<String, List<Object?>>>{};
  try {
    await Future.wait(<Future<void>>[
      for (final a in addons.entries)
        for (final t in titles)
          () async {
            try {
              final r = await client.get(Uri.parse('${a.value}/stream/$t.json'),
                  headers: <String, String>{'user-agent': 'Mozilla/5.0 AZonne'})
                  .timeout(const Duration(seconds: 25));
              if (r.statusCode != 200) return;
              final list = (jsonDecode(r.body) as Map)['streams'] as List? ?? const [];
              (out[a.key] ??= <String, List<Object?>>{})[t] = list;
            } catch (_) {}
          }(),
    ]);
  } finally {
    client.close();
  }
  return out;
}

List<fx.Row> rowsOf(Map<String, Map<String, List<Object?>>> m) => <fx.Row>[
      for (final a in m.entries)
        for (final t in a.value.entries)
          for (final s in t.value)
            fx.Row(a.key, t.key, Map<String, dynamic>.from(s! as Map)),
    ];

void main() {
  test('parser agrees with fresh add-on answers', () async {
    final rows = rowsOf(await fetch(freshTitles));
    // ignore: avoid_print
    print('fetched ${rows.length} fresh streams from '
        '${rows.map((r) => r.addon).toSet().join(', ')}');
    expect(rows.length, greaterThan(150), reason: 'add-ons reachable');
    var n = 0, ok = 0;
    final misses = <String>[];
    for (final r in rows) {
      final want = fx.heightOracle(r);
      if (want == null) continue;
      n++;
      final got = fx.full(r.stream).height;
      if (got == want) {
        ok++;
      } else if (misses.length < 15) {
        misses.add('${r.addon}: ${r.stream.title?.split('\n').first} → $got, want $want');
      }
    }
    // ignore: avoid_print
    print('resolution $ok/$n\n${misses.join('\n')}');
    expect(n, greaterThan(100));
    expect(ok / n, greaterThan(.97));
    // Sizes read from text agree with structured sizes within 3%.
    var sn = 0, sok = 0;
    for (final r in rows) {
      final want = r.stream.videoSize;
      final got = fx.textOnly(r.stream).sizeBytes;
      if (want == null || want <= 0 || got == null) continue;
      sn++;
      if ((got - want).abs() / want < .03) sok++;
    }
    if (sn > 20) expect(sok / sn, greaterThan(.9));
    // Placeholders never parse as playable quality.
    for (final r in rows.where((r) => r.stream.url == null && r.stream.infoHash == null)) {
      expect(fx.full(r.stream).height == null || fx.full(r.stream).isPlaceholder, isTrue);
    }
    expect(formatBytes(1 << 30), '1.0 GB');
  });

  test('refresh the fixture', () async {
    final m = await fetch(fixtureTitles);
    final f = File('test/fixtures/sources/live_streams.json');
    final old = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
    f.writeAsStringSync(const JsonEncoder.withIndent(' ').convert(<String, Object?>{
      'fetchedAt': DateTime.now().toUtc().toIso8601String(),
      'note': old['note'],
      'addons': <String, Object?>{
        ...m,
        if ((old['addons'] as Map).containsKey('Jackettio'))
          'Jackettio': (old['addons'] as Map)['Jackettio'],
      },
    }));
  }, skip: Platform.environment['FQ_REFRESH_FIXTURE'] == '1' ? null : 'set FQ_REFRESH_FIXTURE=1');
}
