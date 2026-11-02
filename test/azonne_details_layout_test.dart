import 'dart:async';
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/addons/ui/addon_meta_screen.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/catalog/details_play.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/desktop/experience/desktop_experience.dart';
import 'package:flixquest/desktop/experience/details_layout.dart';
import 'package:flixquest/mobile/screens/title_details_screen.dart';
import 'package:flixquest/mobile/widgets/category_section.dart';
import 'package:flixquest/models/movie.dart';
import 'package:flixquest/models/tv.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pro440/harness.dart';

Widget desktopTestApp(AppDesign design, Widget home) =>
    testApp(design, home, windowsExperience: true);

void main() {
  setUpAll(() async {
    dotenv.testLoad(
        fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
    await loadTestFonts();
    FallbackImage.offline = true;
  });
  setUp(() async {
    debugIsDesktopOverride = true;
    SharedPreferences.setMockInitialValues(
        {DesktopExperience.setupKey: true, DesktopExperience.modeKey: 'pc'});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    await DesktopExperience.instance.load();
    await EasyLocalization.ensureInitialized();
    await addonStore.load();
    for (final addon in List<InstalledAddon>.of(addonStore.all)) {
      await addonStore.remove(addon.key);
    }
  });
  tearDown(() {
    debugIsDesktopOverride = null;
    DesignHost.apply(AppDesign.classic);
  });
  testWidgets('long synopsis has explicit expand/collapse; short text has none',
      (tester) async {
    var expanded = false;
    final text = List.filled(35, 'Long synopsis with details.').join(' ');
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                width: 360,
                child: StatefulBuilder(
                    builder: (context, update) => DesktopSynopsis(
                        text: text,
                        expanded: expanded,
                        moreLabel: 'Read more',
                        lessLabel: 'Read less',
                        onToggle: () =>
                            update(() => expanded = !expanded)))))));
    final collapsed = tester.getSize(find.text(text)).height;
    await tester.tap(find.text('Read more'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text(text)).height, greaterThan(collapsed));
    await tester.ensureVisible(find.text('Read less'));
    await tester.tap(find.text('Read less'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text(text)).height, collapsed);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DesktopSynopsis(
                text: 'Short synopsis.',
                expanded: false,
                moreLabel: 'Read more',
                lessLabel: 'Read less',
                onToggle: () {}))));
    expect(find.text('Read more'), findsNothing);
  });

  for (final movie in [false, true]) {
    testWidgets('add-on ${movie ? "movie" : "series"} keeps full TMDB facts',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final item = MediaItem(
        id: 123,
        kind: movie ? MediaKind.movie : MediaKind.series,
        title: 'An add-on title',
        overview: '',
        posterPath: null,
        backdropPath: null,
        rating: null,
        releaseDate: '2015',
      );
      await tester.pumpWidget(desktopTestApp(
          AppDesign.classic,
          TitleDetailsScreen(
            item: item,
            source: _FullFacts(),
            history: const WatchHistory(),
            showTitleLogos: false,
          )));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('desktop-details-tab-about')));
      await settle(tester);
      expect(find.text('October 5, 2015'), findsOneWidget);
      expect(find.text('JA'), findsOneWidget);
      expect(find.text('Original Japanese title'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  for (final tv in [false, true]) {
    for (final design in AppDesign.presets) {
      testWidgets(
          '${design.id} ${tv ? "TV" : "PC"}: title, actions and all tabs above fold',
          (tester) async {
        await sharedPrefsSingleton.setString(
            DesktopExperience.modeKey, tv ? 'television' : 'pc');
        await DesktopExperience.instance.load();
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await addonStore.chooseDesign(
            DesignPresets.addonJson(design), DesignPresets.keys);
        DesignHost.apply(design);
        await tester.pumpWidget(desktopTestApp(
            design,
            DesktopExperienceScope(
                child: TitleDetailsScreen(
                    item: fakeMovie(9),
                    source: FakeDetails(),
                    history: const WatchHistory(),
                    showTitleLogos: false))));
        await settle(tester);
        expect(tester.takeException(), isNull);
        final hero =
            tester.getRect(find.byKey(const ValueKey('desktop-details-hero')));
        expect(hero.height, lessThan(tv ? 580 : 420));
        expect(find.byKey(const ValueKey('details-action-list')).hitTestable(),
            findsOneWidget);
        for (final tab in desktopDetailsTabs(isMovie: true)) {
          final finder =
              find.byKey(ValueKey('desktop-details-tab-${tab.name}'));
          expect(finder.hitTestable(), findsOneWidget);
          await tester.tap(finder);
          await settle(tester);
          expect(tester.takeException(), isNull);
        }
        final back = find.byKey(const ValueKey('desktop-details-back'));
        expect(tester.getRect(back).top, lessThan(12));
        expect(back.hitTestable(), findsOneWidget);
      });
    }
  }
  testWidgets(
      'add-on details keep play and episodes visible without giant cover',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const meta = StremioMeta(
        id: 'custom:1',
        type: 'series',
        name: 'One Punch Man',
        description: 'A hero looking for a worthy opponent.',
        releaseInfo: '2015',
        cast: [
          'Makoto Furukawa'
        ],
        directors: [
          'Shingo Natsume'
        ],
        videos: [
          StremioVideo(
              id: 'custom:1:1:1',
              title: 'The Strongest Man',
              season: 1,
              episode: 1)
        ],
        trailerYtIds: [
          'testTrailer'
        ]);
    await tester.pumpWidget(desktopTestApp(AppDesign.classic,
        DesktopExperienceScope(child: const AddonMetaScreen(preview: meta))));
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(
        find.byKey(const ValueKey('addon-play')).hitTestable(), findsOneWidget);
    expect(find.text('1. The Strongest Man').hitTestable(), findsOneWidget);
    expect(
        tester
            .getSize(find.byKey(const ValueKey('desktop-details-hero')))
            .height,
        lessThan(420));
    await tester.tap(find.byKey(const ValueKey('desktop-details-tab-about')));
    await settle(tester);
    expect(find.text('Shingo Natsume'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('native metadata keeps the original add-on stream action',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var opens = 0;
    await tester.pumpWidget(desktopTestApp(
        AppDesign.classic,
        DesktopExperienceScope(
            child: TitleDetailsScreen(
          item: fakeMovie(9),
          source: FakeDetails(),
          history: const WatchHistory(),
          showTitleLogos: false,
          onAddonStreams: (_) async {
            opens++;
          },
        ))));
    await settle(tester);
    final action = find.byKey(const ValueKey('details-action-addons'));
    expect(action.hitTestable(), findsOneWidget);
    await tester.tap(action);
    await settle(tester);
    expect(opens, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('add-on action cannot open twice and recovers after a failure',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pending = Completer<void>();
    var opens = 0;
    await tester.pumpWidget(desktopTestApp(
        AppDesign.classic,
        DesktopExperienceScope(
            child: TitleDetailsScreen(
          item: fakeMovie(9),
          source: FakeDetails(),
          history: const WatchHistory(),
          showTitleLogos: false,
          onAddonStreams: (_) {
            opens++;
            return opens == 1 ? pending.future : Future<void>.value();
          },
        ))));
    await settle(tester);
    final action = find.byKey(const ValueKey('details-action-addons'));
    await tester.tap(action);
    await tester.tap(action);
    await tester.pump();
    expect(opens, 1);
    expect(
        find.descendant(
            of: action, matching: find.byType(CircularProgressIndicator)),
        findsOneWidget);
    pending.completeError(StateError('temporary lookup failure'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    await tester.tap(action);
    await settle(tester);
    expect(opens, 2);
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(800, 500), const Size(3840, 2160)]) {
    testWidgets('desktop details fit ${size.width} x ${size.height}',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(desktopTestApp(
          AppDesign.classic,
          DesktopExperienceScope(
              child: TitleDetailsScreen(
            item: fakeMovie(9),
            source: FakeDetails(),
            history: const WatchHistory(),
            showTitleLogos: false,
          ))));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('desktop-details-back')).hitTestable(),
          findsOneWidget);
      expect(find.byKey(const ValueKey('details-action-list')).hitTestable(),
          findsOneWidget);
    });
  }

  testWidgets('search feature artwork stays compact on a large Windows screen',
      (tester) async {
    tester.view.physicalSize = const Size(2560, 1440);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(desktopTestApp(
        AppDesign.classic,
        DesktopExperienceScope(
            child: Scaffold(
                body: Column(children: [
          FeatureCard(item: fakeMovie(9)),
          const Text('More results'),
        ])))));
    await settle(tester);
    expect(
        tester.getSize(find.byKey(const ValueKey('feature-card-art'))).height,
        lessThanOrEqualTo(320));
    expect(find.text('More results').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _FullFacts extends FakeDetails {
  @override
  Future<MovieDetails> movie(int id) async => MovieDetails.fromJson({
        'id': id,
        'original_title': 'Original Japanese title',
        'release_date': '2015-10-05',
        'original_language': 'ja',
        'runtime': 123,
      });
  @override
  Future<TVDetails> series(int id) async => TVDetails.fromJson({
        'id': id,
        'original_name': 'Original Japanese title',
        'first_air_date': '2015-10-05',
        'original_language': 'ja',
        'episode_run_time': [24],
      });
}
