import 'package:flutter/material.dart';
import 'dart:async';
import '../../../api/endpoints.dart';
import '../../../functions/network.dart';
import 'package:provider/provider.dart';
import '../../../catalog/media_item.dart';
import '../../../catalog/season_source.dart';
import '../../../models/tv.dart';
import '../../../models/wellness.dart';
import '../../../mobile/playback.dart';
import '../../../mobile/screens/episode_screen.dart';
import '../../../mobile/widgets/media_art.dart';
import '../../../mobile/widgets/poster_card.dart';
import '../../../provider/settings_provider.dart';
import '../../../provider/app_dependency_provider.dart';
import '../../../models/external_id_lookup.dart';

/// Statistics always use clean source artwork, regardless of the RPDB setting.
/// Episode history uses an actual episode still; series rankings use posters.
class StatisticsArtwork extends StatefulWidget {
  const StatisticsArtwork({
    super.key,
    required this.session,
    this.seriesOverview = false,
    this.height = 72,
  });
  final WellnessViewingSession session;
  final bool seriesOverview;
  final double height;

  @override
  State<StatisticsArtwork> createState() => _StatisticsArtworkState();
}

class _StatisticsArtworkState extends State<StatisticsArtwork> {
  static final _episodes = <String, Future<EpisodeList?>>{};
  static final _posters = <String, Future<String?>>{};
  static final _external = <String, Future<ExternalIdLookup?>>{};
  String? _externalKey;
  ExternalTitleMatch? _resolved;
  String? _loadedPoster;
  String? _posterKey;
  Future<EpisodeList?>? _episode;
  String? _requestKey;
  String get _identity {
    final s = widget.session;
    return (s.mediaType == WellnessMediaType.episode
            ? s.seriesId ?? ''
            : s.contentId)
        .replaceFirst(RegExp(r'^addon:'), '')
        .split(':')
        .first;
  }

  // Older records can contain an RPDB URL instead of a clean TMDB path.
  String? _clean(String? path) {
    final host = Uri.tryParse(path ?? '')?.host.toLowerCase() ?? '';
    return host.contains('rpdb') || host.contains('ratingposter') ? null : path;
  }

  bool get episodic =>
      widget.session.mediaType == WellnessMediaType.episode &&
      widget.session.seasonNumber != null &&
      (widget.session.episodeNumber ?? 0) > 0 &&
      !widget.seriesOverview;
  MediaItem get item {
    final s = widget.session;
    return MediaItem(
      kind: s.mediaType == WellnessMediaType.movie
          ? MediaKind.movie
          : MediaKind.series,
      id: _resolved?.id ?? int.tryParse(_identity) ?? -1,
      title: s.title,
      overview: '',
      posterPath: _clean(s.posterPath) ?? _resolved?.posterPath,
      backdropPath: _clean(s.backdropPath) ?? _resolved?.backdropPath,
      rating: null,
      releaseDate: s.releaseYear?.toString(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant StatisticsArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    _prepare();
  }

  void _prepare() {
    final s = widget.session;
    final settings = context.read<SettingsProvider>();
    final deps = context.read<AppDependencyProvider>();
    final externalKey =
        '$_identity/${s.mediaType.name}/${settings.appLanguage}';
    if (_externalKey != externalKey) {
      _externalKey = externalKey;
      _resolved = null;
      if (RegExp(r'^tt\d+$').hasMatch(_identity)) {
        if (_external.length >= 200) _external.remove(_external.keys.first);
        final id = _identity;
        final request = _external.putIfAbsent(externalKey, () async {
          try {
            return await findByExternalId(
                Endpoints.findByExternalId(id, 'imdb_id', settings.appLanguage),
                settings.enableProxy,
                deps.tmdbProxy);
          } catch (_) {
            _external.remove(externalKey);
            return null;
          }
        });
        unawaited(request.then((found) {
          if (!mounted || _externalKey != externalKey) return;
          setState(() {
            _resolved = s.mediaType == WellnessMediaType.episode
                ? found?.tv
                : found?.movie;
            _prepare();
          });
        }));
      }
    }
    final posterKey = '${item.kind.name}/${item.id}/${settings.appLanguage}';
    if (_posterKey != posterKey) {
      _posterKey = posterKey;
      _loadedPoster = null;
      if (item.id > 0 &&
          (item.posterPath == null || item.posterPath!.isEmpty)) {
        if (_posters.length >= 200) _posters.remove(_posters.keys.first);
        final request = _posters.putIfAbsent(posterKey, () async {
          try {
            final url = item.kind == MediaKind.movie
                ? Endpoints.movieDetailsUrl(item.id, settings.appLanguage)
                : Endpoints.tvDetailsUrl(item.id, settings.appLanguage);
            final poster = item.kind == MediaKind.movie
                ? (await fetchMovieDetails(
                    url,
                    settings.enableProxy,
                    deps.tmdbProxy,
                  ))
                    .posterPath
                : (await fetchTVDetails(
                    url,
                    settings.enableProxy,
                    deps.tmdbProxy,
                  ))
                    .posterPath;
            if (poster == null) _posters.remove(posterKey);
            return poster;
          } catch (_) {
            _posters.remove(posterKey);
            return null;
          }
        });
        unawaited(
          request.then((poster) {
            if (mounted && _posterKey == posterKey)
              setState(() => _loadedPoster = poster);
          }),
        );
      }
    }
    final id = item.id > 0 ? item.id : null;
    final key =
        '${s.seriesId}/${s.seasonNumber}/${s.episodeNumber}/${settings.appLanguage}';
    if (!episodic ||
        _clean(s.episodeStillPath) != null ||
        id == null ||
        s.seasonNumber == null ||
        (s.episodeNumber ?? 0) <= 0) {
      _episode = null;
      _requestKey = null;
      return;
    }
    if (_requestKey == key) return;
    _requestKey = key;
    // Bound the process cache; no startup fetch for the entire history.
    if (_episodes.length > 200) _episodes.remove(_episodes.keys.first);
    _episode = _episodes.putIfAbsent(key, () async {
      try {
        return await TmdbSeasonSource(
          settings: settings,
          dependencies: context.read<AppDependencyProvider>(),
        ).episode(id, s.seasonNumber!, s.episodeNumber!);
      } catch (_) {
        _episodes.remove(key); // A temporary offline failure is retryable.
        return null;
      }
    });
  }

  void _open(EpisodeList? loaded) {
    final s = widget.session;
    if (item.id <= 0 || s.mediaType == WellnessMediaType.live) return;
    if (episodic && s.seasonNumber != null && (s.episodeNumber ?? 0) > 0) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => EpisodeScreen(
            series: item,
            episode: loaded ??
                EpisodeList(
                  episodeId: int.tryParse(s.contentId),
                  name: s.subtitle,
                  seasonNumber: s.seasonNumber,
                  episodeNumber: s.episodeNumber,
                  stillPath: s.episodeStillPath,
                ),
          ),
        ),
      );
    } else {
      MobilePlayback.openDetails(context, item);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<EpisodeList?>(
        future: _episode,
        builder: (context, snapshot) {
          final s = widget.session;
          final width = widget.height * (episodic ? 16 / 9 : 2 / 3);
          final art = SizedBox(
            width: width,
            height: widget.height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: MediaArt(
                item: item,
                path: episodic
                    ? _clean(s.episodeStillPath) ?? snapshot.data?.stillPath
                    : (item.posterPath?.isNotEmpty == true
                        ? item.posterPath
                        : _loadedPoster),
                width: width,
                size: episodic ? ArtSize.still : null,
                allowRatingsPoster: false,
              ),
            ),
          );
          if (item.id <= 0 || s.mediaType == WellnessMediaType.live) return art;
          return Semantics(
            label:
                '${s.title}${episodic ? ' · ${s.subtitle ?? 'Episode'}' : ''} – Details',
            button: true,
            child: Pressable(onTap: () => _open(snapshot.data), child: art),
          );
        },
      );
}
