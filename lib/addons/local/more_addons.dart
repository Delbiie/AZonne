import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'local_host.dart';

Map<String, Object?> _manifest(String key, String name, String description,
        {required List<Object?> resources,
        List<Object?> catalogs = const <Object?>[],
        required List<String> types,
        required List<String> idPrefixes,
        Map<String, Object?> pro = const <String, Object?>{}}) =>
    <String, Object?>{
      'id': 'pro.local.$key',
      'version': '4.3.0',
      'name': name,
      'description': description,
      'types': types,
      'catalogs': catalogs,
      'resources': resources,
      'idPrefixes': idPrefixes,
      'behaviorHints': <String, Object?>{},
      'pro': <String, Object?>{'local': true, ...pro},
    };

/// Wikipedia's summary of a title, found through Wikidata's IMDb ids.
class WikipediaInfoAddon extends LocalAddon {
  const WikipediaInfoAddon();
  @override
  String get key => 'wikipedia-info';

  @override
  Map<String, Object?> get manifest => _manifest(
        key,
        'Wikipedia Info',
        'The Wikipedia summary and article link for movies and series.',
        resources: <Object?>['meta'],
        types: const <String>['movie', 'series'],
        idPrefixes: const <String>['tt'],
        pro: const <String, Object?>{'category': 'metadata'},
      );

  @override
  Future<Object?> handle(LocalRequest r, LocalAddonHost host) async {
    if (r.resource != 'meta' || !r.id.startsWith('tt')) return null;
    final imdb = r.id.split(':').first;
    final q = 'SELECT ?article WHERE { ?item wdt:P345 "$imdb" . '
        '?article schema:about ?item ; '
        'schema:isPartOf <https://en.wikipedia.org/> . } LIMIT 1';
    final j = await host.fetch(
        Uri.https(
            'query.wikidata.org', '/sparql', <String, String>{'query': q}),
        headers: const <String, String>{
          'Accept': 'application/sparql-results+json'
        },
        ttl: const Duration(days: 7));
    final rows = (((j as Map)['results'] as Map?)?['bindings'] as List?) ??
        const <Object?>[];
    if (rows.isEmpty) return null;
    final article =
        (((rows.first as Map)['article'] as Map?)?['value'] as String?) ?? '';
    final title = Uri.decodeComponent(article.split('/wiki/').last);
    final s = await host.fetch(
        Uri.https('en.wikipedia.org',
            '/api/rest_v1/page/summary/${Uri.encodeComponent(title)}'),
        ttl: const Duration(days: 3));
    final m = s as Map;
    return <String, Object?>{
      'meta': <String, Object?>{
        'id': imdb,
        'imdb_id': imdb,
        'type': r.type,
        'name': m['title'] ?? title,
        'description': m['extract'] ?? '',
        if ((m['originalimage'] as Map?)?['source'] != null)
          'poster': (m['originalimage'] as Map)['source'],
        'links': <Object?>[
          <String, Object?>{
            'name': 'Wikipedia',
            'category': 'Wikipedia',
            'url': ((m['content_urls'] as Map?)?['desktop'] as Map?)?['page'] ??
                article,
          },
        ],
      },
    };
  }
}

/// One channel of an M3U playlist.
class M3uChannel {
  const M3uChannel(this.name, this.url, this.logo, this.group, this.tvgId);
  final String name;
  final String url;
  final String? logo;
  final String group;
  final String? tvgId;
}

/// Parses `#EXTINF` / URL pairs, leaving out geo-blocked, part-time and
/// non-HTTP(S) entries.
List<M3uChannel> parseM3u(String text) {
  final out = <M3uChannel>[];
  String? info;
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.startsWith('#EXTINF')) {
      info = line;
      continue;
    }
    if (line.isEmpty || line.startsWith('#') || info == null) continue;
    final i = info;
    info = null;
    if (!line.startsWith('http')) continue;
    String? attr(String a) => RegExp('$a="([^"]*)"').firstMatch(i)?.group(1);
    final comma = i.lastIndexOf(',');
    var name = comma < 0 ? '' : i.substring(comma + 1).trim();
    if (RegExp(r'\[(Geo-blocked|Not 24/7)\]|Ⓖ|Ⓨ').hasMatch(name)) continue;
    if (RegExp(r'youtube\.com|youtu\.be|twitch\.tv').hasMatch(line)) continue;
    name = name.replaceAll(RegExp(r'\s*[ⓈⓉⓂ]'), '').trim();
    if (name.isEmpty) continue;
    out.add(M3uChannel(name, line, attr('tvg-logo'), attr('group-title') ?? '',
        attr('tvg-id')));
  }
  return out;
}

List<M3uChannel> _parseIso(String s) => parseM3u(s);

abstract class _M3uAddon extends LocalAddon {
  const _M3uAddon();
  String get prefix;
  String get label;

  /// Playlist URL for a catalog id + genre.
  Uri playlist(String catalog);

  /// Channels of a catalog, optionally narrowed by genre (group).
  bool inGenre(M3uChannel c, String? genre) => true;

  Future<List<M3uChannel>> channels(LocalAddonHost host, String catalog) async {
    final text = await host.fetch(playlist(catalog),
        text: true, ttl: const Duration(hours: 12)) as String;
    if (text.length > 60000) return compute(_parseIso, text);
    return parseM3u(text);
  }

  static String _slug(String s) =>
      base64Url.encode(utf8.encode(s)).replaceAll('=', '');
  static String _unslug(String s) =>
      utf8.decode(base64Url.decode(base64Url.normalize(s)));

  String idOf(String catalog, M3uChannel c) =>
      '$prefix:$catalog:${_slug(c.tvgId?.isNotEmpty == true ? c.tvgId! : c.name)}';

  Map<String, Object?> preview(String catalog, M3uChannel c) =>
      <String, Object?>{
        'id': idOf(catalog, c),
        'type': 'tv',
        'name': c.name,
        if (c.logo != null && c.logo!.isNotEmpty) 'poster': c.logo,
        'posterShape': 'square',
        if (c.logo != null && c.logo!.isNotEmpty) 'logo': c.logo,
        'genres': <String>[
          for (final g in c.group.split(';'))
            if (g.isNotEmpty) g
        ],
        'description': '$label · ${c.group.replaceAll(';', ', ')}',
      };

  @override
  Future<Object?> handle(LocalRequest r, LocalAddonHost host) async {
    if (r.resource == 'catalog') {
      final list = await channels(host, r.id);
      final q = r.search?.toLowerCase();
      final seen = <String>{};
      final metas = <Object?>[];
      for (final c in list) {
        if (!inGenre(c, r.genre)) continue;
        if (q != null && !c.name.toLowerCase().contains(q)) continue;
        if (!seen.add(idOf(r.id, c))) continue;
        metas.add(preview(r.id, c));
      }
      return <String, Object?>{
        'metas': metas.skip(r.skip).take(100).toList(),
      };
    }
    if (r.resource != 'meta' && r.resource != 'stream') return null;
    final parts = r.id.split(':');
    if (parts.length != 3 || parts.first != prefix) return null;
    final want = _unslug(parts[2]);
    final list = await channels(host, parts[1]);
    final hits = list
        .where((c) => (c.tvgId?.isNotEmpty == true ? c.tvgId : c.name) == want)
        .toList();
    if (hits.isEmpty) return null;
    if (r.resource == 'meta') {
      return <String, Object?>{'meta': preview(parts[1], hits.first)};
    }
    return <String, Object?>{
      'streams': <Object?>[
        for (final c in hits)
          <String, Object?>{
            'url': c.url,
            'name': label,
            'title': c.name,
            'behaviorHints': <String, Object?>{'notWebReady': false},
          },
      ],
    };
  }
}

const iptvCategories = <String, String>{
  'news': 'News',
  'documentary': 'Documentary',
  'movies': 'Movies',
  'kids': 'Kids',
  'music': 'Music',
  'classic': 'Classic',
};

/// iptv-org's public lists of free channels (FAST services, public and
/// free-to-air broadcasters), by category.
class IptvOrgAddon extends _M3uAddon {
  const IptvOrgAddon();
  @override
  String get key => 'iptv-org';
  @override
  String get prefix => 'iptvorg';
  @override
  String get label => 'iptv-org';

  @override
  Uri playlist(String catalog) =>
      Uri.https('iptv-org.github.io', '/iptv/categories/$catalog.m3u');

  @override
  Map<String, Object?> get manifest => _manifest(
        key,
        'Free TV Channels (iptv-org)',
        'Free, public live channels: news, documentaries, movies, kids and '
            'music, from the iptv-org lists. Geo-blocked and part-time '
            'channels are left out.',
        resources: <Object?>['catalog', 'meta', 'stream'],
        types: const <String>['tv'],
        idPrefixes: <String>['$prefix:'],
        catalogs: <Object?>[
          for (final e in iptvCategories.entries)
            <String, Object?>{
              'type': 'tv',
              'id': e.key,
              'name': e.value,
              'extra': <Object?>[
                <String, Object?>{'name': 'search'},
                <String, Object?>{'name': 'skip'},
              ],
            },
        ],
        pro: const <String, Object?>{'category': 'tv', 'streams': 'direct'},
      );
}

const freeTvCountries = <String>[
  'UK',
  'USA',
  'Canada',
  'Australia',
  'Ireland',
  'Germany',
  'France',
  'Italy',
  'Spain',
  'Portugal',
  'Netherlands',
  'Belgium',
  'Austria',
  'Sweden',
  'Denmark',
  'Finland',
  'Greece',
  'Turkey',
  'India',
  'Korea',
  '日本 / Japan',
  'China',
  'Taiwan',
  'Brazil',
  'Argentina',
  'Mexico',
  'Chile',
  'News',
  'Business',
];

/// Free-TV/IPTV: only free-to-air channels, by country.
class FreeTvAddon extends _M3uAddon {
  const FreeTvAddon();
  @override
  String get key => 'free-tv';
  @override
  String get prefix => 'freetv';
  @override
  String get label => 'Free-TV';

  @override
  Uri playlist(String catalog) => Uri.https(
      'raw.githubusercontent.com', '/Free-TV/IPTV/master/playlist.m3u8');

  @override
  bool inGenre(M3uChannel c, String? genre) =>
      !c.group.startsWith('VOD') && (genre == null || c.group == genre);

  @override
  Map<String, Object?> get manifest => _manifest(
        key,
        'Free-to-air TV',
        'Free-to-air broadcasters from around the world (the Free-TV/IPTV '
            'list), by country.',
        resources: <Object?>['catalog', 'meta', 'stream'],
        types: const <String>['tv'],
        idPrefixes: <String>['$prefix:'],
        catalogs: <Object?>[
          <String, Object?>{
            'type': 'tv',
            'id': 'fta',
            'name': 'Free-to-air TV',
            'extra': <Object?>[
              <String, Object?>{'name': 'genre', 'options': freeTvCountries},
              <String, Object?>{'name': 'search'},
              <String, Object?>{'name': 'skip'},
            ],
          },
        ],
        pro: const <String, Object?>{'category': 'tv', 'streams': 'direct'},
      );
}

/// Kitsu's anime database: trending and popular catalogs (or search only),
/// with `kitsu:` ids that anime stream add-ons understand.
class KitsuAddon extends LocalAddon {
  const KitsuAddon({this.searchOnly = false});
  final bool searchOnly;

  @override
  String get key => searchOnly ? 'kitsu-search' : 'kitsu-anime';

  @override
  Map<String, Object?> get manifest => _manifest(
        key,
        searchOnly ? 'Anime Search (Kitsu)' : 'Kitsu Anime',
        searchOnly
            ? 'Find any anime by name in the Kitsu database.'
            : 'Trending, popular and top-rated anime from Kitsu.',
        resources: <Object?>[
          'catalog',
          <String, Object?>{
            'name': 'meta',
            'types': <String>['series', 'movie'],
            'idPrefixes': <String>['kitsu:'],
          },
        ],
        types: const <String>['series', 'movie', 'anime'],
        idPrefixes: const <String>['kitsu:'],
        catalogs: searchOnly
            ? <Object?>[
                <String, Object?>{
                  'type': 'series',
                  'id': 'kitsu-search',
                  'name': 'Anime',
                  'extra': <Object?>[
                    <String, Object?>{'name': 'search', 'isRequired': true},
                  ],
                  'extraRequired': <String>['search'],
                },
              ]
            : <Object?>[
                for (final c in const <(String, String)>[
                  ('kitsu-trending', 'Trending anime'),
                  ('kitsu-popular', 'Most popular anime'),
                  ('kitsu-top', 'Top rated anime'),
                ])
                  <String, Object?>{
                    'type': 'series',
                    'id': c.$1,
                    'name': c.$2,
                    'extra': <Object?>[
                      <String, Object?>{'name': 'skip'},
                    ],
                  },
              ],
        pro: const <String, Object?>{'category': 'anime'},
      );

  static Map<String, Object?> preview(Map d) {
    final a = d['attributes'] as Map? ?? const <String, Object?>{};
    final sub = a['subtype']?.toString() ?? 'TV';
    final rating = double.tryParse('${a['averageRating']}');
    return <String, Object?>{
      'id': 'kitsu:${d['id']}',
      'type': sub == 'movie' ? 'movie' : 'series',
      'name': a['canonicalTitle'] ?? '',
      'poster': (a['posterImage'] as Map?)?['medium'],
      if ((a['coverImage'] as Map?)?['large'] != null)
        'background': (a['coverImage'] as Map)['large'],
      'description': a['synopsis'] ?? '',
      'releaseInfo': (a['startDate']?.toString() ?? '').split('-').first,
      if (rating != null) 'imdbRating': (rating / 10).toStringAsFixed(1),
    };
  }

  @override
  Future<Object?> handle(LocalRequest r, LocalAddonHost host) async {
    if (r.resource == 'catalog') {
      final Uri uri;
      final page = <String, String>{
        'page[limit]': '20',
        'page[offset]': '${r.skip}',
      };
      if (r.search != null) {
        uri = Uri.https('kitsu.io', '/api/edge/anime',
            <String, String>{'filter[text]': r.search!, ...page});
      } else if (searchOnly) {
        return <String, Object?>{'metas': const <Object?>[]};
      } else if (r.id == 'kitsu-trending') {
        if (r.skip > 0) return <String, Object?>{'metas': const <Object?>[]};
        uri = Uri.https('kitsu.io', '/api/edge/trending/anime',
            const <String, String>{'limit': '20'});
      } else {
        uri = Uri.https('kitsu.io', '/api/edge/anime', <String, String>{
          'sort': r.id == 'kitsu-top' ? 'ratingRank' : 'popularityRank',
          ...page,
        });
      }
      final j = await host.fetch(uri,
          headers: const <String, String>{'Accept': 'application/vnd.api+json'},
          ttl: const Duration(hours: 6));
      return <String, Object?>{
        'metas': <Object?>[
          for (final d in ((j as Map)['data'] as List? ?? const <Object?>[]))
            preview(d as Map),
        ],
      };
    }
    if (r.resource != 'meta' || !r.id.startsWith('kitsu:')) return null;
    final id = r.id.split(':')[1];
    final j = await host.fetch(Uri.https('kitsu.io', '/api/edge/anime/$id'),
        headers: const <String, String>{'Accept': 'application/vnd.api+json'},
        ttl: const Duration(days: 1));
    final d = (j as Map)['data'] as Map;
    final m = preview(d);
    final count = ((d['attributes'] as Map?)?['episodeCount'] as int?) ?? 0;
    return <String, Object?>{
      'meta': <String, Object?>{
        ...m,
        if (m['type'] == 'series')
          'videos': <Object?>[
            for (var e = 1; e <= (count == 0 ? 12 : count.clamp(1, 2000)); e++)
              <String, Object?>{
                'id': 'kitsu:$id:$e',
                'title': 'Episode $e',
                'season': 1,
                'episode': e,
              },
          ],
      },
    };
  }
}
