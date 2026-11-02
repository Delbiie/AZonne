// 4.4.1 item 1: Discover and the add-on manager and setup screens after each
// app's own browse and settings pages, for every design in English (393 dp)
// and German (360 dp). Any overflow fails. `--update-goldens` copies the
// shots to /workspace/screens/v441/screens.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_setup.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/addons/ui/addons_screen.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/mobile/screens/discover_screen.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';
import 'word_breaks.dart';

Future<void> _shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  final f = File('test/pro441/goldens/$name.png');
  if (autoUpdateGoldenFiles && f.existsSync()) {
    Directory('/workspace/screens/v441/screens').createSync(recursive: true);
    f.copySync('/workspace/screens/v441/screens/$name.png');
  }
}

Map<String, dynamic> setupManifest() => <String, dynamic>{
      'id': 'test.cfg',
      'name': 'Configurable',
      'version': '1.0.0',
      'description': 'Streams from your debrid account.',
      'resources': <Object>[],
      'types': <String>['movie', 'series'],
      'catalogs': <Object>[],
      'behaviorHints': <String, Object>{
        'configurable': true,
        'configurationRequired': true,
      },
      'config': <Object>[
        {'key': 'apiKey', 'type': 'text', 'title': 'API key', 'required': true},
        {
          'key': 'quality',
          'type': 'select',
          'title': 'Quality',
          'options': ['1080p', '4K'],
          'default': '4K',
        },
        {'key': 'cached', 'type': 'checkbox', 'title': 'Cached only'},
        {
          'key': 'hdr',
          'type': 'checkbox',
          'title': 'HDR',
          'default': 'checked'
        },
        {'key': 'limit', 'type': 'number', 'title': 'Limit'},
      ],
    };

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
      final id = '${design.id}_$lang';
      Future<void> pump(WidgetTester tester, Widget page,
          {double height = 800}) async {
        final width = lang == 'de' ? 360.0 : 393.0;
        tester.view.physicalSize = Size(width * 2, height * 2);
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

      testWidgets('$id discover', (tester) async {
        await pump(tester, DiscoverScreen(countResults: (_) async => 1234),
            height: 1400);
        expectNoBrokenWords(tester, '${id}_discover');
        expectClearOfBar(tester, '${id}_discover');
        expectNoOverlappingText(tester, '${id}_discover');
        await _shot(tester, '${id}_discover');
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('$id discover series', (tester) async {
        await pump(tester, DiscoverScreen(countResults: (_) async => 87),
            height: 1600);
        await tester.tap(find
            .textContaining(RegExp('^${tr('series')}\$', caseSensitive: false))
            .first);
        await settle(tester);
        expect(tester.takeException(), isNull, reason: 'no overflow');
        expectNoBrokenWords(tester, '${id}_discover_series');
        expectClearOfBar(tester, '${id}_discover_series');
        expectNoOverlappingText(tester, '${id}_discover_series');
        await _shot(tester, '${id}_discover_series');
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('$id addons', (tester) async {
        await pump(tester, const AddonsScreen());
        expectNoBrokenWords(tester, '${id}_addons');
        expectClearOfBar(tester, '${id}_addons');
        expectNoOverlappingText(tester, '${id}_addons');
        await _shot(tester, '${id}_addons');
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('$id addon setup', (tester) async {
        await pump(
            tester,
            AddonSetupScreen(
              manifest: setupManifest(),
              baseManifestUrl: 'https://cfg.invalid/manifest.json',
            ));
        expectNoBrokenWords(tester, '${id}_setup');
        expectClearOfBar(tester, '${id}_setup');
        expectNoOverlappingText(tester, '${id}_setup');
        await _shot(tester, '${id}_setup');
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
