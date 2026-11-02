// Explicitly opt-in diagnostic: never uses credentials in ordinary test runs.
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flixquest/constants/api_constants.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/desktop/portable.dart';
import 'package:flixquest/services/tmdb_key_store.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/catalog/home_feed_controller.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/functions/network.dart';
import 'package:flixquest/api/endpoints.dart';
import 'package:flixquest/catalog/title_details_source.dart';
import 'package:flixquest/catalog/new_and_hot.dart';
import 'package:flixquest/addons/addon_media.dart';

class _RealNetwork extends HttpOverrides {}

void main() {
  final root = Platform.environment['AZONNE_LIVE_METADATA_DATA'];
  TestWidgetsFlutterBinding.ensureInitialized();
  test('actual installed metadata configuration and production home loader',
      () async {
    if (root == null) return;
    HttpOverrides.global = _RealNetwork();
    dotenv.testLoad(fileInput: await File('.env').readAsString());
    final disk = jsonDecode(
            await File('$root/support/shared_preferences.json').readAsString())
        as Map;
    SharedPreferences.setMockInitialValues({
      for (final e in disk.entries)
        (e.key as String).replaceFirst('flutter.', ''): e.value
    });
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    PortableDirs.current = PortableDirs(root);
    TmdbKeyStore.restore(sharedPrefsSingleton);
    await TmdbKeyStore.restorePrivateConfiguration();
    print(
        'Metadata credential configured: ${TMDB_API_KEY.isNotEmpty}; length: ${TMDB_API_KEY.length}');
    final settings = SettingsProvider();
    await settings.getAppLanguage();
    await settings.getUseProxyMode();
    final deps = AppDependencyProvider();
    await deps.getTmdbProxy();
    print(
        'Language ${settings.appLanguage}; proxy enabled ${settings.enableProxy}; proxy configured ${deps.tmdbProxy.isNotEmpty}');
    final movies = await fetchMovies(
        Endpoints.trendingMoviesTodayUrl(settings.appLanguage),
        settings.enableProxy,
        deps.tmdbProxy,
        debugLabel: 'LiveMetadata');
    print('Parsed movies: ${movies.length}');
    expect(movies, isNotEmpty);
    final series = await fetchTV(
        Endpoints.trendingTVTodayUrl(settings.appLanguage),
        settings.enableProxy,
        deps.tmdbProxy);
    print('Parsed series: ${series.length}');
    expect(series, isNotEmpty);
    final feed = await HomeFeedController(
            CatalogHomeFeedSource(settings: settings, dependencies: deps))
        .load(HomeFilter.all);
    print(
        'Home: movie trending ${feed.of(MediaKind.movie).trending.length}, series trending ${feed.of(MediaKind.series).trending.length}');
    expect(feed.isEmpty, false);
    expect(feed.of(MediaKind.movie).popular, isNotEmpty);
    expect(feed.of(MediaKind.series).popular, isNotEmpty);
    final discover = await fetchMovies(
        Endpoints.discoverMoviesUrl(1, settings.appLanguage),
        settings.enableProxy,
        deps.tmdbProxy);
    expect(discover, isNotEmpty);
    final search = await fetchTV(
        Endpoints.tvSearchUrl('One%20Punch%20Man', false, settings.appLanguage),
        settings.enableProxy,
        deps.tmdbProxy);
    expect(search.any((item) => item.id == 63926), true);
    final match = await TmdbIdResolver().resolveId('tt4508902', 'series');
    expect(match?.id, 63926);
    final source =
        TmdbTitleDetailsSource(settings: settings, dependencies: deps);
    final item = MediaItem.fromSeries(search.firstWhere((s) => s.id == 63926));
    final detail = await source.series(item.id);
    final episodes = await source.season(item.id, 1);
    final credits = await source.credits(item);
    final images = await source.images(item);
    final links = await source.links(item);
    final videos = await source.videos(item);
    expect(detail.seasons, isNotEmpty);
    expect(detail.overview, isNotEmpty);
    expect(detail.firstAirDate, isNotEmpty);
    expect(detail.originalLanguage, 'ja');
    expect(episodes, isNotEmpty);
    expect(credits.cast!.length, greaterThan(1));
    expect(images.backdrop, isNotEmpty);
    expect(links.imdbId, 'tt4508902');
    expect(videos.result, isNotEmpty);
    final hot = CatalogNewAndHotSource(settings: settings, dependencies: deps);
    expect(await hot.upcomingMovies(), isNotEmpty);
    expect(await hot.trending(MediaKind.series), isNotEmpty);
    print(
        'Discover ${discover.length}; One Punch Man: ${detail.seasons?.length} seasons, '
        '${episodes.length} episodes in S1, ${credits.cast?.length} cast, '
        '${images.backdrop?.length} backdrops, ${videos.result?.length} videos; New & Hot loaded.');
    deps.dispose();
    settings.dispose();
  },
      timeout: const Timeout(Duration(minutes: 3)),
      skip: root == null
          ? 'Set AZONNE_LIVE_METADATA_DATA to run live diagnostic'
          : false);
}
