// 4.4.1 release: the About page lists this release's changes in English and
// German, and the notes fit a 360 dp phone without splitting words.
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/screens/common/pro_about.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';
import 'word_breaks.dart';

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
  });

  tearDown(() {
    DesignHost.apply(AppDesign.classic);
    AppLanguage.current = 'en';
  });

  test('version', () => expect(proVersion, '4.8.1-pro'));

  for (final (lang, width, titles) in <(String, double, List<String>)>[
    (
      'en',
      393,
      [
        'Player per design',
        'Screens per design',
        'Streaming services row',
        'TV settings and fixes',
        'Built-in first, then better',
        'Mini player',
        'Resume cache',
        'Subtitles by audio',
        'Language button',
        'Play all',
        'Audio tracks in the file',
        'Live TV',
        'Reliable torrents',
        'Skip intro and credits',
        'Controllers',
        'Fixes in 4.7.1',
        'Languages at a glance',
        'Patience with torrents',
        'Fast start',
        'Fixes in 4.7.5',
        'Fixes in 4.7.6',
        'Fixes in 4.7.7',
        'Fixes in 4.7.8',
      ],
    ),
    (
      'de',
      360,
      [
        'Player je Design',
        'Seiten je Design',
        'Reihe der Streamingdienste',
        'TV-Einstellungen und Korrekturen',
        'Erst eingebaut, dann besser',
        'Mini-Player',
        'Fortsetzen-Cache',
        'Untertitel nach Tonsprache',
        'Sprach-Taste',
        'Alle abspielen',
        'Tonspuren in der Datei',
        'Live-TV',
        'Zuverlässige Torrents',
        'Intro und Abspann überspringen',
        'Controller',
        'Korrekturen in 4.7.1',
        'Sprachen auf einen Blick',
        'Geduld mit Torrents',
        'Schnellstart',
        'Korrekturen in 4.7.5',
        'Korrekturen in 4.7.6',
        'Korrekturen in 4.7.7',
        'Korrekturen in 4.7.8',
      ],
    ),
  ]) {
    testWidgets('About notes $lang', (tester) async {
      tester.view.physicalSize = Size(width * 2, 6000 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      AppLanguage.current = lang;
      await tester.pumpWidget(testApp(AppDesign.classic,
          const Scaffold(body: SingleChildScrollView(child: ProAboutSection())),
          locale: Locale(lang)));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'no overflow');
      for (final t in titles) {
        expect(find.textContaining(t), findsWidgets, reason: t);
      }
      expect(find.textContaining('X-Ray'), findsWidgets);
      expectNoBrokenWords(tester, 'about $lang');
    });
  }
}
