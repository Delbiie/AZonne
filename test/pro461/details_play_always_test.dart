// 4.6.1: every movie and series page has a Play button. It used to hide
// when the item only knew its year ("2001", e.g. from Continue watching, an
// add-on catalog or an IMDb lookup) because DateTime.tryParse('2001') == null,
// and on series pages whose season list hadn't come.
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/catalog/details_play.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/mobile/screens/title_details_screen.dart';
import 'package:flixquest/mobile/widgets/details_header.dart';
import 'package:flixquest/models/movie.dart';
import 'package:flixquest/models/tv.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';

/// TMDB answering in German (the screenshot's app language).
class _GermanTmdb extends FakeDetails {
  @override
  Future<MovieDetails> movie(int id) async => MovieDetails(
      runtime: 128,
      status: 'Released',
      overview:
          'Harry erfährt an seinem elften Geburtstag, dass er ein Zauberer ist.');
}

MediaItem yearOnlyMovie() {
  final m = MediaItem.fromMovie(Movie(
    id: 671,
    title: 'Harry Potter und der Stein der Weisen',
    overview: 'Harry erfährt an seinem elften Geburtstag, dass er ein Zauberer ist.',
    voteAverage: 7.9,
  ));
  // As an add-on / IMDb lookup / Continue watching hands it over: a year.
  return MediaItem(
    kind: m.kind,
    id: m.id,
    title: m.title,
    overview: m.overview,
    posterPath: null,
    backdropPath: null,
    rating: 7.9,
    releaseDate: '2001',
    movie: m.movie,
  );
}

MediaItem undatedMovie() => const MediaItem(
      kind: MediaKind.movie,
      id: 672,
      title: 'No Date',
      overview: '',
      posterPath: null,
      backdropPath: null,
      rating: null,
      releaseDate: null,
    );

MediaItem seasonlessShow() => MediaItem.fromSeries(TV(id: 1399, name: 'Show'));

void main() {
  setUpAll(() async {
    dotenv.testLoad(
        fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
    await loadTestFonts();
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

  const sizes = <String, Size>{
    'phone': Size(393, 852),
    'pc': Size(1440, 900),
  };

  for (final design in AppDesign.presets) {
    for (final size in sizes.entries) {
      for (final entry in <String, MediaItem Function()>{
        'year-only movie': yearOnlyMovie,
        'undated movie': undatedMovie,
        'series without seasons': seasonlessShow,
      }.entries) {
        testWidgets('${design.id} ${size.key}: ${entry.key} has Play',
            (tester) async {
          tester.view.physicalSize = size.value * 2;
          tester.view.devicePixelRatio = 2;
          addTearDown(tester.view.reset);
          await addonStore.chooseDesign(
              DesignPresets.addonJson(design), DesignPresets.keys);
          DesignHost.apply(design);
          await tester.pumpWidget(testApp(
            design,
            TitleDetailsScreen(
              item: entry.value(),
              source: FakeDetails(),
              history: const WatchHistory(),
              showTitleLogos: false,
              now: () => DateTime(2026, 10, 25),
            ),
            locale: const Locale('de'),
          ));
          await settle(tester);
          expect(find.byType(DetailsPlayButton), findsOneWidget);
        });
      }
    }
  }

  testWidgets('screenshot: Netflix phone, German, year-only movie',
      (tester) async {
    final design =
        AppDesign.presets.firstWhere((d) => d.kind == DesignKind.netflix);
    tester.view.physicalSize = const Size(393 * 2, 852 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await addonStore.chooseDesign(
        DesignPresets.addonJson(design), DesignPresets.keys);
    DesignHost.apply(design);
    await tester.pumpWidget(testApp(
      design,
      TitleDetailsScreen(
        item: yearOnlyMovie(),
        source: _GermanTmdb(),
        history: const WatchHistory(),
        showTitleLogos: false,
        now: () => DateTime(2026, 10, 25),
      ),
      locale: const Locale('de'),
    ));
    await settle(tester);
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/play_button_netflix_de.png'));
  });
}
