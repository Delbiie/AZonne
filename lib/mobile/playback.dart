import 'package:easy_localization/easy_localization.dart';
import '../local/local_resolver.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon_media.dart';
import '../addons/addon_aggregate.dart';
import '../addons/addon_runtime.dart';
import '../addons/ui/addon_streams.dart';
import '../addons/stremio_models.dart';
import '../addons/ui/addon_meta_screen.dart' show AddonMetaScreen;
import '../catalog/details_controller.dart';
import '../catalog/episode_choice.dart';
import '../catalog/media_item.dart';
import '../catalog/up_next.dart';
import '../functions/function.dart';
import '../models/movie.dart';
import '../models/movie_stream_metadata.dart';
import '../models/recently_watched.dart';
import '../models/tv.dart';
import '../models/tv_stream_metadata.dart';
import '../provider/app_dependency_provider.dart';
import '../provider/recently_watched_provider.dart';
import '../provider/settings_provider.dart';
import '../screens/movie/movie_detail.dart';
import '../screens/movie/movie_video_loader.dart';
import '../screens/tv/tv_detail.dart';
import '../screens/tv/tv_video_loader.dart';
import '../design/toast.dart';
import 'screens/title_details_screen.dart';

/// Opening and playing titles from the phone's browse pages.
abstract final class MobilePlayback {
  /// Whether Play is offered at all; the remote config can turn it off.
  static bool canPlay(BuildContext context) =>
      context.read<AppDependencyProvider?>()?.displayWatchNowButton ?? true;

  /// Where [item] would pick up, from what the viewer has watched.
  static ResumePoint? resumeFor(BuildContext context, MediaItem item) {
    final recent = context.read<RecentProvider?>();
    if (recent == null) return null;
    return ResumePoint.forItem(
      item,
      movies: recent.movies,
      episodes: recent.episodes,
    );
  }

  static Future<void> openDetails(BuildContext context, MediaItem item,
      {StremioMeta? addon}) {
    if (item.fromAddon && !item.hasTmdbId) return _openAddonItem(context, item);
    final origin = addon ??
        (item.addonMeta is StremioMeta ? item.addonMeta as StremioMeta : null);
    if (origin != null) {
      return Navigator.of(context).push<void>(MaterialPageRoute<void>(
        builder: (_) => TitleDetailsScreen(
            item: item,
            onAddonStreams: (context) =>
                _originalAddonStreams(context, item, origin)),
      ));
    }
    final heroId = 'mobile-${item.stableId}';
    final Widget page = item.kind == MediaKind.movie
        ? MovieDetailPage(
            movie: item.movie ??
                Movie(
                  id: item.id,
                  title: item.title,
                  posterPath: item.posterPath,
                  backdropPath: item.backdropPath,
                  overview: item.overview,
                  releaseDate: item.releaseDate,
                  voteAverage: item.rating,
                ),
            heroId: heroId,
          )
        : TVDetailPage(
            tvSeries: item.series ??
                TV(
                  id: item.id,
                  name: item.title,
                  originalName: item.title,
                  posterPath: item.posterPath,
                  backdropPath: item.backdropPath,
                  overview: item.overview,
                  firstAirDate: item.releaseDate,
                  voteAverage: item.rating,
                ),
            heroId: heroId,
          );
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }

  /// An add-on title: resolved to TMDB (IMDb/Kitsu/TVDB ids, else title
  /// and year) and opened in the native details page; the add-on's own
  /// native-styled page only when TMDB doesn't know it.
  static Future<void> _openAddonItem(
      BuildContext context, MediaItem item) async {
    final meta = item.addonMeta as StremioMeta;
    final navigator = Navigator.of(context);
    final resolver = TmdbIdResolver.instance;
    final cached = resolver.cached(meta.imdbId ?? meta.id, meta.type);
    MediaItem? native;
    if (cached != null) {
      native = await nativeItemFor(item);
    } else {
      final messenger = ScaffoldMessenger.maybeOf(context);
      // A beat to resolve before showing anything; most hits take < 300 ms.
      final slow = Future<void>.delayed(const Duration(milliseconds: 350));
      final lookup = nativeItemFor(item).catchError((Object _) => null);
      final first = await Future.any<Object?>(<Future<Object?>>[
        lookup,
        slow.then((_) => #slow),
      ]);
      if (first == #slow) {
        messenger?.showSnackBar(SnackBar(
          content: Text(tr('pro_opening')),
          duration: const Duration(seconds: 2),
        ));
      }
      native = await lookup;
      messenger?.hideCurrentSnackBar();
    }
    if (!navigator.mounted) return;
    if (native != null) {
      return openDetails(navigator.context, native, addon: meta);
    }
    await navigator.push<void>(
      MaterialPageRoute<void>(builder: (_) => AddonMetaScreen(preview: meta)),
    );
  }

  static Future<void> _originalAddonStreams(
      BuildContext context, MediaItem item, StremioMeta preview) async {
    if (item.kind == MediaKind.series) {
      // Open immediately. This screen refreshes the metadata itself and shows
      // progress without making the user wait for two consecutive requests.
      // Keep the original IDs: anime/custom episode numbering can differ.
      await Navigator.of(context).push<void>(MaterialPageRoute<void>(
          builder: (_) => AddonMetaScreen(preview: preview)));
      return;
    }
    StremioMeta meta = preview;
    try {
      meta = await fetchMeta(addonStore, preview.type, preview.id) ?? preview;
    } catch (_) {}
    if (!context.mounted) return;
    await showAddonStreams(context,
        type: meta.type.isEmpty ? 'movie' : meta.type,
        ids: <String>{
          meta.playId,
          meta.id,
          ...stremioIdsFor(imdbId: meta.imdbId, tmdbId: item.id)
        }.toList(),
        title: item.title,
        subtitle: meta.releaseInfo);
  }

  /// Plays [item] from where the viewer is: a movie part way through, a
  /// series at its episode in progress or the next one, else from the start.
  /// Opens the details page instead when playing is turned off.
  /// [onReady] dismisses an originating sheet once preparation is complete;
  /// returning false cancels playback if that sheet has already been left.
  static Future<void> play(
    BuildContext context,
    MediaItem item, {
    bool Function()? onReady,
  }) async {
    if (!canPlay(context)) {
      if (onReady?.call() == false) return;
      return openDetails(context, item);
    }
    final resume = resumeFor(context, item);
    final offlineOk = playableOffline(
        type: item.kind == MediaKind.movie ? 'movie' : 'tv', tmdbId: item.id);
    if (!offlineOk && !await _online(context) || !context.mounted) return;
    if (item.kind == MediaKind.movie) {
      return _playMovie(context, item,
          elapsed: resume?.elapsed, onReady: onReady);
    }
    final recent = context.read<RecentProvider?>();
    final next = upNextFor(
      item,
      episodes: recent?.episodes ?? const <RecentEpisode>[],
      upNext: recent?.upNext ?? const <UpNext>[],
    );
    return _playSeries(context, item, next == null ? resume : null, next,
        onReady: onReady);
  }

  static Future<bool> _online(BuildContext context) async {
    if (await checkConnection()) return true;
    if (context.mounted) {
      showToast(context, tr('check_connection'));
    }
    return false;
  }

  static Future<void> _playMovie(
    BuildContext context,
    MediaItem item, {
    int? elapsed,
    bool Function()? onReady,
  }) async {
    // The host must be current before presenting a before-loader ad.
    if (onReady?.call() == false) return;
    if (!context.mounted) {
      return;
    }
    final movie = item.movie;
    debugPrint(
      '[MovieRecommendationsDebug][MOBILE_PLAYBACK_PLAY] '
      'movieId=${item.id} title=${item.title} '
      'recommendationsProvided=false (fetched by MovieVideoLoader)',
    );
    final metadata = MovieStreamMetadata(
      backdropPath: item.backdropPath,
      elapsed: elapsed,
      movieId: item.id,
      movieName: item.title,
      posterPath: item.posterPath,
      releaseYear:
          int.tryParse(item.year ?? '') ?? item.recentMovie?.releaseYear ?? 0,
      isAdult: movie?.adult,
      releaseDate: item.releaseDate ?? movie?.releaseDate,
      originalLanguage: movie?.originalLanguage,
    );
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MovieVideoLoader(
          download: false,
          metadata: metadata,
        ),
      ),
    );
  }

  static Future<void> _playSeries(
    BuildContext context,
    MediaItem item,
    ResumePoint? resume,
    UpNext? upNext, {
    bool Function()? onReady,
  }) async {
    final settings = context.read<SettingsProvider>();
    final dependencies = context.read<AppDependencyProvider>();
    const controller = MediaDetailsController();
    try {
      final details = await controller.load(
        item: item,
        settings: settings,
        dependencies: dependencies,
      );
      final choice = await chooseEpisode(
        seasons: details.seasons,
        resume: resume,
        upNext: upNext,
        loadSeason: (season) => controller.loadSeason(
          seriesId: item.id,
          seasonNumber: season,
          settings: settings,
          dependencies: dependencies,
        ),
      );
      if (choice == null || !context.mounted) return;
      if (onReady?.call() == false) return;
      if (!context.mounted) {
        return;
      }
      final episode = choice.episode;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => TVVideoLoader(
            download: false,
            metadata: TVStreamMetadata(
              elapsed: choice.elapsed,
              episodeId: episode.episodeId,
              episodeName: episode.name,
              episodeNumber: episode.episodeNumber,
              posterPath: item.posterPath,
              backdropPath: episode.stillPath ?? item.backdropPath,
              seasonNumber: episode.seasonNumber,
              seriesName: item.title,
              tvId: item.id,
              airDate: episode.airDate,
              originalLanguage: item.series?.originalLanguage,
              seasonEpisodes: choice.seasonEpisodes
                  .where((episode) => episode.episodeId != null)
                  .map(EpisodeMetadata.fromEpisodeList)
                  .toList(growable: false),
              allSeasons: details.seriesDetails?.seasons
                  ?.where((season) => season.seasonNumber != null)
                  .map(SeasonMetadata.fromSeason)
                  .toList(growable: false),
            ),
          ),
        ),
      );
    } catch (_) {
      if (context.mounted) {
        showToast(context, tr('episodes_load_failed'));
      }
    }
  }
}
