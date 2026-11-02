// Item 1/2/7 (4.4.0): the other screens per design, EN at 393 dp and DE at
// 360 dp. Nothing overflows, no body text sits under the page bar, and
// `--update-goldens` writes review shots to /workspace/screens/v441/audit.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/addons/ui/addons_screen.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/mobile/screens/discover_screen.dart';
import 'package:flixquest/screens/common/player_settings.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/ui/sources_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'harness.dart';
import '../pro441/word_breaks.dart';

Future<void> _shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/audit/$name.png'));
  final f = File('test/pro440/goldens/audit/$name.png');
  if (autoUpdateGoldenFiles && f.existsSync()) {
    Directory('/workspace/screens/v441/audit').createSync(recursive: true);
    f.copySync('/workspace/screens/v441/audit/$name.png');
  }
}

/// Body texts start below the page's app bar.
void _clearOfBar(WidgetTester tester) {
  final bars = find.byType(AppBar);
  if (bars.evaluate().isEmpty) return;
  final barEls = bars.evaluate().toSet();
  final bottom = tester.getRect(bars.first).bottom;
  for (final e in find.byType(Text).evaluate()) {
    var inBar = false;
    e.visitAncestorElements((a) {
      if (barEls.contains(a)) inBar = true;
      return !inBar;
    });
    if (inBar) continue;
    final r = tester.getRect(find.byElementPredicate((x) => x == e));
    if (r.isEmpty || r.bottom <= bottom) continue; // scrolled away
    expect(r.top, greaterThanOrEqualTo(bottom - 0.5),
        reason: '"${(e.widget as Text).data}" under the page bar');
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
    PlaybackPrefs.instance.resetForTest();
  });

  tearDown(() {
    DesignHost.apply(AppDesign.classic);
    AppLanguage.current = 'en';
  });

  final screens = <String, Widget Function()>{
    'addons': () => const AddonsScreen(),
    'discover': () => DiscoverScreen(countResults: (_) async => 1234),
    'playback': () => const PlayerSettings(),
    'torrent': () => const SourcesSettingsScreen.torrent(),
    'sources': () => const SourcesSettingsScreen(
        sections: <SourcesSection>{SourcesSection.sources}),
  };

  for (final lang in <String>['en', 'de']) {
    for (final design in AppDesign.presets) {
      for (final entry in screens.entries) {
        final id = '${design.id}_${lang}_${entry.key}';
        testWidgets(id, (tester) async {
          final width = lang == 'de' ? 360.0 : 393.0;
          tester.view.physicalSize = Size(width * 2, 800 * 2);
          tester.view.devicePixelRatio = 2;
          tester.view.padding = const FakeViewPadding(top: 48, bottom: 32);
          addTearDown(tester.view.reset);
          AppLanguage.current = lang;
          await addonStore.chooseDesign(
              DesignPresets.addonJson(design), DesignPresets.keys);
          await tester
              .pumpWidget(testApp(design, entry.value(), locale: Locale(lang)));
          await settle(tester);
          expect(tester.takeException(), isNull, reason: 'no overflow');
          _clearOfBar(tester);
          expectNoBrokenWords(tester, id);
          await _shot(tester, id);
          final list = find.byType(Scrollable);
          if (list.evaluate().isNotEmpty) {
            final pos = tester.state<ScrollableState>(list.first).position;
            for (var i = 0; i < 20 && pos.pixels < pos.maxScrollExtent; i++) {
              pos.jumpTo((pos.pixels + 500).clamp(0, pos.maxScrollExtent));
              await tester.pump(const Duration(milliseconds: 50));
              // Scrolled rows pass under the bar on purpose; only overflow.
              expect(tester.takeException(), isNull, reason: 'no overflow');
            }
          }
        });
      }
    }
  }
}
