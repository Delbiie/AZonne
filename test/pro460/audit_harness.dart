// 4.6.0 audit harness: every main screen, every design, phone / landscape /
// tablet / PC, EN + DE. Shared by the audit (before/after shots) and the
// 4.6.0 layout checks.
import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/desktop/desktop_frame.dart';
import 'package:flixquest/desktop/ui_zoom.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/catalog/new_and_hot.dart';
import 'package:flixquest/constants/theme_data.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/models/genres.dart';
import 'package:flixquest/models/movie.dart';
import 'package:flixquest/models/offline_download.dart';
import 'package:flixquest/models/tv.dart';
import 'package:flixquest/models/wellness.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/bookmark_provider.dart';
import 'package:flixquest/provider/offline_download_provider.dart';
import 'package:flixquest/provider/recently_watched_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/provider/wellness_provider.dart';
import 'package:flixquest/services/offline_download_service.dart';
import 'package:flixquest/translations/codegen_loader.g.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../pro440/harness.dart';

/// A viewport the app must work in.
class AuditSize {
  const AuditSize(this.id, this.width, this.height, this.dpr,
      {this.padding = const FakeViewPadding(), this.desktop = false});
  final String id;
  final double width, height, dpr;
  final FakeViewPadding padding;
  final bool desktop;

  void apply(WidgetTester tester) {
    tester.view.physicalSize = Size(width * dpr, height * dpr);
    tester.view.devicePixelRatio = dpr;
    tester.view.padding = padding;
    tester.view.viewPadding = padding;
    addTearDown(tester.view.reset);
  }
}

const auditSizes = <AuditSize>[
  AuditSize('phone', 393, 852, 2,
      padding: FakeViewPadding(top: 48 * 2, bottom: 32 * 2)),
  AuditSize('land', 852, 393, 2,
      padding: FakeViewPadding(left: 48 * 2, bottom: 20 * 2)),
  AuditSize('tablet', 1280, 800, 1.5,
      padding: FakeViewPadding(top: 24 * 1.5, bottom: 24 * 1.5)),
  AuditSize('pc', 1920, 1080, 1, desktop: true),
  AuditSize('pc1440', 2560, 1440, 1, desktop: true),
  AuditSize('pcuw', 3440, 1440, 1, desktop: true),
];

class FakeSeriesDetails extends FakeDetails {
  @override
  Future<TVDetails> series(int id) async => TVDetails(
        id: id,
        numberOfSeasons: 2,
        numberOfEpisodes: 16,
        status: 'Returning Series',
        tagline: 'Everyone has a secret.',
        seasons: <Seasons>[
          for (var s = 1; s <= 2; s++)
            Seasons(
                seasonNumber: s,
                name: 'Season $s',
                episodeCount: 8,
                airDate: '202${3 + s}-10-01'),
        ],
      );
  @override
  Future<List<EpisodeList>> season(int seriesId, int seasonNumber) async =>
      <EpisodeList>[
        for (var e = 1; e <= 8; e++)
          EpisodeList(
            episodeNumber: e,
            seasonNumber: seasonNumber,
            name: <String>[
              'Pilot',
              'The Lighthouse',
              'Low Tide',
              'Signals',
              'Undertow',
              'Harbour Lights',
              'Northern Echo',
              'Homecoming'
            ][e - 1],
            overview: 'Mara follows the trail of the missing ferry.',
            runtime: 52,
            airDate: '2024-10-0$e',
            voteAverage: 8.1,
          ),
      ];
}

class FakeHot implements NewAndHotSource {
  @override
  Future<List<MediaItem>> upcomingMovies() async => <MediaItem>[
        for (var i = 0; i < 5; i++)
          MediaItem.fromMovie(Movie(
            id: 30 + i,
            title: fakeNames[(30 + i) % fakeNames.length],
            overview: 'A courier on the last night train finds a city that '
                'should not exist.',
            voteAverage: 7.4,
            posterPath: '/p$i.jpg',
            backdropPath: '/b$i.jpg',
            genreIds: const <int>[28, 878],
            releaseDate: '2026-10-${20 + i * 2}',
          )),
      ];
  @override
  Future<List<MediaItem>> seriesPremieres(DateTime today) async => <MediaItem>[
        for (var i = 0; i < 2; i++)
          MediaItem.fromSeries(TV(
            id: 40 + i,
            name: fakeNames[(40 + i) % fakeNames.length],
            overview: 'Four families, one missing child.',
            voteAverage: 8.2,
            posterPath: '/s$i.jpg',
            backdropPath: '/sb$i.jpg',
            firstAirDate: '2026-10-${21 + i * 3}',
          )),
      ];
  @override
  Future<List<MediaItem>> trending(MediaKind kind) async => <MediaItem>[
        for (var i = 0; i < 6; i++)
          kind == MediaKind.movie ? fakeMovie(50 + i) : fakeShow(60 + i)
      ];
  @override
  Future<List<Genres>> genres(MediaKind kind) async => <Genres>[];
}

class FakeStremio extends StremioClient {
  @override
  Future<List<StremioMeta>> catalog(String base, String type, String id,
          {Map<String, String> extra = const <String, String>{}}) async =>
      <StremioMeta>[
        for (var i = 0; i < 14; i++)
          StremioMeta(
            id: 'tt${1000 + i}',
            type: type,
            name: '${fakeNames[i % fakeNames.length]} ${i + 1}',
            poster: null,
            releaseInfo: '${2010 + i}',
            imdbRating: '7.${i % 10}',
          ),
      ];
}

Map<String, Object?> auditManifest() => <String, Object?>{
      'id': 'org.audit.lists',
      'version': '1.0.0',
      'name': 'Cinema Lists',
      'description': 'Curated movie and series lists',
      'resources': <String>['catalog'],
      'types': <String>['movie', 'series'],
      'catalogs': <Object>[
        for (final (i, n) in <(int, String)>[
          (0, 'Top Picks'),
          (1, 'Binge-worthy'),
          (2, 'Award Winners'),
          (3, 'New Arrivals'),
        ])
          <String, Object?>{
            'type': i.isEven ? 'movie' : 'series',
            'id': 'list$i',
            'name': n,
          },
      ],
    };

class AuditRecent extends FakeRecent {
  @override
  Future<void> fetchMovies() async {}
  @override
  Future<void> fetchEpisodes() async {}
}

class AuditBookmarks extends FakeBookmarks {
  AuditBookmarks() {
    movies = <Movie>[
      for (var i = 0; i < 4; i++)
        Movie(id: 70 + i, title: fakeNames[i], releaseDate: '2024-01-01')
    ];
  }
  @override
  Future<void> fetchBookmarks() async {}
}

class AuditWellness extends ChangeNotifier implements WellnessProvider {
  @override
  List<WellnessViewingSession> get sessions => const [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class AuditDownloads implements OfflineDownloadGateway {
  final _events = StreamController<List<OfflineDownload>>.broadcast();
  @override
  Stream<List<OfflineDownload>> get downloadEvents => _events.stream;
  @override
  Future<List<OfflineDownload>> getDownloads() async => <OfflineDownload>[
        OfflineDownload(
          id: 'd1',
          title: 'Blue Harbour',
          mediaType: 'movie',
          quality: '1080p',
          state: OfflineDownloadState.downloading,
          progress: 42,
          bytesDownloaded: 0,
          contentLength: -1,
          createdAt: DateTime(2026, 10, 20),
        ),
      ];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// [testApp] plus the providers the Mine tab and downloads need.
Widget auditApp(AppDesign design, Widget home,
        {Locale locale = const Locale('en')}) =>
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
          ChangeNotifierProvider<RecentProvider>(create: (_) => AuditRecent()),
          ChangeNotifierProvider<BookmarkProvider>(
              create: (_) => AuditBookmarks()),
          ChangeNotifierProvider<WellnessProvider>(
              create: (_) => AuditWellness()),
          ChangeNotifierProvider(
              create: (_) =>
                  OfflineDownloadProvider(service: AuditDownloads())),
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
            builder: (context, child) => DesktopFrame(
                child: UiZoom(
                    child: DesignHost(
                        design: design, playIntro: false, child: child!))),
            home: home,
          );
        }),
      ),
    );
