// Stremio add-on protocol models (https://github.com/Stremio/stremio-addon-sdk
// /blob/master/docs/api/responses). Parsing is lenient: add-ons in the wild
// send numbers as strings, omit fields and add their own, so nothing here
// throws on a missing or oddly typed field except a manifest with no id.

import 'addon_config.dart';
import '../sources/torrent_aggregator.dart'
    show extractInfoHashFromMagnet, mergeTorrentTrackers, normalizeInfoHash;

String? _str(Object? v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

List<String> _strList(Object? v) {
  if (v is List) {
    return v.map(_str).whereType<String>().toList(growable: false);
  }
  if (v is String && v.trim().isNotEmpty) return <String>[v.trim()];
  return const <String>[];
}

Map<String, dynamic> _map(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : const <String, dynamic>{};

bool _bool(Object? v) => v == true || v?.toString().toLowerCase() == 'true';

int? _int(Object? v) =>
    v is int ? v : (v is num ? v.toInt() : int.tryParse(v?.toString() ?? ''));

class ManifestFormatException implements Exception {
  ManifestFormatException(this.message);
  final String message;
  @override
  String toString() => 'ManifestFormatException: $message';
}

/// One `extra` a catalog takes: `search`, `genre`, `skip`, ...
class ExtraProp {
  const ExtraProp({
    required this.name,
    this.isRequired = false,
    this.options = const <String>[],
    this.optionsLimit,
  });

  factory ExtraProp.fromJson(Object? json) {
    if (json is String) return ExtraProp(name: json);
    final m = _map(json);
    return ExtraProp(
      name: _str(m['name']) ?? '',
      isRequired: m['isRequired'] == true,
      options: _strList(m['options']),
      optionsLimit: _int(m['optionsLimit']),
    );
  }

  final String name;
  final bool isRequired;
  final List<String> options;
  final int? optionsLimit;
}

class ManifestCatalog {
  const ManifestCatalog({
    required this.type,
    required this.id,
    required this.name,
    this.extra = const <ExtraProp>[],
  });

  factory ManifestCatalog.fromJson(Object? json) {
    final m = _map(json);
    final extra = <ExtraProp>[
      if (m['extra'] is List)
        for (final e in m['extra'] as List) ExtraProp.fromJson(e),
    ];
    // Legacy form: extraSupported / extraRequired lists of names.
    if (extra.isEmpty) {
      final required = _strList(m['extraRequired']).toSet();
      for (final name in _strList(m['extraSupported'])) {
        extra.add(ExtraProp(name: name, isRequired: required.contains(name)));
      }
    }
    final type = _str(m['type']) ?? '';
    final id = _str(m['id']) ?? '';
    return ManifestCatalog(
      type: type,
      id: id,
      name: _str(m['name']) ?? id,
      extra: extra.where((e) => e.name.isNotEmpty).toList(growable: false),
    );
  }

  final String type;
  final String id;
  final String name;
  final List<ExtraProp> extra;

  ExtraProp? extraNamed(String name) {
    for (final e in extra) {
      if (e.name == name) return e;
    }
    return null;
  }

  bool supportsExtra(String name) => extraNamed(name) != null;

  /// Whether the catalog needs an extra (other than [except]) to be shown.
  bool requiresExtraOtherThan(Set<String> except) =>
      extra.any((e) => e.isRequired && !except.contains(e.name));

  bool get supportsSearch => supportsExtra('search');

  /// Can be shown as a plain row (no required extras).
  /// Can be listed without the viewer typing anything: every required
  /// extra other than `search` has options, and the first is used (as
  /// Stremio's Discover does for a required genre).
  bool get isBrowsable => !extra
      .any((e) => e.isRequired && (e.name == 'search' || e.options.isEmpty));

  /// The required extras' first options, sent when nothing else is chosen.
  Map<String, String> get defaultExtra => <String, String>{
        for (final e in extra)
          if (e.isRequired && e.name != 'search' && e.options.isNotEmpty)
            e.name: e.options.first,
      };

  List<String> get genres => extraNamed('genre')?.options ?? const <String>[];
}

/// A resource the add-on serves; the short form is a bare name that inherits
/// the manifest's `types` and `idPrefixes`.
class ManifestResource {
  const ManifestResource({
    required this.name,
    this.types,
    this.idPrefixes,
  });

  factory ManifestResource.fromJson(Object? json) {
    if (json is String) return ManifestResource(name: json);
    final m = _map(json);
    return ManifestResource(
      name: _str(m['name']) ?? '',
      types: m.containsKey('types') ? _strList(m['types']) : null,
      idPrefixes:
          m.containsKey('idPrefixes') ? _strList(m['idPrefixes']) : null,
    );
  }

  final String name;
  final List<String>? types;
  final List<String>? idPrefixes;
}

class StremioManifest {
  const StremioManifest({
    required this.id,
    required this.name,
    required this.version,
    this.description = '',
    this.logo,
    this.background,
    this.types = const <String>[],
    this.idPrefixes,
    this.resources = const <ManifestResource>[],
    this.catalogs = const <ManifestCatalog>[],
    this.configurationRequired = false,
    this.configurable = false,
    this.configurationUrl,
    this.p2p = false,
    this.adult = false,
    this.raw = const <String, dynamic>{},
  });

  factory StremioManifest.fromJson(Object? json) {
    if (json is! Map) {
      throw ManifestFormatException('manifest is not a JSON object');
    }
    final m = Map<String, dynamic>.from(json);
    final id = _str(m['id']);
    if (id == null) throw ManifestFormatException('manifest has no id');
    final hints = _map(m['behaviorHints']);
    return StremioManifest(
      id: id,
      name: _str(m['name']) ?? id,
      version: _str(m['version']) ?? '0.0.0',
      description: _str(m['description']) ?? '',
      logo: _str(m['logo']),
      background: _str(m['background']),
      types: _strList(m['types']),
      idPrefixes:
          m.containsKey('idPrefixes') ? _strList(m['idPrefixes']) : null,
      resources: <ManifestResource>[
        if (m['resources'] is List)
          for (final r in m['resources'] as List) ManifestResource.fromJson(r),
      ].where((r) => r.name.isNotEmpty).toList(growable: false),
      catalogs: <ManifestCatalog>[
        if (m['catalogs'] is List)
          for (final c in m['catalogs'] as List) ManifestCatalog.fromJson(c),
      ]
          .where((c) => c.id.isNotEmpty && c.type.isNotEmpty)
          .toList(growable: false),
      configurationRequired: _bool(hints['configurationRequired']),
      configurable: _bool(hints['configurable']),
      configurationUrl: _str(hints['configurationURL']),
      p2p: _bool(hints['p2p']),
      adult: _bool(hints['adult']),
      raw: m,
    );
  }

  final String id;
  final String name;
  final String version;
  final String description;
  final String? logo;
  final String? background;
  final List<String> types;
  final List<String>? idPrefixes;
  final List<ManifestResource> resources;
  final List<ManifestCatalog> catalogs;
  final bool configurationRequired;
  final bool configurable;
  final String? configurationUrl;
  final bool p2p;

  /// The SDK `config` fields, for the in-app setup form.
  List<AddonConfigField> get configFields => configFieldsOf(raw);

  /// Installing it as it is would do nothing or fail.
  bool get needsSetup =>
      configurationRequired ||
      (configurable && resources.isEmpty && catalogs.isEmpty);
  final bool adult;
  final Map<String, dynamic> raw;

  Map<String, dynamic> toJson() => raw;

  bool hasResource(String name) => resources.any((r) => r.name == name);

  /// Whether this add-on answers [resource] for [type] and [id], honouring
  /// per-resource and manifest-level `types` / `idPrefixes`.
  bool supports(String resource, String type, [String? id]) {
    for (final r in resources) {
      if (r.name != resource) continue;
      final types = r.types ?? this.types;
      if (types.isNotEmpty && !types.contains(type)) continue;
      final prefixes = r.idPrefixes ?? idPrefixes;
      if (id != null &&
          prefixes != null &&
          prefixes.isNotEmpty &&
          !prefixes.any(id.startsWith)) {
        continue;
      }
      return true;
    }
    return false;
  }
}

class MetaLink {
  const MetaLink({required this.name, required this.category, this.url});
  factory MetaLink.fromJson(Object? json) {
    final m = _map(json);
    return MetaLink(
      name: _str(m['name']) ?? '',
      category: _str(m['category']) ?? '',
      url: _str(m['url']),
    );
  }
  final String name;
  final String category;
  final String? url;
}

/// A catalog entry, and (with [videos] and the rest filled) a full meta.
class StremioMeta {
  const StremioMeta({
    required this.id,
    required this.type,
    required this.name,
    this.poster,
    this.background,
    this.logo,
    this.description,
    this.releaseInfo,
    this.imdbRating,
    this.genres = const <String>[],
    this.cast = const <String>[],
    this.runtime,
    this.imdbId,
    this.tmdbId,
    this.videos = const <StremioVideo>[],
    this.trailerYtIds = const <String>[],
    this.defaultVideoId,
    this.directors = const <String>[],
    this.writers = const <String>[],
    this.country,
    this.language,
    this.released,
    this.links = const <MetaLink>[],
  });

  factory StremioMeta.fromJson(Object? json) {
    final m = _map(json);
    final links = <MetaLink>[
      if (m['links'] is List)
        for (final l in m['links'] as List) MetaLink.fromJson(l),
    ];
    final genres = _strList(m['genres']).isNotEmpty
        ? _strList(m['genres'])
        : _strList(m['genre']).isNotEmpty
            ? _strList(m['genre'])
            : links
                .where((l) => l.category == 'Genres')
                .map((l) => l.name)
                .toList(growable: false);
    final cast = _strList(m['cast']).isNotEmpty
        ? _strList(m['cast'])
        : links
            .where((l) => l.category == 'Cast')
            .map((l) => l.name)
            .toList(growable: false);
    final id = _str(m['id']) ?? _str(m['imdb_id']) ?? '';
    final imdb = _str(m['imdb_id']) ?? (id.startsWith('tt') ? id : null);
    final tmdb = _int(m['moviedb_id']) ??
        _int(m['tmdb_id']) ??
        (id.startsWith('tmdb:') ? _int(id.substring(5)) : null);
    return StremioMeta(
      id: id,
      type: _str(m['type']) ?? '',
      name: _str(m['name']) ?? _str(m['title']) ?? id,
      poster: _str(m['poster']),
      background: _str(m['background']),
      logo: _str(m['logo']),
      description: _str(m['description']),
      releaseInfo: _str(m['releaseInfo']) ?? _str(m['year']),
      imdbRating: _str(m['imdbRating']),
      genres: genres,
      cast: cast,
      runtime: _str(m['runtime']),
      imdbId: imdb,
      tmdbId: tmdb,
      videos: <StremioVideo>[
        if (m['videos'] is List)
          for (final v in m['videos'] as List) StremioVideo.fromJson(v),
      ].where((v) => v.id.isNotEmpty).toList(growable: false),
      defaultVideoId: _str(_map(m['behaviorHints'])['defaultVideoId']),
      directors: _strList(m['director']),
      writers: _strList(m['writer']),
      country: _str(m['country']),
      language: _str(m['language']),
      released: _str(m['released']),
      links: links,
      trailerYtIds: <String>[
        if (m['trailerStreams'] is List)
          for (final t in m['trailerStreams'] as List)
            if (_str(_map(t)['ytId']) case final yt?) yt,
        if (m['trailers'] is List)
          for (final t in m['trailers'] as List)
            if (_str(_map(t)['source']) case final yt?) yt,
      ],
    );
  }

  final String id;
  final String type;
  final String name;
  final String? poster;
  final String? background;
  final String? logo;
  final String? description;
  final String? releaseInfo;
  final String? imdbRating;
  final List<String> genres;
  final List<String> cast;
  final String? runtime;
  final String? imdbId;
  final int? tmdbId;
  final List<StremioVideo> videos;
  final List<String> trailerYtIds;
  final List<String> directors;
  final List<String> writers;
  final String? country;
  final String? language;
  final String? released;
  final List<MetaLink> links;

  /// `behaviorHints.defaultVideoId`: the video to ask streams for when the
  /// meta is played as a whole (Stremio skips the episode list for it).
  final String? defaultVideoId;

  /// The id streams are requested with for "play this title".
  String get playId => defaultVideoId ?? id;

  bool get isSeries => type == 'series' || videos.length > 1;

  /// Seasons present in [videos], specials (season 0) last.
  List<int> get seasons {
    final s = videos.map((v) => v.season).whereType<int>().toSet().toList()
      ..sort((a, b) => a == 0 ? 1 : (b == 0 ? -1 : a.compareTo(b)));
    return s;
  }

  List<StremioVideo> episodesOf(int season) =>
      videos.where((v) => v.season == season).toList()
        ..sort((a, b) => (a.episode ?? 0).compareTo(b.episode ?? 0));
}

class StremioVideo {
  const StremioVideo({
    required this.id,
    required this.title,
    this.season,
    this.episode,
    this.released,
    this.thumbnail,
    this.overview,
  });

  factory StremioVideo.fromJson(Object? json) {
    final m = _map(json);
    final season = _int(m['season']);
    final episode = _int(m['episode']) ?? _int(m['number']);
    return StremioVideo(
      id: _str(m['id']) ?? '',
      title: _str(m['title']) ??
          _str(m['name']) ??
          (episode != null ? 'Episode $episode' : ''),
      season: season,
      episode: episode,
      released: _str(m['released']) ?? _str(m['firstAired']),
      thumbnail: _str(m['thumbnail']),
      overview: _str(m['overview']) ?? _str(m['description']),
    );
  }

  final String id;
  final String title;
  final int? season;
  final int? episode;
  final String? released;
  final String? thumbnail;
  final String? overview;
}

enum StreamKind { http, torrent, external, youtube, unknown }

class StremioStream {
  const StremioStream({
    this.url,
    this.infoHash,
    this.fileIdx,
    this.ytId,
    this.externalUrl,
    this.name,
    this.title,
    this.description,
    this.headers = const <String, String>{},
    this.notWebReady = false,
    this.bingeGroup,
    this.sources = const <String>[],
    this.subtitles = const <StremioSubtitle>[],
    this.addonName = '',
    this.fileName,
    this.videoSize,
    this.seeders,
    this.language,
    this.torrentUrl,
    this.requestId,
  });

  factory StremioStream.fromJson(Object? json,
      {String addonName = '', String? requestId}) {
    final m = _map(json);
    final hints = _map(m['behaviorHints']);
    final proxy = _map(_map(hints['proxyHeaders'])['request']);
    final rawUrl = _str(m['url']);
    final rawHash = _str(m['infoHash']);
    final normHash = normalizeInfoHash(rawHash) ??
        extractInfoHashFromMagnet(rawUrl) ??
        rawHash?.toLowerCase();
    return StremioStream(
      url: rawUrl,
      infoHash: normHash,
      fileIdx: _int(m['fileIdx']),
      ytId: _str(m['ytId']),
      externalUrl: _str(m['externalUrl']),
      name: _str(m['name']),
      title: _str(m['title']),
      description: _str(m['description']),
      headers: <String, String>{
        for (final e in proxy.entries)
          if (e.value != null) e.key: e.value.toString(),
      },
      notWebReady: hints['notWebReady'] == true,
      bingeGroup: _str(hints['bingeGroup']),
      sources: _strList(m['sources']),
      subtitles: <StremioSubtitle>[
        if (m['subtitles'] is List)
          for (final s in m['subtitles'] as List) StremioSubtitle.fromJson(s),
      ].where((s) => s.url.isNotEmpty).toList(growable: false),
      addonName: addonName,
      fileName: _str(hints['filename']),
      videoSize:
          _int(hints['videoSize']) ?? _int(m['sizebytes']) ?? _int(m['size']),
      seeders: _int(m['seeders']) ?? _int(m['seed']) ?? _int(m['seeds']),
      language: _str(m['language']),
      torrentUrl: _httpUrl(hints['torrentUrl']),
      requestId: requestId,
    );
  }

  StremioStream copyWith({
    String? url,
    String? infoHash,
    int? fileIdx,
    String? ytId,
    String? externalUrl,
    String? name,
    String? title,
    String? description,
    Map<String, String>? headers,
    bool? notWebReady,
    String? bingeGroup,
    List<String>? sources,
    List<StremioSubtitle>? subtitles,
    String? addonName,
    String? fileName,
    int? videoSize,
    int? seeders,
    String? language,
    String? torrentUrl,
    String? requestId,
  }) =>
      StremioStream(
        url: url ?? this.url,
        infoHash: infoHash ?? this.infoHash,
        fileIdx: fileIdx ?? this.fileIdx,
        ytId: ytId ?? this.ytId,
        externalUrl: externalUrl ?? this.externalUrl,
        name: name ?? this.name,
        title: title ?? this.title,
        description: description ?? this.description,
        headers: headers ?? this.headers,
        notWebReady: notWebReady ?? this.notWebReady,
        bingeGroup: bingeGroup ?? this.bingeGroup,
        sources: sources ?? this.sources,
        subtitles: subtitles ?? this.subtitles,
        addonName: addonName ?? this.addonName,
        fileName: fileName ?? this.fileName,
        videoSize: videoSize ?? this.videoSize,
        seeders: seeders ?? this.seeders,
        language: language ?? this.language,
        torrentUrl: torrentUrl ?? this.torrentUrl,
        requestId: requestId ?? this.requestId,
      );

  /// 4.7.5: the stream request's id ("tt123:1:2" for S01E02): which file
  /// of a season pack is wanted.
  final String? requestId;

  /// Season and episode from [requestId] ("tt1:2:3": season 2, episode 3).
  int? get requestSeason {
    final p = requestId?.split(':') ?? const <String>[];
    return p.length >= 3 ? int.tryParse(p[p.length - 2]) : null;
  }

  int? get requestEpisode {
    final p = requestId?.split(':') ?? const <String>[];
    return p.length >= 3 ? int.tryParse(p.last) : null;
  }

  /// behaviorHints.torrentUrl (a AZonne extension): an https
  /// .torrent file the engine can load when no peer has the metadata;
  /// web seeds in it then work even where P2P is blocked.
  final String? torrentUrl;

  /// behaviorHints.filename: the file's release name.
  final String? fileName;

  /// behaviorHints.videoSize (or a top-level size some add-ons send), bytes.
  final int? videoSize;

  /// Seeders when the add-on sends them as a field (most put them in text).
  final int? seeders;

  /// A language code some add-ons send as a field.
  final String? language;

  final String? url;
  final String? infoHash;
  final int? fileIdx;
  final String? ytId;
  final String? externalUrl;
  final String? name;
  final String? title;
  final String? description;
  final Map<String, String> headers;
  final bool notWebReady;
  final String? bingeGroup;
  final List<String> sources;
  final List<StremioSubtitle> subtitles;
  final String addonName;

  StreamKind get kind {
    final u = url;
    if (u != null) {
      final scheme = Uri.tryParse(u)?.scheme.toLowerCase();
      if (scheme == 'http' || scheme == 'https') return StreamKind.http;
      if (scheme == 'magnet') return StreamKind.torrent;
      return StreamKind.external;
    }
    if (infoHash != null) return StreamKind.torrent;
    if (ytId != null) return StreamKind.youtube;
    if (externalUrl != null) return StreamKind.external;
    return StreamKind.unknown;
  }

  /// The label a picker shows: name line, then title/description lines.
  String get label => name ?? addonName;
  String get detail => title ?? description ?? '';

  /// A magnet link for torrent streams, with the add-on's trackers.
  String? get magnet {
    if (url != null && url!.startsWith('magnet:')) return url;
    final h = infoHash;
    if (h == null) return null;
    final trackers = mergeTorrentTrackers(sources, includeFallback: false)
        .map((s) => '&tr=${Uri.encodeComponent(s)}')
        .join();
    final dn = name == null ? '' : '&dn=${Uri.encodeComponent(name!)}';
    return 'magnet:?xt=urn:btih:$h$dn$trackers';
  }

  /// The URL handed to another app for non-playable kinds.
  String? get externalTarget => switch (kind) {
        StreamKind.torrent => magnet,
        StreamKind.youtube => 'https://www.youtube.com/watch?v=$ytId',
        StreamKind.external => externalUrl ?? url,
        StreamKind.http => url,
        StreamKind.unknown => null,
      };
}

class StremioSubtitle {
  const StremioSubtitle({
    required this.id,
    required this.url,
    required this.lang,
    this.addonName = '',
  });

  factory StremioSubtitle.fromJson(Object? json, {String addonName = ''}) {
    final m = _map(json);
    return StremioSubtitle(
      id: _str(m['id']) ?? _str(m['url']) ?? '',
      url: _str(m['url']) ?? '',
      lang: _str(m['lang']) ?? 'und',
      addonName: addonName,
    );
  }

  final String id;
  final String url;
  final String lang;
  final String addonName;
}

String? _httpUrl(Object? v) {
  final s = v is String ? v.trim() : null;
  if (s == null || !(s.startsWith('https://') || s.startsWith('http://'))) {
    return null;
  }
  return s;
}
