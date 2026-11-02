// Home and details in each layout preset, as goldens. With --update-goldens
// the images are also copied to /workspace/screens/v3.
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/addons/ui/design_picker.dart';
import 'package:flixquest/catalog/details_play.dart';
import 'package:flixquest/catalog/home_feed_controller.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/catalog/title_details_source.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/constants/theme_data.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/mobile/app/mobile_nav_bar.dart';
import 'package:flixquest/mobile/app/mobile_shell.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:flixquest/mobile/screens/title_details_screen.dart';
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
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _names = <String>[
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

MediaItem _movie(int id) => MediaItem.fromMovie(Movie(
      id: id,
      title: _names[id % _names.length],
      overview: 'A courier on the last night train finds a city that '
          'should not exist.',
      voteAverage: 7.9,
      releaseDate: '2025-03-14',
    ));
MediaItem _show(int id) => MediaItem.fromSeries(TV(
      id: id,
      name: _names[id % _names.length],
      overview: 'Four families, one missing child.',
      voteAverage: 8.4,
      firstAirDate: '2024-10-01',
    ));

class _Feed implements HomeFeedSource {
  @override
  Future<List<MediaItem>> list(MediaKind kind, HomeList list) async {
    final base = (kind == MediaKind.movie ? 0 : 100) + list.index * 10;
    return <MediaItem>[
      for (var i = 0; i < 8; i++)
        kind == MediaKind.movie ? _movie(base + i) : _show(base + i),
    ];
  }

  @override
  Future<List<MediaItem>> service(MediaKind kind, int providerId) async =>
      <MediaItem>[for (var i = 0; i < 4; i++) _movie(200 + i)];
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

class _Details implements TitleDetailsSource {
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
      page == 1 ? <MediaItem>[for (var i = 1; i < 6; i++) _movie(i)] : [];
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

class _Recent extends ChangeNotifier implements RecentProvider {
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

class _Bookmarks extends ChangeNotifier implements BookmarkProvider {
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

Future<void> _loadFonts() async {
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
  ]) {
    await load(fam, <String>[file]);
  }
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

Widget _app(AppDesign design, Widget home) => EasyLocalization(
      supportedLocales: const <Locale>[Locale('en')],
      path: 'assets/translations',
      assetLoader: const CodegenLoader(),
      startLocale: const Locale('en'),
      saveLocale: false,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<AddonStore>.value(value: addonStore),
          ChangeNotifierProvider(create: (_) => SettingsProvider()),
          ChangeNotifierProvider(create: (_) => AppDependencyProvider()),
          ChangeNotifierProvider<RecentProvider>(create: (_) => _Recent()),
          ChangeNotifierProvider<BookmarkProvider>(create: (_) => _Bookmarks()),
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
            builder: (context, child) =>
                DesignHost(design: design, playIntro: false, child: child!),
            home: home,
          );
        }),
      ),
    );

Future<void> _shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/designs/$name.png'));
  final f = File('test/goldens/designs/$name.png');
  if (autoUpdateGoldenFiles && f.existsSync()) {
    Directory('/workspace/screens/v3').createSync(recursive: true);
    f.copySync('/workspace/screens/v3/$name.png');
  }
}

/// Bounded pumps: the moving heroes repeat forever, so never settle.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  setUpAll(() async {
    dotenv.testLoad(
        fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
    await _loadFonts();
    FallbackImage.offline = true;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    await EasyLocalization.ensureInitialized();
    await addonStore.load();
    for (final a in List<InstalledAddon>.of(addonStore.all)) {
      await addonStore.remove(a.key);
    }
  });

  tearDown(() => DesignHost.apply(AppDesign.classic));

  for (final design in AppDesign.presets) {
    Future<void> choose() => addonStore.chooseDesign(
        DesignPresets.addonJson(design), DesignPresets.keys);

    testWidgets('${design.id}: home', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      await choose();
      expect(addonStore.design, design);
      await tester.pumpWidget(_app(
        design,
        MobileShell(
          preferences: sharedPrefsSingleton,
          tabBuilders: <MobileTab, WidgetBuilder>{
            MobileTab.home: (_) => HomeScreen(
                  source: _Feed(),
                  findTint: null,
                  showTitleLogos: false,
                  now: () => DateTime(2026, 10, 17),
                ),
          },
        ),
      ));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      // Each preset's own navigation.
      switch (design.nav) {
        case NavStyle.top:
          expect(find.byType(MobileTopTabs), findsOneWidget);
        default:
          expect(find.byType(MobileNavBar), findsOneWidget);
      }
      await _shot(tester, '${design.id}_home');
    });

    testWidgets('${design.id}: details', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      await choose();
      await tester.pumpWidget(_app(
        design,
        TitleDetailsScreen(
          item: _movie(9),
          source: _Details(),
          history: const WatchHistory(),
          showTitleLogos: false,
          now: () => DateTime(2026, 10, 17),
        ),
      ));
      await _settle(tester);
      expect(tester.takeException(), isNull);
      await _shot(tester, '${design.id}_details');
    });
  }

  testWidgets('picker: tapping a preset switches the whole app',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    await tester
        .pumpWidget(_app(AppDesign.classic, const DesignPickerScreen()));
    await _settle(tester);
    await _shot(tester, 'design_picker');
    for (final d in AppDesign.presets) {
      await tester.scrollUntilVisible(
          find.byKey(ValueKey('design-${d.id}')), 300,
          scrollable: find.byType(Scrollable).first);
    }
    final prime = find.byKey(const ValueKey('design-prime'));
    await tester.scrollUntilVisible(prime, -300,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(prime);
    await _settle(tester);
    expect(addonStore.design, AppDesign.prime);
    expect(addonStore.enabled.single.name, 'Prime Video-style');
    final classic = find.byKey(const ValueKey('design-classic'));
    await tester.scrollUntilVisible(classic, -300,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(classic);
    await _settle(tester);
    expect(addonStore.design, AppDesign.classic);
    expect(addonStore.enabled, isEmpty);
  });
}
