// 4.7.0 item L: switching the app language refetches what's on show —
// Home rows and hero, the details page — in both directions, without a
// restart.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/catalog/details_play.dart';
import 'package:flixquest/catalog/home_feed_controller.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/l10n/content_language.dart';
import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:flixquest/mobile/screens/title_details_screen.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/models/genres.dart';
import 'package:flixquest/models/movie.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';

/// The PC image cache asks for its folders; a temp dir stands in.
class _Paths extends PathProviderPlatform {
  final String dir = Directory.systemTemp.createTempSync('lang').path;
  @override
  Future<String?> getTemporaryPath() async => dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
  @override
  Future<String?> getApplicationDocumentsPath() async => dir;
  @override
  Future<String?> getApplicationCachePath() async => dir;
}

String get _lang => ContentLanguage.app.value;

String _title(int id) => _lang == 'de' ? 'Film $id' : 'Movie $id';
String _overview(int id) =>
    _lang == 'de' ? 'Deutsche Handlung $id' : 'English plot $id';

/// TMDB as a fake: every answer in the language asked at request time,
/// registered as the real catalogue does.
class _LangFeed implements HomeFeedSource {
  int loads = 0;
  final Set<String> asked = <String>{};

  List<MediaItem> _items(Iterable<int> ids) {
    loads++;
    asked.add(_lang);
    final items = <MediaItem>[
      for (final id in ids)
        MediaItem.fromMovie(Movie(
            id: id,
            title: _title(id),
            overview: _overview(id),
            backdropPath: '/b$id.jpg',
            posterPath: '/p$id.jpg',
            voteAverage: 7.5,
            releaseDate: '2024-01-01')),
    ];
    LocalizedTexts.instance.remember(items, _lang);
    return items;
  }

  @override
  Future<List<MediaItem>> list(MediaKind kind, HomeList list) async =>
      kind == MediaKind.movie
          ? _items(<int>[list.index * 10 + 1, list.index * 10 + 2])
          : const <MediaItem>[];
  @override
  Future<List<MediaItem>> discover(MediaKind kind,
          {required int page, required int year, required int genreId}) async =>
      const <MediaItem>[];
  @override
  Future<List<MediaItem>> genre(MediaKind kind, int genreId) async =>
      const <MediaItem>[];
  @override
  Future<List<MediaItem>> service(MediaKind kind, int providerId) async =>
      const <MediaItem>[];
  @override
  Future<List<Genres>> genres(MediaKind kind) async => const <Genres>[];
}

class _LangDetails extends FakeDetails {
  int movies = 0;
  @override
  Future<MovieDetails> movie(int id) async {
    movies++;
    return MovieDetails(
        title: _title(id), overview: _overview(id), runtime: 100);
  }
}

MediaItem _stored() => MediaItem.fromMovie(Movie(
    id: 671,
    title: 'Saved title',
    overview: 'Overview saved in another language',
    posterPath: null,
    backdropPath: null));

void main() {
  setUpAll(() async {
    dotenv.testLoad(
        fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
    await loadTestFonts();
    PathProviderPlatform.instance = _Paths();
    FallbackImage.offline = true;
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    await EasyLocalization.ensureInitialized();
    await addonStore.load();
    LocalizedTexts.instance.clear();
    LocalizedTexts.instance.fetch =
        (kind, id, lang) async => const LocalizedText(title: '', overview: '');
    ContentLanguage.app.value = 'en';
  });

  tearDown(() {
    DesignHost.apply(AppDesign.classic);
    ContentLanguage.app.value = 'en';
    LocalizedTexts.instance
      ..clear()
      ..fetch = null;
  });

  Future<SettingsProvider> pump(WidgetTester tester, Widget screen,
      {required String start, bool scaffold = false}) async {
    const design = AppDesign.classic;
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    DesignHost.apply(design);
    await tester.pumpWidget(
        testApp(design, scaffold ? Scaffold(body: screen) : screen));
    await settle(tester);
    final settings = Provider.of<SettingsProvider>(
        tester.element(find.byType(screen.runtimeType)),
        listen: false);
    settings.appLanguage = start;
    await settle(tester);
    return settings;
  }

  for (final (from, to) in <(String, String)>[('de', 'en'), ('en', 'de')]) {
    testWidgets('Home: $from -> $to swaps hero and rows', (tester) async {
      final feed = _LangFeed();
      final screen =
          HomeScreen(source: feed, findTint: null, showTitleLogos: false);
      // The PC billboard hero is the one that shows an overview.
      debugIsDesktopOverride = true;
      addTearDown(() => debugIsDesktopOverride = null);
      final settings = await pump(tester, screen, start: from, scaffold: true);
      final fromTitle = from == 'de' ? 'Film ' : 'Movie ';
      final toTitle = to == 'de' ? 'Film ' : 'Movie ';
      final fromPlot = from == 'de' ? 'Deutsche Handlung' : 'English plot';
      final toPlot = to == 'de' ? 'Deutsche Handlung' : 'English plot';
      expect(find.textContaining(fromTitle), findsWidgets);
      expect(find.textContaining(fromPlot), findsWidgets);

      settings.appLanguage = to;
      await settle(tester);
      expect(feed.asked, containsAll(<String>[from, to]));
      expect(find.textContaining(toTitle), findsWidgets);
      expect(find.textContaining(toPlot), findsWidgets);
      expect(find.textContaining(fromTitle), findsNothing);
      expect(find.textContaining(fromPlot), findsNothing);
    });

    testWidgets('Details: $from -> $to refetches; stored text never shows',
        (tester) async {
      final source = _LangDetails();
      final screen = TitleDetailsScreen(
        item: _stored(),
        source: source,
        history: const WatchHistory(),
        showTitleLogos: false,
        now: () => DateTime(2026, 10, 25),
      );
      final settings = await pump(tester, screen, start: from);
      final before = source.movies;
      expect(find.textContaining('Overview saved in another language'),
          findsNothing);
      expect(find.textContaining(from == 'de' ? 'Deutsche' : 'English plot'),
          findsWidgets);

      settings.appLanguage = to;
      await settle(tester);
      expect(source.movies, greaterThan(before));
      expect(find.textContaining(to == 'de' ? 'Deutsche' : 'English plot'),
          findsWidgets);
      expect(find.textContaining(from == 'de' ? 'Deutsche' : 'English plot'),
          findsNothing);
      expect(find.textContaining('Overview saved in another language'),
          findsNothing);
    });
  }

  testWidgets('screenshot: PC home hero in English after German',
      (tester) async {
    final feed = _LangFeed();
    debugIsDesktopOverride = true;
    addTearDown(() => debugIsDesktopOverride = null);
    final settings = await pump(
        tester, HomeScreen(source: feed, findTint: null, showTitleLogos: false),
        start: 'de', scaffold: true);
    settings.appLanguage = 'en';
    await settle(tester);
    expect(find.textContaining('Deutsche Handlung'), findsNothing);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/home_hero_en_after_de.png'));
  });

  test('the registry does not leak across languages', () {
    final texts = LocalizedTexts();
    ContentLanguage.app.value = 'de';
    texts.remember(<MediaItem>[
      MediaItem.fromMovie(Movie(id: 1, title: 'Film 1', overview: 'Deutsch'))
    ], 'de');
    expect(texts.peek(MediaItem.fromMovie(Movie(id: 1, title: 'x')), 'en'),
        isNull);
  });
}
