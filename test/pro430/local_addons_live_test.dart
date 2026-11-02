@Tags(<String>['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flixquest/addons/local/built_in_addons.dart';
import 'package:flixquest/addons/local/local_host.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Calls every built-in add-on against the live services and writes
/// /workspace/probe/local_live.json for the audit.
void main() {
  // The app gets its TMDB key from Remote Config at runtime; here it has
  // to come from the environment, or the TMDB add-ons are skipped.
  final key = Platform.environment['TMDB_API_KEY'] ?? '';
  installLocalAddonHost(() => key);
  final client = StremioClient();
  final results = <Map<String, Object?>>[];

  // (key, resource, type, id, extra)
  const calls = <(String, String, String, String, Map<String, String>)>[
    ('tmdb-trending', 'catalog', 'movie', 'trending', {}),
    ('tmdb-trending', 'catalog', 'series', 'top', {}),
    ('tmdb-trending', 'meta', 'series', 'tmdb:1399', {}),
    ('tmdb-genres', 'catalog', 'movie', 'genres', {'genre': 'Horror'}),
    ('archive-films', 'catalog', 'movie', 'archive-popular', {}),
    (
      'archive-films',
      'meta',
      'movie',
      'archive:Night.Of.The.Living.Dead_1080p',
      {}
    ),
    (
      'archive-films',
      'stream',
      'movie',
      'archive:Night.Of.The.Living.Dead_1080p',
      {}
    ),
    ('archive-films', 'stream', 'movie', 'tt0063350', {}),
    ('open-movies', 'catalog', 'movie', 'open-movies', {}),
    ('open-movies', 'stream', 'movie', 'tt1727587', {}),
    (
      'archive-torrents',
      'stream',
      'movie',
      'archive:Night.Of.The.Living.Dead_1080p',
      {}
    ),
    ('open-movies-torrents', 'stream', 'movie', 'tt1254207', {}),
    ('opensubtitles-free', 'subtitles', 'movie', 'tt0468569', {}),
    ('opensubtitles-free', 'subtitles', 'series', 'tt0944947:1:1', {}),
    ('archive-captions', 'subtitles', 'movie', 'tt2285752', {}),
    ('archive-captions', 'subtitles', 'movie', 'archive:breaking_the_ice', {}),
    ('tmdb-info', 'meta', 'movie', 'tt0468569', {}),
    ('wikipedia-info', 'meta', 'movie', 'tt0468569', {}),
    ('tmdb-search', 'catalog', 'movie', 'search', {'search': 'matrix'}),
    ('kitsu-search', 'catalog', 'series', 'kitsu-search', {'search': 'naruto'}),
    ('iptv-org', 'catalog', 'tv', 'news', {}),
    ('free-tv', 'catalog', 'tv', 'fta', {'genre': 'UK'}),
    ('kitsu-anime', 'catalog', 'series', 'kitsu-trending', {}),
    ('kitsu-anime', 'meta', 'series', 'kitsu:7442', {}),
    ('tmdb-anime', 'catalog', 'series', 'anime-popular', {}),
    ('tmdb-asia', 'catalog', 'series', 'kdrama', {}),
    ('tmdb-world', 'catalog', 'movie', 'french', {}),
  ];

  for (final c in calls) {
    final needsTmdb = c.$1.startsWith('tmdb-');
    test('${c.$1} ${c.$2} ${c.$4}',
        skip: needsTmdb && key.isEmpty
            ? 'no TMDB_API_KEY in the environment'
            : false, () async {
      final base = addonBaseUrl(LocalAddonHost.manifestUrlOf(c.$1));
      final sw = Stopwatch()..start();
      Object? body;
      String? error;
      try {
        final m = StremioManifest.fromJson(
            await client.getJson(LocalAddonHost.manifestUrlOf(c.$1)));
        expect(m.id, 'pro.local.${c.$1}');
        body = await client.getJson(resourceUrl(base, c.$2, c.$3, c.$4, c.$5));
      } catch (e) {
        error = '$e';
      }
      final key = switch (c.$2) {
        'catalog' => 'metas',
        'stream' => 'streams',
        'subtitles' => 'subtitles',
        _ => 'meta',
      };
      final v = body is Map ? body[key] : null;
      final count = v is List ? v.length : (v == null ? 0 : 1);
      final sample = v is List && v.isNotEmpty ? v.first : v;
      results.add(<String, Object?>{
        'addon': c.$1,
        'call': '${c.$2}/${c.$3}/${c.$4}',
        'count': count,
        'ms': sw.elapsedMilliseconds,
        if (error != null) 'error': error,
        'sample': jsonEncode(sample)
            .substring(0, jsonEncode(sample).length.clamp(0, 300)),
      });
      expect(error, isNull);
      expect(count, greaterThan(0), reason: '${c.$1} returned nothing');
      if (c.$2 == 'stream') {
        final s = StremioStream.fromJson((v as List).first);
        expect(s.kind, isNot(StreamKind.unknown));
        if (s.kind == StreamKind.torrent) {
          expect(s.infoHash, matches(RegExp(r'^[0-9a-f]{40}$')));
          expect(s.fileIdx, isNotNull);
          expect(s.sources, isNotEmpty);
        }
      }
    }, timeout: const Timeout(Duration(seconds: 60)));
  }

  tearDownAll(() {
    final dir = Directory('/workspace/probe');
    if (dir.existsSync()) {
      File('${dir.path}/local_live.json').writeAsStringSync(
          const JsonEncoder.withIndent(' ').convert(results));
    }
  });
}
