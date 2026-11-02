import 'dart:async';

import 'bencode.dart';
import 'local_host.dart';

import '../../l10n/number_format.dart';
String _fmtSize(int b) => b >= 1 << 30
    ? '${(b / (1 << 30)).toLocalFixed(2)} GB'
    : '${(b / (1 << 20)).toLocalFixed(0)} MB';

String _stripHtml(String s) => s
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&nbsp;', ' ')
    .trim();

String _first(Object? v) =>
    v is List ? (v.isEmpty ? '' : v.first.toString()) : (v?.toString() ?? '');

const archiveSubjects = <String>[
  'Comedy',
  'Drama',
  'Horror',
  'Science Fiction',
  'Film Noir',
  'Western',
  'Silent',
  'Mystery',
  'Crime',
  'Adventure',
  'Romance',
  'War',
];

/// Internet Archive helpers shared by the IA add-ons.
class Archive {
  static Uri search(String q,
          {int rows = 40, int start = 0, String sort = 'downloads desc'}) =>
      Uri.https('archive.org', '/advancedsearch.php', <String, Object>{
        'q': q,
        'fl[]': <String>['identifier', 'title', 'year', 'description'],
        'sort[]': sort,
        'rows': '$rows',
        'page': '${start ~/ rows + 1}',
        'output': 'json',
      });

  static String poster(String id) => 'https://archive.org/services/img/$id';

  static Future<Map<String, dynamic>> metadata(
      LocalAddonHost host, String id) async {
    final j = await host.fetch(Uri.https('archive.org', '/metadata/$id'),
        ttl: const Duration(days: 1));
    return Map<String, dynamic>.from(j as Map);
  }

  static String download(String id, String name) =>
      'https://archive.org/download/$id/${name.split('/').map(Uri.encodeComponent).join('/')}';

  static Map<String, Object?> preview(Map d) {
    final id = d['identifier'].toString();
    final desc = _stripHtml(_first(d['description']));
    return <String, Object?>{
      'id': 'archive:$id',
      'type': 'movie',
      'name': _first(d['title']),
      'poster': poster(id),
      'posterShape': 'poster',
      if (d['year'] != null) 'releaseInfo': '${d['year']}',
      'description': desc.length > 400 ? '${desc.substring(0, 400)}…' : desc,
    };
  }

  /// The IA item matching an IMDb title (via Cinemeta's name and year), in
  /// the public-domain feature film collection. Null when none matches.
  static Future<String?> itemForImdb(
      LocalAddonHost host, String type, String imdb) async {
    if (type != 'movie') return null;
    final meta = await host.fetch(
        Uri.parse('https://v3-cinemeta.strem.io/meta/movie/$imdb.json'),
        ttl: const Duration(days: 3));
    final m = (meta as Map?)?['meta'] as Map?;
    final name = m?['name']?.toString();
    final year = int.tryParse(
        '${m?['year'] ?? m?['releaseInfo'] ?? ''}'.split(RegExp(r'\D')).first);
    if (name == null || name.isEmpty) return null;
    final clean = name.replaceAll('"', '');
    final q = 'title:("$clean") AND collection:(feature_films) AND '
        'mediatype:(movies)${year == null ? '' : ' AND year:[${year - 1} TO ${year + 1}]'}';
    final j =
        await host.fetch(search(q, rows: 5), ttl: const Duration(days: 3));
    final docs = ((j as Map)['response'] as Map?)?['docs'] as List? ?? const [];
    String norm(String s) =>
        s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    for (final d in docs) {
      final t = norm(_first((d as Map)['title']));
      if (t == norm(clean) || t.startsWith(norm(clean))) {
        final id = d['identifier'].toString();
        // Dark (withdrawn) items and ones without a video file are skipped.
        final md = await metadata(host, id);
        if (md['is_dark'] == true || videoFiles(md).isEmpty) continue;
        return id;
      }
    }
    return null;
  }

  /// The item id behind a request id (`archive:x` or `tt…`).
  static Future<String?> itemFor(
      LocalAddonHost host, String type, String id) async {
    if (id.startsWith('archive:')) return id.substring(8);
    if (id.startsWith('tt')) {
      return itemForImdb(host, type, id.split(':').first);
    }
    return null;
  }

  static List<Map> videoFiles(Map<String, dynamic> md) {
    final files = <Map>[
      for (final f in (md['files'] as List? ?? const <Object?>[]))
        if (RegExp(r'\.(mp4|m4v|webm|ogv|mkv)$', caseSensitive: false)
            .hasMatch((f as Map)['name'].toString()))
          f,
    ];
    int size(Map f) => int.tryParse('${f['size'] ?? 0}') ?? 0;
    int rank(Map f) {
      final n = f['name'].toString().toLowerCase();
      if (n.endsWith('.mp4') && !n.contains('512kb')) return 0;
      if (n.endsWith('.mp4') || n.endsWith('.m4v')) return 1;
      return 2;
    }

    files.sort((a, b) => rank(a) != rank(b)
        ? rank(a).compareTo(rank(b))
        : size(b).compareTo(size(a)));
    return files;
  }
}

Map<String, Object?> _manifest(String key, String name, String description,
        {required List<Object?> resources,
        List<Object?> catalogs = const <Object?>[],
        List<String> types = const <String>['movie'],
        List<String> idPrefixes = const <String>['archive:', 'tt'],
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

/// Public-domain feature films from the Internet Archive: catalogs, metas
/// and direct MP4 streams (also for IMDb ids it can match).
class ArchiveFilmsAddon extends LocalAddon {
  const ArchiveFilmsAddon();
  @override
  String get key => 'archive-films';

  @override
  Map<String, Object?> get manifest => _manifest(
        key,
        'Internet Archive Films',
        'Public-domain feature films from archive.org, streamed directly.',
        resources: <Object?>['catalog', 'meta', 'stream'],
        catalogs: <Object?>[
          <String, Object?>{
            'type': 'movie',
            'id': 'archive-popular',
            'name': 'Public-domain classics',
            'extra': <Object?>[
              <String, Object?>{'name': 'genre', 'options': archiveSubjects},
              <String, Object?>{'name': 'search'},
              <String, Object?>{'name': 'skip'},
            ],
          },
          <String, Object?>{
            'type': 'movie',
            'id': 'archive-new',
            'name': 'Newly added to the Archive',
            'extra': <Object?>[
              <String, Object?>{'name': 'skip'},
            ],
          },
        ],
        pro: <String, Object?>{'streams': 'direct'},
      );

  @override
  Future<Object?> handle(LocalRequest r, LocalAddonHost host) async {
    switch (r.resource) {
      case 'catalog':
        var q = 'collection:(feature_films) AND mediatype:(movies)';
        if (r.genre != null) q += ' AND subject:("${r.genre}")';
        if (r.search != null) {
          q += ' AND title:(${r.search!.replaceAll(RegExp(r'[():"]'), ' ')})';
        }
        final j = await host.fetch(
            Archive.search(q,
                start: r.skip,
                sort: r.id == 'archive-new'
                    ? 'addeddate desc'
                    : 'downloads desc'),
            ttl: const Duration(hours: 12));
        final docs =
            ((j as Map)['response'] as Map?)?['docs'] as List? ?? const [];
        return <String, Object?>{
          'metas': <Object?>[for (final d in docs) Archive.preview(d as Map)],
        };
      case 'meta':
        if (!r.id.startsWith('archive:')) return null;
        final id = r.id.substring(8);
        final md = await Archive.metadata(host, id);
        if (md['is_dark'] == true) return null;
        final m = md['metadata'] as Map? ?? const <String, Object?>{};
        return <String, Object?>{
          'meta': <String, Object?>{
            ...Archive.preview(<String, Object?>{...m, 'identifier': id}),
            'description': _stripHtml(_first(m['description'])),
            if (m['runtime'] != null) 'runtime': _first(m['runtime']),
            'genres': <String>[
              for (final s in (m['subject'] is List
                      ? m['subject'] as List
                      : _first(m['subject']).split(';'))
                  .take(4))
                s.toString().trim(),
            ],
          },
        };
      case 'stream':
        final id = await Archive.itemFor(host, r.type, r.id);
        if (id == null) return <String, Object?>{'streams': const <Object?>[]};
        final md = await Archive.metadata(host, id);
        final title = _first((md['metadata'] as Map?)?['title']);
        return <String, Object?>{
          'streams': <Object?>[
            for (final f in Archive.videoFiles(md).take(3))
              <String, Object?>{
                'url': Archive.download(id, f['name'].toString()),
                'name': 'Internet Archive',
                'title': '$title\n${f['name']}'
                    '${f['size'] == null ? '' : ' · ${_fmtSize(int.parse('${f['size']}'))}'}'
                    '${f['height'] == null ? '' : ' · ${f['height']}p'}',
                'behaviorHints': <String, Object?>{
                  'filename': f['name'].toString().split('/').last,
                  if (f['size'] != null)
                    'videoSize': int.tryParse('${f['size']}'),
                  'bingeGroup': 'archive-$id',
                },
              },
          ],
        };
    }
    return null;
  }
}

/// The Internet Archive's own torrents for its public-domain films: each
/// item's `{id}_archive.torrent`, parsed for the info-hash, the video's file
/// index and the trackers, so the built-in engine streams it.
class ArchiveTorrentsAddon extends LocalAddon {
  const ArchiveTorrentsAddon();
  @override
  String get key => 'archive-torrents';

  @override
  Map<String, Object?> get manifest => _manifest(
        key,
        'Internet Archive Torrents',
        'Peer-to-peer copies of public-domain films from archive.org, '
            'with the Archive as a web seed.',
        resources: <Object?>['stream'],
        pro: <String, Object?>{'streams': 'torrent'},
      );

  static final Map<String, TorrentInfo> _torrents = <String, TorrentInfo>{};

  @override
  Future<Object?> handle(LocalRequest r, LocalAddonHost host) async {
    if (r.resource != 'stream') return null;
    final id = await Archive.itemFor(host, r.type, r.id);
    if (id == null) return <String, Object?>{'streams': const <Object?>[]};
    final t = _torrents[id] ??= parseTorrent(await host
        .bytes(Uri.parse(Archive.download(id, '${id}_archive.torrent'))));
    final video = t.mainVideo;
    if (video == null) return <String, Object?>{'streams': const <Object?>[]};
    return <String, Object?>{
      'streams': <Object?>[
        <String, Object?>{
          'infoHash': t.infoHash,
          'fileIdx': video.$1,
          'name': 'IA Torrent',
          'title': '${t.name}\n${video.$2} · ${_fmtSize(video.$3)}',
          'sources': <String>[
            for (final tr in t.trackers) 'tracker:$tr',
            'dht:${t.infoHash}',
          ],
          'behaviorHints': <String, Object?>{
            'filename': video.$2.split('/').last,
            'videoSize': video.$3,
            'bingeGroup': 'archive-torrent-$id',
            'torrentUrl': Archive.download(id, '${id}_archive.torrent'),
          },
        },
      ],
    };
  }
}

/// Subtitle files in Internet Archive items (and open movies).
class ArchiveCaptionsAddon extends LocalAddon {
  const ArchiveCaptionsAddon();
  @override
  String get key => 'archive-captions';

  @override
  Map<String, Object?> get manifest => _manifest(
        key,
        'Archive & Open Movie Captions',
        'Subtitles shipped with public-domain films on archive.org and with '
            'the Blender open movies.',
        resources: <Object?>['subtitles'],
        idPrefixes: const <String>['archive:', 'tt', 'openmovie:'],
      );

  static String langOf(String file) {
    final m = RegExp(r'[._ -]([a-z]{2,3})(?:[._-](?:forced|sdh))?\.(srt|vtt)$',
            caseSensitive: false)
        .firstMatch(file);
    final code = m?[1]?.toLowerCase();
    const known = <String, String>{
      'en': 'eng',
      'eng': 'eng',
      'english': 'eng',
      'es': 'spa',
      'spa': 'spa',
      'fr': 'fre',
      'fre': 'fre',
      'de': 'ger',
      'ger': 'ger',
      'it': 'ita',
      'ita': 'ita',
      'nl': 'dut',
      'pt': 'por',
      'pl': 'pol',
      'ru': 'rus',
      'no': 'nor',
    };
    return known[code] ?? 'eng';
  }

  @override
  Future<Object?> handle(LocalRequest r, LocalAddonHost host) async {
    if (r.resource != 'subtitles') return null;
    final open = OpenMovies.find(r.id);
    if (open != null) {
      return <String, Object?>{
        'subtitles': <Object?>[
          for (final s in open.subs)
            <String, Object?>{
              'id': 'openmovie-${open.key}-${s.$1}',
              'url':
                  '${open.webSeed}${Uri.encodeComponent('${open.base}.${s.$1}.srt')}',
              'lang': s.$2,
            },
        ],
      };
    }
    final id = await Archive.itemFor(host, r.type, r.id);
    if (id == null) return <String, Object?>{'subtitles': const <Object?>[]};
    final md = await Archive.metadata(host, id);
    return <String, Object?>{
      'subtitles': <Object?>[
        for (final f in (md['files'] as List? ?? const <Object?>[]))
          if (RegExp(r'\.(srt|vtt)$', caseSensitive: false)
              .hasMatch((f as Map)['name'].toString()))
            <String, Object?>{
              'id': 'archive-$id-${f['name']}',
              'url': Archive.download(id, f['name'].toString()),
              'lang': langOf(f['name'].toString()),
            },
      ],
    };
  }
}

/// One of the Blender Foundation's open movies (CC BY).
class OpenMovie {
  const OpenMovie({
    required this.key,
    required this.name,
    required this.year,
    required this.description,
    this.imdb,
    this.webTorrent,
    this.base,
    this.ext = 'mp4',
    this.fileIdx,
    this.size,
    this.archive = const <(String, String)>[],
    this.subs = const <(String, String)>[],
    this.runtime,
  });
  final String key;
  final String name;
  final int year;
  final String description;
  final String? imdb;

  /// webtorrent.io sample torrent slug, its info-hash and folder name.
  final (String, String)? webTorrent;
  final String? base;
  final String ext;
  final int? fileIdx;
  final int? size;

  /// (IA item, file) direct copies.
  final List<(String, String)> archive;

  /// (code in file name, ISO 639-2).
  final List<(String, String)> subs;
  final String? runtime;

  String get id => imdb ?? 'openmovie:$key';
  String get webSeed =>
      'https://webtorrent.io/torrents/${Uri.encodeComponent(base ?? name)}/';
  String? get poster => imdb == null
      ? null
      : 'https://images.metahub.space/poster/medium/$imdb/img';
  String? get background => imdb == null
      ? null
      : 'https://images.metahub.space/background/medium/$imdb/img';
}

const _wtTrackers = <String>[
  'udp://tracker.opentrackr.org:1337',
  'udp://explodie.org:6969',
  'udp://tracker.leechers-paradise.org:6969',
  'udp://tracker.coppersurfer.tk:6969',
  'udp://tracker.empire-js.us:1337',
  'wss://tracker.openwebtorrent.com',
  'wss://tracker.btorrent.xyz',
];

abstract final class OpenMovies {
  static const all = <OpenMovie>[
    OpenMovie(
      key: 'sintel',
      name: 'Sintel',
      year: 2010,
      imdb: 'tt1727587',
      description: 'A lonely young woman, Sintel, helps and befriends a '
          'dragon, whom she calls Scales. Blender Foundation open movie.',
      webTorrent: ('sintel', '08ada5a7a6183aae1e09d831df6748d566095a10'),
      base: 'Sintel',
      fileIdx: 5,
      size: 129241752,
      archive: <(String, String)>[('Sintel', 'sintel-2048-stereo.mp4')],
      subs: <(String, String)>[
        ('en', 'eng'),
        ('de', 'ger'),
        ('es', 'spa'),
        ('fr', 'fre'),
        ('it', 'ita'),
        ('nl', 'dut'),
        ('pl', 'pol'),
        ('pt', 'por'),
        ('ru', 'rus'),
      ],
      runtime: '15 min',
    ),
    OpenMovie(
      key: 'big-buck-bunny',
      name: 'Big Buck Bunny',
      year: 2008,
      imdb: 'tt1254207',
      description: 'A giant rabbit takes revenge on three bullying rodents. '
          'Blender Foundation open movie.',
      webTorrent: (
        'big-buck-bunny',
        'dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c'
      ),
      base: 'Big Buck Bunny',
      fileIdx: 1,
      size: 276134947,
      archive: <(String, String)>[
        ('BigBuckBunny_124', 'Content/big_buck_bunny_720p_surround.mp4'),
      ],
      subs: <(String, String)>[('en', 'eng')],
      runtime: '10 min',
    ),
    OpenMovie(
      key: 'tears-of-steel',
      name: 'Tears of Steel',
      year: 2012,
      imdb: 'tt2285752',
      description: 'Warriors and scientists gather in Amsterdam to save the '
          'world from destructive robots. Blender Foundation open movie.',
      webTorrent: (
        'tears-of-steel',
        '209c8226b299b308beaf2b9cd3fb49212dbd13ec'
      ),
      base: 'Tears of Steel',
      ext: 'webm',
      fileIdx: 8,
      size: 571346576,
      archive: <(String, String)>[
        ('Tears-of-Steel', 'tears_of_steel_1080p.mp4'),
        ('Tears-of-Steel', 'tears_of_steel_720p.mp4'),
      ],
      subs: <(String, String)>[
        ('en', 'eng'),
        ('de', 'ger'),
        ('es', 'spa'),
        ('fr', 'fre'),
        ('it', 'ita'),
        ('nl', 'dut'),
        ('no', 'nor'),
        ('ru', 'rus'),
      ],
      runtime: '12 min',
    ),
    OpenMovie(
      key: 'cosmos-laundromat',
      name: 'Cosmos Laundromat',
      year: 2015,
      description: 'On a desolate island, a suicidal sheep named Franck '
          'meets his fate in a quirky salesman. Blender open movie.',
      webTorrent: (
        'cosmos-laundromat',
        'c9e15763f722f23e98a29decdfae341b98d53056'
      ),
      base: 'Cosmos Laundromat',
      fileIdx: 4,
      size: 220087570,
      subs: <(String, String)>[
        ('en', 'eng'),
        ('es', 'spa'),
        ('fr', 'fre'),
        ('it', 'ita'),
      ],
      runtime: '12 min',
    ),
    OpenMovie(
      key: 'elephants-dream',
      name: 'Elephants Dream',
      year: 2006,
      imdb: 'tt0807840',
      description: 'Two men explore a strange, endless machine. The first '
          'Blender open movie.',
      archive: <(String, String)>[
        ('ElephantsDream', 'ed_hd.mp4'),
        ('ElephantsDream', 'ed_1024.mp4'),
      ],
      runtime: '11 min',
    ),
  ];

  static OpenMovie? find(String id) {
    final base = id.split(':').length > 2 ? id : id;
    for (final m in all) {
      if (m.id == base || 'openmovie:${m.key}' == base) return m;
    }
    return null;
  }

  static Map<String, Object?> meta(OpenMovie m) => <String, Object?>{
        'id': m.id,
        'type': 'movie',
        'name': m.name,
        if (m.poster != null) 'poster': m.poster,
        if (m.background != null) 'background': m.background,
        'releaseInfo': '${m.year}',
        'description': m.description,
        'runtime': m.runtime,
        if (m.imdb != null) 'imdb_id': m.imdb,
        'genres': const <String>['Animation', 'Short', 'Open movie'],
      };
}

/// The Blender open movies: catalog, metas and direct HTTP streams (the
/// WebTorrent web seeds and archive.org copies), with their subtitles.
class OpenMoviesAddon extends LocalAddon {
  const OpenMoviesAddon();
  @override
  String get key => 'open-movies';

  @override
  Map<String, Object?> get manifest => _manifest(
        key,
        'Blender Open Movies',
        'Sintel, Big Buck Bunny, Tears of Steel and more: free, CC-licensed '
            'films, streamed directly.',
        resources: <Object?>['catalog', 'meta', 'stream'],
        catalogs: <Object?>[
          <String, Object?>{
            'type': 'movie',
            'id': 'open-movies',
            'name': 'Blender open movies',
          },
        ],
        idPrefixes: const <String>['tt', 'openmovie:'],
        pro: <String, Object?>{'streams': 'direct'},
      );

  @override
  Future<Object?> handle(LocalRequest r, LocalAddonHost host) async {
    switch (r.resource) {
      case 'catalog':
        return <String, Object?>{
          'metas': <Object?>[
            if (r.skip == 0)
              for (final m in OpenMovies.all) OpenMovies.meta(m),
          ],
        };
      case 'meta':
        final m = OpenMovies.find(r.id);
        return m == null ? null : <String, Object?>{'meta': OpenMovies.meta(m)};
      case 'stream':
        final m = OpenMovies.find(r.id);
        if (m == null) return <String, Object?>{'streams': const <Object?>[]};
        return <String, Object?>{
          'streams': <Object?>[
            if (m.base != null)
              <String, Object?>{
                'url':
                    '${m.webSeed}${Uri.encodeComponent('${m.base}.${m.ext}')}',
                'name': 'Open Movies',
                'title': '${m.name}\nWebTorrent seed · '
                    '${m.size == null ? '' : _fmtSize(m.size!)}',
                'behaviorHints': <String, Object?>{
                  'filename': '${m.base}.${m.ext}',
                  if (m.size != null) 'videoSize': m.size,
                },
              },
            for (final a in m.archive)
              <String, Object?>{
                'url': Archive.download(a.$1, a.$2),
                'name': 'Open Movies',
                'title': '${m.name}\narchive.org · ${a.$2.split('/').last}',
                'behaviorHints': <String, Object?>{
                  'filename': a.$2.split('/').last,
                },
              },
          ],
        };
    }
    return null;
  }
}

/// The same open movies over BitTorrent (WebTorrent's sample torrents).
class OpenMoviesTorrentsAddon extends LocalAddon {
  const OpenMoviesTorrentsAddon();
  @override
  String get key => 'open-movies-torrents';

  @override
  Map<String, Object?> get manifest => _manifest(
        key,
        'Open Movies Torrents',
        'Legal, well-seeded torrents of the Blender open movies.',
        resources: <Object?>['stream'],
        idPrefixes: const <String>['tt', 'openmovie:'],
        pro: <String, Object?>{'streams': 'torrent'},
      );

  @override
  Future<Object?> handle(LocalRequest r, LocalAddonHost host) async {
    if (r.resource != 'stream') return null;
    final m = OpenMovies.find(r.id);
    final wt = m?.webTorrent;
    if (m == null || wt == null) {
      return <String, Object?>{'streams': const <Object?>[]};
    }
    return <String, Object?>{
      'streams': <Object?>[
        <String, Object?>{
          'infoHash': wt.$2,
          'fileIdx': m.fileIdx,
          'name': 'Open Movies P2P',
          'title': '${m.name}\n${m.base}.${m.ext}'
              '${m.size == null ? '' : ' · ${_fmtSize(m.size!)}'}',
          'sources': <String>[
            for (final t in _wtTrackers) 'tracker:$t',
            'dht:${wt.$2}',
          ],
          'behaviorHints': <String, Object?>{
            'filename': '${m.base}.${m.ext}',
            if (m.size != null) 'videoSize': m.size,
            'torrentUrl': 'https://webtorrent.io/torrents/${wt.$1}.torrent',
          },
        },
      ],
    };
  }
}

/// OpenSubtitles' free REST search (no account or key needed), raw UTF-8
/// SRT downloads.
class OpenSubtitlesFreeAddon extends LocalAddon {
  const OpenSubtitlesFreeAddon();
  @override
  String get key => 'opensubtitles-free';

  @override
  Map<String, Object?> get manifest => _manifest(
        key,
        'OpenSubtitles (free)',
        'Subtitles in every language from OpenSubtitles.org, no account '
            'needed.',
        resources: <Object?>['subtitles'],
        types: const <String>['movie', 'series'],
        idPrefixes: const <String>['tt'],
      );

  @override
  Future<Object?> handle(LocalRequest r, LocalAddonHost host) async {
    if (r.resource != 'subtitles' || !r.id.startsWith('tt')) return null;
    final parts = r.id.split(':');
    final imdb = parts.first.substring(2);
    final path = parts.length == 3
        ? '/search/episode-${parts[2]}/imdbid-$imdb/season-${parts[1]}'
        : '/search/imdbid-$imdb';
    final j = await host.fetch(Uri.https('rest.opensubtitles.org', path),
        ttl: const Duration(hours: 12));
    final list = (j as List? ?? const <Object?>[]).whereType<Map>().toList()
      ..sort((a, b) => (int.tryParse('${b['SubDownloadsCnt']}') ?? 0)
          .compareTo(int.tryParse('${a['SubDownloadsCnt']}') ?? 0));
    final perLang = <String, int>{};
    final out = <Object?>[];
    for (final s in list) {
      if (s['SubFormat'] != 'srt' && s['SubFormat'] != 'vtt') continue;
      final lang = s['SubLanguageID']?.toString() ?? 'und';
      if ((perLang[lang] = (perLang[lang] ?? 0) + 1) > 3) continue;
      out.add(<String, Object?>{
        'id': 'os-${s['IDSubtitleFile']}',
        'url': 'https://dl.opensubtitles.org/en/download/subencoding-utf8/'
            'file/${s['IDSubtitleFile']}',
        'lang': lang,
      });
      if (out.length >= 60) break;
    }
    return <String, Object?>{'subtitles': out};
  }
}
