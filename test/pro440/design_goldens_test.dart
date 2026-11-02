// 4.4.0 release goldens: Home, details, Search and Settings for every design
// in English and German. At 360 dp (the narrowest supported phone) in German,
// the longest strings, so this is also the item 7 overflow pass: any
// RenderFlex overflow fails the test. `--update-goldens` copies the shots to
// /workspace/screens/v441/release.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/catalog/catalog_controller.dart';
import 'package:flixquest/catalog/details_play.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/mobile/app/mobile_shell.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:flixquest/mobile/screens/search_screen.dart';
import 'package:flixquest/mobile/screens/title_details_screen.dart';
import 'package:flixquest/models/genres.dart';
import 'package:flixquest/screens/common/settings.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'harness.dart';
import '../pro441/word_breaks.dart';

Future<SearchSuggestions> _suggestions() async => SearchSuggestions(
      topSearches: <MediaItem>[for (var i = 0; i < 6; i++) fakeMovie(i)],
      movieGenres: <Genres>[
        Genres(genreID: 28, genreName: 'Action'),
        Genres(genreID: 35, genreName: 'Comedy'),
        Genres(genreID: 18, genreName: 'Drama'),
        Genres(genreID: 878, genreName: 'Science Fiction'),
      ],
      seriesGenres: <Genres>[
        Genres(genreID: 80, genreName: 'Crime'),
        Genres(genreID: 99, genreName: 'Documentary'),
      ],
    );

Future<void> _shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/v440/$name.png'));
  final f = File('test/pro440/goldens/v440/$name.png');
  if (autoUpdateGoldenFiles && f.existsSync()) {
    Directory('/workspace/screens/v441/release').createSync(recursive: true);
    f.copySync('/workspace/screens/v441/release/$name.png');
  }
}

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

  tearDown(() {
    DesignHost.apply(AppDesign.classic);
    AppLanguage.current = 'en';
  });

  for (final lang in <String>['en', 'de']) {
    for (final design in AppDesign.presets) {
      Future<void> pumpPage(WidgetTester tester, Widget page) async {
        // German at 360 dp, English at a common 393 dp.
        final width = lang == 'de' ? 360.0 : 393.0;
        tester.view.physicalSize = Size(width * 2, 800 * 2);
        tester.view.devicePixelRatio = 2;
        tester.view.padding = const FakeViewPadding(top: 48, bottom: 32);
        addTearDown(tester.view.reset);
        AppLanguage.current = lang;
        await addonStore.chooseDesign(
            DesignPresets.addonJson(design), DesignPresets.keys);
        await tester.pumpWidget(testApp(design, page, locale: Locale(lang)));
        await settle(tester);
        expect(tester.takeException(), isNull, reason: 'no overflow');
      }

      final id = '${design.id}_$lang';
      testWidgets('$id home', (tester) async {
        await pumpPage(
          tester,
          MobileShell(
            preferences: sharedPrefsSingleton,
            tabBuilders: <MobileTab, WidgetBuilder>{
              MobileTab.home: (_) => HomeScreen(
                    source: FakeFeed(),
                    findTint: null,
                    showTitleLogos: false,
                    now: () => DateTime(2026, 10, 17),
                  ),
            },
          ),
        );
        expectNoBrokenWords(tester, '${id}_home');
        await _shot(tester, '${id}_home');
      });
      testWidgets('$id details', (tester) async {
        await pumpPage(
          tester,
          TitleDetailsScreen(
            item: fakeMovie(9),
            source: FakeDetails(),
            history: const WatchHistory(),
            showTitleLogos: false,
            now: () => DateTime(2026, 10, 17),
          ),
        );
        expectNoBrokenWords(tester, '${id}_details');
        await _shot(tester, '${id}_details');
      });
      testWidgets('$id search', (tester) async {
        await pumpPage(
          tester,
          const Scaffold(body: SearchScreen(loadSuggestions: _suggestions)),
        );
        expectNoBrokenWords(tester, '${id}_search');
        await _shot(tester, '${id}_search');
      });
      testWidgets('$id settings', (tester) async {
        await pumpPage(tester, const Settings());
        expectNoBrokenWords(tester, '${id}_settings');
        await _shot(tester, '${id}_settings');
        // Every group fits too, not only the first screen.
        final list = find.byType(Scrollable).first;
        final pos = tester.state<ScrollableState>(list).position;
        for (var i = 0; i < 20 && pos.pixels < pos.maxScrollExtent; i++) {
          pos.jumpTo((pos.pixels + 500).clamp(0, pos.maxScrollExtent));
          await tester.pump(const Duration(milliseconds: 50));
          expect(tester.takeException(), isNull, reason: 'no overflow');
        }
      });
    }
  }
}
