import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../addons/addon_aggregate.dart';
import '../addons/addon_runtime.dart';
import '../provider/app_dependency_provider.dart';
import '../provider/settings_provider.dart';
import '../video_providers/names.dart';
import '../video_providers/provider_loader.dart';
import '../video_providers/scraper_api.dart';
import 'imdb_ids.dart';
import 'playback_prefs.dart';
import 'smart_play.dart';
import 'source_search.dart';

/// The built-in providers in the user's order (the scraper's list from
/// [ProviderListCache], plus VixSrc).
Future<List<VideoProvider>> builtInProviders(
    SettingsProvider settings, String scraperApiUrl) async {
  final providers = <VideoProvider>[];
  try {
    providers.addAll(await ProviderListCache.instance
        .get(() => ScraperApi(scraperApiUrl).getProviders()));
  } catch (error) {
    debugPrint('Unable to load scraper providers: $error');
  }
  // Keep the app's own VixSrc as an independent source, even if the scraper
  // also lists one; the user's order from "Change Providers Order" stands.
  providers.add(VideoProvider.directVixSrc);
  return settings.orderStreamProviders(providers);
}

/// The ids add-ons take for a title, from the IMDb lookup.
Future<List<String>> stremioIdsOf({
  required bool movie,
  required int tmdbId,
  int? season,
  int? episode,
  required SettingsProvider settings,
  required AppDependencyProvider deps,
}) =>
    imdbIdFor(
      movie: movie,
      tmdbId: tmdbId,
      proxyEnabled: settings.enableProxy,
      proxyUrl: deps.tmdbProxy,
    ).then((imdb) => stremioIdsFor(
        imdbId: imdb, tmdbId: tmdbId, season: season, episode: episode));

/// Starts the search for a movie (or one episode) while its details page is
/// open, so Play finds the results waiting (4.5.0 item 7). Nothing happens
/// when sources are not loaded automatically.
Future<void> prefetchSources(
  BuildContext context, {
  required int tmdbId,
  int? season,
  int? episode,
}) async {
  final SettingsProvider settings;
  final AppDependencyProvider deps;
  try {
    settings = context.read<SettingsProvider>();
    deps = context.read<AppDependencyProvider>();
  } catch (_) {
    return; // tests without the app's providers
  }
  if (!settings.autoLoadSources) return;
  final prefs = PlaybackPrefs.instance;
  await prefs.ensureLoaded();
  final movie = season == null;
  final url = deps.flixquestAPIURL;
  final providers = await builtInProviders(settings, url);
  openSearchSession(
    stremioType: movie ? 'movie' : 'series',
    ids: stremioIdsOf(
        movie: movie,
        tmdbId: tmdbId,
        season: season,
        episode: episode,
        settings: settings,
        deps: deps),
    tmdbId: tmdbId,
    season: season,
    episode: episode,
    providers: providers,
    loadProvider: (p) => movie
        ? ProviderLoader.loadMovieFromProvider(
            provider: p, movieId: tmdbId, scraperApiUrl: url)
        : ProviderLoader.loadTVFromProvider(
            provider: p,
            tvId: tmdbId,
            seasonNumber: season,
            episodeNumber: episode!,
            scraperApiUrl: url),
    store: addonStore,
    prefs: prefs,
  );
}
