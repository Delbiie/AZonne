// Item 1 (4.4.0): no content under bars, per design, at 360/393/412 dp and
// font scale 1.0/1.3, with and without a hero.
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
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
import 'package:flixquest/mobile/widgets/hero_card.dart';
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

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Rect? _rectOf(WidgetTester tester, Finder f) =>
    f.evaluate().isEmpty ? null : tester.getRect(f.first);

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
    for (final width in <double>[360, 393, 412]) {
      for (final scale in <double>[1.0, 1.3]) {
        for (final noHero in <bool>[false, true]) {
          testWidgets(
              '${design.id} ${width.toInt()}dp x$scale'
              '${noHero ? ' no hero' : ''}: nothing under the bars',
              (tester) async {
            tester.view.physicalSize = Size(width * 2.625, 2340);
            tester.view.devicePixelRatio = 2.625;
            tester.view.padding = const FakeViewPadding(top: 63, bottom: 63);
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.view.reset);
            addTearDown(
                tester.platformDispatcher.clearTextScaleFactorTestValue);
            final json = DesignPresets.addonJson(design);
            if (noHero && json != null) {
              // A layout that hides the hero: the first row is then
              // Continue Watching (or whatever the layout puts first).
              final layout =
                  Map<String, Object>.of(json['layout'] as Map<String, Object>);
              layout['hide'] = <String>[
                ...((layout['hide'] as List?)?.cast<String>() ??
                    const <String>[]),
                'hero',
              ];
              json['layout'] = layout;
            }
            await addonStore.chooseDesign(json, DesignPresets.keys);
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
            expect(tester.takeException(), isNull, reason: 'no overflow');
            final header =
                _rectOf(tester, find.byKey(const ValueKey('home-header')));
            final topTabs = _rectOf(tester, find.byType(MobileTopTabs));
            final top = <double>[
              if (header != null) header.bottom,
              if (topTabs != null) topTabs.bottom,
            ].fold<double>(0, (a, b) => a > b ? a : b);
            final nav = _rectOf(tester, find.byType(MobileNavBar));
            // At rest, no row text sits under the top bars (the hero may run
            // under a floating header; its own texts are laid out clear).
            final content = find.descendant(
                of: find.byType(HomeScreen), matching: find.byType(Scrollable));
            final hero = find.byType(HeroCarousel);
            final heroEls = hero.evaluate().toSet();
            final headerEls =
                find.byKey(const ValueKey('home-header')).evaluate().toSet();
            for (final e in find
                .descendant(of: content.first, matching: find.byType(Text))
                .evaluate()) {
              var inHero = false, inHeader = false;
              e.visitAncestorElements((a) {
                if (heroEls.contains(a)) inHero = true;
                if (headerEls.contains(a)) inHeader = true;
                return !inHero && !inHeader;
              });
              if (inHeader) continue;
              final r = tester.getRect(find.byElementPredicate((x) => x == e));
              if (r.bottom <= 0 || r.height == 0) continue;
              expect(r.top, greaterThanOrEqualTo(top - 0.5),
                  reason: '"${(e.widget as Text).data}" under the top bar '
                      '(${r.top} < $top)');
            }
            if (noHero) {
              final cw = find.text(tr('continue_watching'));
              if (cw.evaluate().isNotEmpty) {
                expect(tester.getRect(cw.first).top,
                    greaterThanOrEqualTo(top - 0.5));
              }
            }
            // Scrolled to the end, the last content clears the bottom bar.
            final scrollable = find.descendant(
                of: find.byType(HomeScreen), matching: find.byType(Scrollable));
            final state = tester.state<ScrollableState>(scrollable.first);
            // Lazy rows grow the extent as they build: jump until stable.
            for (var i = 0; i < 12; i++) {
              final max = state.position.maxScrollExtent;
              state.position.jumpTo(max);
              await tester.pump(const Duration(milliseconds: 100));
              if (state.position.maxScrollExtent == max) break;
            }
            await _settle(tester);
            if (nav != null) {
              final view = tester.getRect(scrollable.first);
              final texts = find.descendant(
                  of: scrollable.first, matching: find.byType(Text));
              var lowest = 0.0;
              var lowestText = '';
              for (final e in texts.evaluate()) {
                final r =
                    tester.getRect(find.byElementPredicate((x) => x == e));
                if (r.bottom <= view.bottom && r.bottom > lowest) {
                  lowest = r.bottom;
                  lowestText = '${(e.widget as Text).data} $r';
                }
              }
              expect(lowest, lessThanOrEqualTo(nav.top + 0.5),
                  reason: 'last row under the bottom bar '
                      '($lowest > ${nav.top}) $lowestText view $view');
            }
            expect(tester.takeException(), isNull);
          });
        }
      }
    }

    for (final width in <double>[360, 412]) {
      for (final scale in <double>[1.0, 1.3]) {
        testWidgets(
            '${design.id} details ${width.toInt()}dp x$scale: clear of the '
            'status bar and back button', (tester) async {
          tester.view.physicalSize = Size(width * 2.625, 2340);
          tester.view.devicePixelRatio = 2.625;
          tester.view.padding = const FakeViewPadding(top: 63, bottom: 63);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await addonStore.chooseDesign(
              DesignPresets.addonJson(design), DesignPresets.keys);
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
          expect(tester.takeException(), isNull, reason: 'no overflow');
          final back = find.byTooltip('Back');
          final backRect =
              back.evaluate().isEmpty ? null : tester.getRect(back.first);
          final bars = find.byType(SliverAppBar).evaluate().toSet();
          for (final e in find.byType(Text).evaluate()) {
            var inBar = false;
            e.visitAncestorElements((a) {
              if (bars.contains(a)) inBar = true;
              return !inBar;
            });
            if (inBar) continue;
            final r = tester.getRect(find.byElementPredicate((x) => x == e));
            if (r.isEmpty || r.bottom <= 0) continue;
            final text = (e.widget as Text).data ?? '';
            expect(r.top, greaterThanOrEqualTo(24 - 0.5),
                reason: '"$text" under the status bar');
            if (backRect != null) {
              expect(r.overlaps(backRect), isFalse,
                  reason: '"$text" under the back button');
            }
          }
        });
      }
    }
  }
}
