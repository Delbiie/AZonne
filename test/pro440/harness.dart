// Shared 4.4.0 test harness: fake feed/details/providers, fonts, app shell.
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/catalog/home_feed_controller.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/catalog/title_details_source.dart';
import 'package:flixquest/constants/theme_data.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/desktop/experience/desktop_experience.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/models/credits.dart';
import 'package:flixquest/models/genres.dart';
import 'package:flixquest/models/images.dart';
import 'package:flixquest/models/movie.dart';
import 'package:flixquest/models/recently_watched.dart';
import 'package:flixquest/models/tv.dart';
import 'package:flixquest/models/videos.dart';
import 'package:flixquest/models/watch_providers.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/bookmark_provider.dart';
import 'package:flixquest/provider/recently_watched_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/catalog/up_next.dart';
import 'package:flixquest/translations/codegen_loader.g.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

const fakeNames = <String>[
  'The Night Train',
  'Blue Harbour',
  'Iron Meadow',
  'Paper Moons',
  'Last Signal',
  'Quiet Summit',
  'Glass Rivers',
  'Northern Echo',
  'Salt Line',
  'Ember Coast',
];

MediaItem fakeMovie(int id) => MediaItem.fromMovie(Movie(
      id: id,
      title: fakeNames[id % fakeNames.length],
      overview: 'A courier on the last night train finds a city that '
          'should not exist.',
      voteAverage: 7.9,
      releaseDate: '2025-03-14',
    ));
MediaItem fakeShow(int id) => MediaItem.fromSeries(TV(
      id: id,
      name: fakeNames[id % fakeNames.length],
      overview: 'Four families, one missing child.',
      voteAverage: 8.4,
      firstAirDate: '2024-10-01',
    ));

class FakeFeed implements HomeFeedSource {
  @override
  Future<List<MediaItem>> list(MediaKind kind, HomeList list) async {
    final base = (kind == MediaKind.movie ? 0 : 100) + list.index * 10;
    return <MediaItem>[
      for (var i = 0; i < 8; i++)
        kind == MediaKind.movie ? fakeMovie(base + i) : fakeShow(base + i),
    ];
  }

  @override
  Future<List<MediaItem>> service(MediaKind kind, int providerId) async =>
      <MediaItem>[for (var i = 0; i < 4; i++) fakeMovie(200 + i)];
  @override
  Future<List<Genres>> genres(MediaKind kind) async => const <Genres>[];
  @override
  Future<List<MediaItem>> discover(MediaKind kind,
          {required int page, required int year, required int genreId}) async =>
      const <MediaItem>[];
  @override
  Future<List<MediaItem>> genre(MediaKind kind, int genreId) async =>
      const <MediaItem>[];
}

class FakeDetails implements TitleDetailsSource {
  @override
  // TMDB's overview for the fixture: since 4.7.0 (item L) a TMDB title's
  // synopsis comes from TMDB by id, never from the stored item.
  Future<MovieDetails> movie(int id) async => MovieDetails(
      runtime: 128,
      status: 'Released',
      tagline: 'Every stop is the last.',
      overview: 'A courier on the last night train finds a city that '
          'should not exist.');
  @override
  Future<TVDetails> series(int id) async => TVDetails();
  @override
  Future<List<Genres>> genres(MediaItem item) async => <Genres>[
        Genres(genreID: 878, genreName: 'Science Fiction'),
        Genres(genreID: 53, genreName: 'Thriller'),
      ];
  @override
  Future<Credits> credits(MediaItem item) async => Credits(
        cast: <Cast>[
          Cast(name: 'Ana Ruiz', order: 0, character: 'Mara'),
          Cast(name: 'Tom Ekberg', order: 1, character: 'Conductor'),
        ],
        crew: <Crew>[Crew(name: 'Lea Fontaine', job: 'Director')],
      );
  @override
  Future<Videos> videos(MediaItem item) async => Videos(result: <Results>[]);
  @override
  Future<Images> images(MediaItem item) async =>
      Images(backdrop: <Backdrops>[]);
  @override
  Future<ExternalLinks> links(MediaItem item) async => ExternalLinks();
  @override
  Future<BelongsToCollection?> collection(int movieId) async => null;
  @override
  Future<List<MediaItem>> recommendations(MediaItem item, int page) async =>
      page == 1 ? <MediaItem>[for (var i = 1; i < 6; i++) fakeMovie(i)] : [];
  @override
  Future<List<MediaItem>> similar(MediaItem item, int page) async =>
      const <MediaItem>[];
  @override
  Future<List<EpisodeList>> season(int seriesId, int seasonNumber) async =>
      const <EpisodeList>[];
  @override
  Future<WatchProviders> watchProviders(MediaItem item) async =>
      WatchProviders();
}

class FakeRecent extends ChangeNotifier implements RecentProvider {
  @override
  final List<RecentMovie> movies = <RecentMovie>[
    RecentMovie(
      backdropPath: null,
      dateTime: DateTime(2026, 10, 16).toString(),
      elapsed: 1800,
      id: 9,
      posterPath: null,
      releaseYear: 2025,
      remaining: 3600,
      title: 'Ember Coast',
    ),
  ];
  @override
  final List<RecentEpisode> episodes = <RecentEpisode>[];
  @override
  final List<UpNext> upNext = const <UpNext>[];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeBookmarks extends ChangeNotifier implements BookmarkProvider {
  @override
  List<Movie> movies = <Movie>[];
  @override
  List<TV> tvShows = <TV>[];
  @override
  bool isMovieBookmarked(int id) => false;
  @override
  bool isTVBookmarked(int id) => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> loadTestFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(Future<ByteData>.value(
          ByteData.view(File(f).readAsBytesSync().buffer)));
    }
    await loader.load();
  }

  const fig = 'assets/fonts/Figtree/Figtree-';
  for (final (fam, file) in <(String, String)>[
    ('Figtree', '${fig}Medium.ttf'),
    ('FigtreeBold', '${fig}ExtraBold.ttf'),
    ('FigtreeSB', '${fig}Bold.ttf'),
    ('FigtreeMedium', '${fig}Medium.ttf'),
    ('FigtreeBlack', '${fig}Black.ttf'),
    ('FigtreeLight', '${fig}Regular.ttf'),
    ('Roboto', 'assets/fonts/Roboto/Roboto-Regular.ttf'),
    ('RobotoR', 'assets/fonts/Roboto/Roboto-Regular.ttf'),
    ('RobotoSB', 'assets/fonts/Roboto/Roboto-Medium.ttf'),
    ('RobotoBold', 'assets/fonts/Roboto/Roboto-Bold.ttf'),
    ('InterR', 'assets/fonts/Inter/Inter-Regular.ttf'),
    ('InterSB', 'assets/fonts/Inter/Inter-SemiBold.ttf'),
    ('InterBold', 'assets/fonts/Inter/Inter-Bold.ttf'),
    ('FQSymbols', 'assets/fonts/FQSymbols/FQSymbols.ttf'),
  ]) {
    await load(fam, <String>[file]);
  }
  final root0 = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable)
          .parent
          .parent
          .parent
          .parent
          .parent
          .parent
          .path;
  final icons = File(
      '$root0/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) await load('MaterialIcons', <String>[icons.path]);
  final pc =
      jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
          as Map<String, dynamic>;
  final ph = (pc['packages'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((p) => p['name'] == 'phosphor_flutter');
  final root = Uri.parse(ph['rootUri'] as String).toFilePath();
  for (final (fam, file) in <(String, String)>[
    ('PhosphorRegular', 'Phosphor.ttf'),
    ('PhosphorFill', 'Phosphor-Fill.ttf'),
    ('PhosphorBold', 'Phosphor-Bold.ttf'),
  ]) {
    await load(
        'packages/phosphor_flutter/$fam', <String>['$root/lib/fonts/$file']);
  }
}

Widget testApp(AppDesign design, Widget home,
        {Locale locale = const Locale('en'), bool windowsExperience = false}) =>
    EasyLocalization(
      supportedLocales: const <Locale>[Locale('en'), Locale('de')],
      path: 'assets/translations',
      assetLoader: const CodegenLoader(),
      startLocale: locale,
      saveLocale: false,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<AddonStore>.value(value: addonStore),
          ChangeNotifierProvider(create: (_) => SettingsProvider()),
          ChangeNotifierProvider(create: (_) => AppDependencyProvider()),
          ChangeNotifierProvider<RecentProvider>(create: (_) => FakeRecent()),
          ChangeNotifierProvider<BookmarkProvider>(
              create: (_) => FakeBookmarks()),
        ],
        child: Builder(builder: (context) {
          final addonTheme = addonStore.theme;
          final mode = addonTheme.mode ?? 'dark';
          final theme = applyDesign(
            applyAddonTheme(
              Styles.themeData(
                appThemeMode: mode,
                isM3Enabled: true,
                lightDynamicColor: null,
                darkDynamicColor: null,
                context: context,
                appColor: AppColorsList().appColors(mode != 'light').first,
              ),
              addonTheme,
            ),
            design,
          );
          return MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            debugShowCheckedModeBanner: false,
            theme: theme,
            builder: (context, child) {
              final content =
                  DesignHost(design: design, playIntro: false, child: child!);
              return windowsExperience
                  ? DesktopExperienceHost(child: content)
                  : content;
            },
            home: home,
          );
        }),
      ),
    );

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Rect? rectOf(WidgetTester tester, Finder f) =>
    f.evaluate().isEmpty ? null : tester.getRect(f.first);
