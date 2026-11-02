// 4.4.1 item 4: the TV settings grouped as on phones (Account, Appearance,
// Playback, Sources & add-ons, Torrent, Storage, About), in English and
// German. Tall view so every group shows; any overflow fails.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/tv/app/tv_design.dart';
import 'package:flixquest/tv/screens/tv_settings_screen.dart';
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
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    await EasyLocalization.ensureInitialized();
  });
  tearDown(() => AppLanguage.current = 'en');

  for (final lang in <String>['en', 'de']) {
    testWidgets('tv settings $lang', (tester) async {
      tester.view.physicalSize = const Size(1280 * 1.5, 2000 * 1.5);
      tester.view.devicePixelRatio = 1.5;
      addTearDown(tester.view.reset);
      AppLanguage.current = lang;
      await tester.pumpWidget(testApp(
        AppDesign.classic,
        Scaffold(
          backgroundColor: const Color(0xFF0B0C0E),
          body: TvSettingsScreen(
            metrics: TvShellMetrics.fromConstraints(
                const BoxConstraints.tightFor(width: 1280, height: 2000)),
          ),
        ),
        locale: Locale(lang),
      ));
      await settle(tester);
      expect(tester.takeException(), isNull, reason: 'no overflow');
      for (final heading in lang == 'en'
          ? <String>['Account', 'Playback', 'Sources & add-ons', 'Torrent']
          : <String>['Konto', 'Wiedergabe', 'Quellen & Add-ons', 'Torrent']) {
        expect(find.textContaining(RegExp(heading, caseSensitive: false)),
            findsWidgets);
      }
      expect(find.byKey(const ValueKey<String>('subtitle-language')),
          findsNothing);
      expect(
          find.byKey(const ValueKey<String>('video-resolution')), findsNothing);
      expect(find.byKey(const ValueKey<String>('auto-load-sources')),
          findsNothing);
      expectNoBrokenWords(tester, 'tv settings $lang');
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('goldens/tv_settings_$lang.png'));
      final f = File('test/pro441/goldens/tv_settings_$lang.png');
      if (autoUpdateGoldenFiles && f.existsSync()) {
        Directory('/workspace/screens/v441/tv').createSync(recursive: true);
        f.copySync('/workspace/screens/v441/tv/settings_$lang.png');
      }
    });
  }
}
