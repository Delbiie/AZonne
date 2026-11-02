import 'local_host.dart';

const _img = 'https://image.tmdb.org/t/p';

const tmdbMovieGenres = <int, String>{
  28: 'Action',
  12: 'Adventure',
  16: 'Animation',
  35: 'Comedy',
  80: 'Crime',
  99: 'Documentary',
  18: 'Drama',
  10751: 'Family',
  14: 'Fantasy',
  36: 'History',
  27: 'Horror',
  10402: 'Music',
  9648: 'Mystery',
  10749: 'Romance',
  878: 'Science Fiction',
  53: 'Thriller',
  10752: 'War',
  37: 'Western',
};
const tmdbTvGenres = <int, String>{
  10759: 'Action & Adventure',
  16: 'Animation',
  35: 'Comedy',
  80: 'Crime',
  99: 'Documentary',
  18: 'Drama',
  10751: 'Family',
  10762: 'Kids',
  9648: 'Mystery',
  10764: 'Reality',
  10765: 'Sci-Fi & Fantasy',
  10768: 'War & Politics',
  37: 'Western',
};

String? _year(Object? date) {
  final s = date?.toString() ?? '';
  return s.length >= 4 ? s.substring(0, 4) : null;
}

/// A TMDB list result as a Stremio meta preview (`tmdb:{id}`).
Map<String, Object?> tmdbPreview(Map r, String type) {
  final genres = type == 'movie' ? tmdbMovieGenres : tmdbTvGenres;
  return <String, Object?>{
    'id': 'tmdb:${r['id']}',
    'type': type,
    'name': r['title'] ?? r['name'] ?? '',
    if (r['poster_path'] != null) 'poster': '$_img/w342${r['poster_path']}',
    if (r['backdrop_path'] != null)
      'background': '$_img/w780${r['backdrop_path']}',
    'description': r['overview'] ?? '',
    'releaseInfo': _year(r['release_date'] ?? r['first_air_date']),
    'moviedb_id': r['id'],
    'genres': <String>[
      for (final g in (r['genre_ids'] as List? ?? const <Object?>[]))
        if (genres[g] != null) genres[g]!,
    ],
  };
}

/// A full meta for `tmdb:{id}` or `tt…`: IMDb id, trailers, and for series
/// every episode (`tmdb:{id}:{season}:{episode}`).
Future<Map<String, Object?>?> tmdbFullMeta(
    LocalAddonHost host, String type, String id) async {
  final tv = type != 'movie';
  int? tmdbId;
  if (id.startsWith('tmdb:')) {
    tmdbId = int.tryParse(id.substring(5).split(':').first);
  } else if (id.startsWith('tt')) {
    final f = await host.tmdb('/find/${id.split(':').first}',
        const <String, String>{'external_source': 'imdb_id'});
    final list = (f[tv ? 'tv_results' : 'movie_results'] as List?) ?? const [];
    if (list.isNotEmpty) tmdbId = (list.first as Map)['id'] as int?;
  }
  if (tmdbId == null) return null;
  final base = tv ? '/tv/$tmdbId' : '/movie/$tmdbId';
  final d = await host.tmdb(base,
      const <String, String>{'append_to_response': 'external_ids,videos'});
  final imdb = (d['external_ids'] as Map?)?['imdb_id'] ?? d['imdb_id'];
  final videos = <Map<String, Object?>>[];
  if (tv) {
    final seasons = <int>[
      for (final s in (d['seasons'] as List? ?? const <Object?>[]))
        if (((s as Map)['season_number'] as int? ?? 0) > 0)
          s['season_number'] as int,
    ];
    for (var i = 0; i < seasons.length; i += 18) {
      final chunk = seasons.skip(i).take(18);
      final sd = await host.tmdb(base, <String, String>{
        'append_to_response': chunk.map((n) => 'season/$n').join(','),
      });
      for (final n in chunk) {
        final season = sd['season/$n'] as Map?;
        for (final e in (season?['episodes'] as List? ?? const <Object?>[])) {
          final m = e as Map;
          videos.add(<String, Object?>{
            'id': 'tmdb:$tmdbId:$n:${m['episode_number']}',
            'title': m['name'] ?? 'Episode ${m['episode_number']}',
            'season': n,
            'episode': m['episode_number'],
            'released': m['air_date'],
            'overview': m['overview'],
            if (m['still_path'] != null)
              'thumbnail': '$_img/w300${m['still_path']}',
          });
        }
      }
    }
  }
  final trailers = <Map<String, Object?>>[
    for (final v
        in ((d['videos'] as Map?)?['results'] as List? ?? const <Object?>[]))
      if ((v as Map)['site'] == 'YouTube' && v['type'] == 'Trailer')
        <String, Object?>{'source': v['key'], 'type': 'Trailer'},
  ];
  return <String, Object?>{
    ...tmdbPreview(d, tv ? 'series' : 'movie'),
    'genres': <String>[
      for (final g in (d['genres'] as List? ?? const <Object?>[]))
        (g as Map)['name'].toString(),
    ],
    if (imdb is String && imdb.isNotEmpty) 'imdb_id': imdb,
    if (d['runtime'] != null) 'runtime': '${d['runtime']} min',
    'trailers': trailers,
    if (tv) 'videos': videos,
  };
}

/// One catalog of a TMDB add-on.
class TmdbCatalog {
  const TmdbCatalog(this.id, this.type, this.name, this.path,
      {this.query = const <String, String>{},
      this.genres = false,
      this.searchOnly = false});
  final String id;
  final String type; // movie | series
  final String name;
  final String path; // e.g. /trending/movie/week; '' for search
  final Map<String, String> query;
  final bool genres;
  final bool searchOnly;

  Map<String, Object?> get manifest => <String, Object?>{
        'type': type,
        'id': id,
        'name': name,
        'extra': <Object?>[
          if (searchOnly)
            <String, Object?>{'name': 'search', 'isRequired': true}
          else ...<Object?>[
            if (genres)
              <String, Object?>{
                'name': 'genre',
                'options': (type == 'movie' ? tmdbMovieGenres : tmdbTvGenres)
                    .values
                    .toList(),
              },
            <String, Object?>{'name': 'skip'},
          ],
        ],
        if (searchOnly) 'extraRequired': <String>['search'],
      };
}

/// A built-in add-on serving TMDB lists as catalogs and TMDB metas for its
/// `tmdb:` ids (with IMDb ids, so every stream add-on can play them).
class TmdbAddon extends LocalAddon {
  const TmdbAddon({
    required this.key,
    required this.name,
    required this.description,
    required this.catalogs,
    this.category,
    this.metaForImdb = false,
  });

  @override
  final String key;
  final String name;
  final String description;
  final List<TmdbCatalog> catalogs;
  final String? category;

  /// Also answers meta for IMDb ids (the Metadata add-on).
  final bool metaForImdb;

  @override
  Map<String, Object?> get manifest => <String, Object?>{
        'id': 'pro.local.$key',
        'version': '4.3.0',
        'name': name,
        'description': description,
        'types': <String>{for (final c in catalogs) c.type, 'movie', 'series'}
            .toList(),
        'catalogs': <Object?>[for (final c in catalogs) c.manifest],
        'resources': <Object?>[
          if (catalogs.isNotEmpty) 'catalog',
          <String, Object?>{
            'name': 'meta',
            'types': <String>['movie', 'series'],
            'idPrefixes': <String>['tmdb:', if (metaForImdb) 'tt'],
          },
        ],
        'idPrefixes': <String>['tmdb:', if (metaForImdb) 'tt'],
        'behaviorHints': <String, Object?>{},
        'pro': <String, Object?>{
          'local': true,
          if (category != null) 'category': category,
        },
      };

  @override
  Future<Object?> handle(LocalRequest r, LocalAddonHost host) async {
    if (r.resource == 'meta') {
      final m = await tmdbFullMeta(host, r.type, r.id);
      return m == null ? null : <String, Object?>{'meta': m};
    }
    if (r.resource != 'catalog') return null;
    final c = catalogs.where((c) => c.id == r.id && c.type == r.type);
    if (c.isEmpty) return null;
    final cat = c.first;
    final page = '${r.skip ~/ 20 + 1}';
    final kind = cat.type == 'movie' ? 'movie' : 'tv';
    final Map<String, dynamic> json;
    if (cat.searchOnly || r.search != null) {
      final q = r.search;
      if (q == null) return <String, Object?>{'metas': const <Object?>[]};
      json = await host.tmdb('/search/$kind',
          <String, String>{'query': q, 'page': page, 'include_adult': 'false'});
    } else {
      final query = <String, String>{...cat.query, 'page': page};
      var path = cat.path;
      final genre = r.genre;
      if (genre != null) {
        final map = cat.type == 'movie' ? tmdbMovieGenres : tmdbTvGenres;
        final gid = map.entries.where((e) => e.value == genre);
        if (gid.isNotEmpty) {
          path = '/discover/$kind';
          query['with_genres'] = <String>{
            ...?query['with_genres']?.split(','),
            '${gid.first.key}',
          }.join(',');
          query.putIfAbsent('sort_by', () => 'popularity.desc');
        }
      }
      json = await host.tmdb(path, query);
    }
    return <String, Object?>{
      'metas': <Object?>[
        for (final x in (json['results'] as List? ?? const <Object?>[]))
          if ((x as Map)['adult'] != true) tmdbPreview(x, cat.type),
      ],
    };
  }
}

const _discoverMovie = '/discover/movie';
const _discoverTv = '/discover/tv';

const tmdbTrendingAddon = TmdbAddon(
  key: 'tmdb-trending',
  name: 'TMDB Trending',
  description: 'What the world is watching this week, from TMDB.',
  category: 'catalogs',
  catalogs: <TmdbCatalog>[
    TmdbCatalog('trending', 'movie', 'Trending movies', '/trending/movie/week'),
    TmdbCatalog('trending', 'series', 'Trending series', '/trending/tv/week'),
    TmdbCatalog('top', 'movie', 'Top rated movies', '/movie/top_rated'),
    TmdbCatalog('top', 'series', 'Top rated series', '/tv/top_rated'),
  ],
);

const tmdbGenresAddon = TmdbAddon(
  key: 'tmdb-genres',
  name: 'TMDB Genres',
  description: 'Popular movies and series by genre, from TMDB.',
  category: 'catalogs',
  catalogs: <TmdbCatalog>[
    TmdbCatalog('genres', 'movie', 'Movies by genre', _discoverMovie,
        query: <String, String>{'sort_by': 'popularity.desc'}, genres: true),
    TmdbCatalog('genres', 'series', 'Series by genre', _discoverTv,
        query: <String, String>{'sort_by': 'popularity.desc'}, genres: true),
  ],
);

const tmdbSearchAddon = TmdbAddon(
  key: 'tmdb-search',
  name: 'TMDB Search',
  description: 'Search every movie and series on TMDB.',
  category: 'searchOnly',
  catalogs: <TmdbCatalog>[
    TmdbCatalog('search', 'movie', 'TMDB movies', '', searchOnly: true),
    TmdbCatalog('search', 'series', 'TMDB series', '', searchOnly: true),
  ],
);

const tmdbAnimeAddon = TmdbAddon(
  key: 'tmdb-anime',
  name: 'TMDB Anime',
  description: 'Japanese animation, series and films, from TMDB.',
  category: 'anime',
  catalogs: <TmdbCatalog>[
    TmdbCatalog('anime-popular', 'series', 'Popular anime series', _discoverTv,
        query: <String, String>{
          'with_genres': '16',
          'with_original_language': 'ja',
          'sort_by': 'popularity.desc',
        }),
    TmdbCatalog('anime-films', 'movie', 'Anime films', _discoverMovie,
        query: <String, String>{
          'with_genres': '16',
          'with_original_language': 'ja',
          'sort_by': 'popularity.desc',
        }),
    TmdbCatalog('anime-top', 'series', 'Top rated anime', _discoverTv,
        query: <String, String>{
          'with_genres': '16',
          'with_original_language': 'ja',
          'sort_by': 'vote_average.desc',
          'vote_count.gte': '300',
        }),
  ],
);

TmdbCatalog _lang(String id, String type, String name, String lang,
        [Map<String, String> more = const <String, String>{}]) =>
    TmdbCatalog(id, type, name, type == 'movie' ? _discoverMovie : _discoverTv,
        query: <String, String>{
          'with_original_language': lang,
          'sort_by': 'popularity.desc',
          'vote_count.gte': '20',
          ...more,
        });

final tmdbAsiaAddon = TmdbAddon(
  key: 'tmdb-asia',
  name: 'Asian Cinema & Drama',
  description: 'K-dramas, Bollywood, Japanese, Chinese and Thai titles, '
      'from TMDB.',
  category: 'regional',
  catalogs: <TmdbCatalog>[
    _lang('kdrama', 'series', 'K-dramas', 'ko'),
    _lang('korean', 'movie', 'Korean films', 'ko'),
    _lang('bollywood', 'movie', 'Bollywood', 'hi'),
    _lang('japanese', 'movie', 'Japanese films', 'ja',
        <String, String>{'without_genres': '16'}),
    _lang('cdrama', 'series', 'C-dramas', 'zh'),
    _lang('thai', 'movie', 'Thai films', 'th'),
  ],
);

final tmdbWorldAddon = TmdbAddon(
  key: 'tmdb-world',
  name: 'World Cinema',
  description: 'Spanish, French, German, Italian, Turkish and Brazilian '
      'titles, from TMDB.',
  category: 'regional',
  catalogs: <TmdbCatalog>[
    _lang('spanish', 'movie', 'Spanish-language films', 'es'),
    _lang('french', 'movie', 'French films', 'fr'),
    _lang('german', 'series', 'German series', 'de'),
    _lang('italian', 'movie', 'Italian films', 'it'),
    _lang('turkish', 'series', 'Turkish series', 'tr'),
    _lang('brazil', 'movie', 'Brazilian films', 'pt',
        <String, String>{'region': 'BR'}),
  ],
);

const tmdbInfoAddon = TmdbAddon(
  key: 'tmdb-info',
  name: 'TMDB Info',
  description: 'Details, IMDb ids, episodes and trailers for any title, '
      'from TMDB.',
  category: 'metadata',
  catalogs: <TmdbCatalog>[],
  metaForImdb: true,
);
