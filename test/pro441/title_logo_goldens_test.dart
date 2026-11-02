// 4.4.1 item 5: title logos on in the Home spotlight and on the details page,
// answered offline (a TMDB images reply from a fake client, a test wordmark
// as the image), so the goldens show where each design puts the logo.
// `--update-goldens` copies the shots to /workspace/screens/v441/logos.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/catalog/details_play.dart';
import 'package:flixquest/catalog/title_logos.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/design/title_logo.dart';
import 'package:flixquest/mobile/app/mobile_shell.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:flixquest/mobile/screens/title_details_screen.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';
import 'word_breaks.dart';

int lookups = 0;

Future<void> _shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/logos/$name.png'));
  final f = File('test/pro441/goldens/logos/$name.png');
  if (autoUpdateGoldenFiles && f.existsSync()) {
    Directory('/workspace/screens/v441/logos').createSync(recursive: true);
    f.copySync('/workspace/screens/v441/logos/$name.png');
  }
}

/// Decodes the logos on screen (image decoding needs real async), then
/// lets them paint.
Future<void> _decodeLogos(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final e in find
        .descendant(of: find.byType(TitleLogo), matching: find.byType(Image))
        .evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await settle(tester);
}

void main() {
  late final MemoryImage logo;
  setUpAll(() async {
    dotenv.testLoad(
        fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
    await loadTestFonts();
    FallbackImage.offline = true;
    logo = MemoryImage(
        File('test/pro441/fixtures/title_logo.png').readAsBytesSync());
    TitleLogo.debugImage = (_) => logo;
    TitleLogos.debugClient = () => MockClient((req) async {
          lookups++;
          return http.Response(
              '{"logos":[{"file_path":"/night_train.png","iso_639_1":"en",'
              '"aspect_ratio":4.0,"vote_average":5.3}]}',
              200);
        });
  });
  tearDownAll(() {
    TitleLogo.debugImage = null;
    TitleLogos.debugClient = null;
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

  for (final design in AppDesign.presets) {
    for (final lang in <String>['en', 'de']) {
      Future<void> pump(WidgetTester tester, Widget page) async {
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
        await _decodeLogos(tester);
        expect(tester.takeException(), isNull, reason: 'no overflow');
      }

      final id = '${design.id}_$lang';
      if (lang == 'en') {
        testWidgets('$id home with title logos', (tester) async {
          final before = lookups;
          await pump(
            tester,
            MobileShell(
              preferences: sharedPrefsSingleton,
              tabBuilders: <MobileTab, WidgetBuilder>{
                MobileTab.home: (_) => HomeScreen(
                      source: FakeFeed(),
                      findTint: null,
                      showTitleLogos: true,
                      now: () => DateTime(2026, 10, 17),
                    ),
              },
            ),
          );
          expect(lookups, greaterThan(before), reason: 'logo looked up');
          expect(
              find.descendant(
                  of: find.byType(TitleLogo), matching: find.byType(Image)),
              findsWidgets,
              reason: 'the spotlight shows the logo, not the name');
          expectNoBrokenWords(tester, '${id}_home_logo');
          await _shot(tester, '${id}_home_logo');
          await tester.pumpWidget(const SizedBox());
        });
      }
      testWidgets('$id details with title logo', (tester) async {
        await pump(
          tester,
          TitleDetailsScreen(
            item: fakeMovie(9),
            source: FakeDetails(),
            history: const WatchHistory(),
            showTitleLogos: true,
            now: () => DateTime(2026, 10, 17),
          ),
        );
        expect(
            find.descendant(
                of: find.byType(TitleLogo), matching: find.byType(Image)),
            findsOneWidget);
        expectNoBrokenWords(tester, '${id}_details_logo');
        await _shot(tester, '${id}_details_logo');
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
