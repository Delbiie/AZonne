// 4.5.1 item 8: Play / Play all on playlist rows and the player's Up next
// queue. `--update-goldens` copies the shots to /workspace/screens/v451.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/catalog/play_queue.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/mobile/widgets/media_rows.dart';
import 'package:flixquest/screens/common/player/player_queue_ui.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';

Future<void> _shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  final f = File('test/pro451/goldens/$name.png');
  if (autoUpdateGoldenFiles && f.existsSync()) {
    Directory('/workspace/screens/v451').createSync(recursive: true);
    f.copySync('/workspace/screens/v451/$name.png');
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

  for (final design in AppDesign.presets) {
    final id = 'playlist_${design.id}';
    testWidgets(id, (tester) async {
      tester.view.physicalSize = const Size(390 * 2, 520 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await addonStore.chooseDesign(
          DesignPresets.addonJson(design), DesignPresets.keys);
      var playAll = 0;
      final played = <int>[];
      await tester.pumpWidget(testApp(
          design,
          Scaffold(
            body: SafeArea(
              child: ListView(children: <Widget>[
                PosterRow(
                  title: 'IMDb Top 250 (add-on list)',
                  items: List.generate(6, (i) => fakeMovie(100 + i)),
                  onPlayAll: () => playAll++,
                  onPlayItem: played.add,
                ),
              ]),
            ),
          )));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey<String>('play-all')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('card-play')), findsWidgets);
      await tester.tap(find.byKey(const ValueKey<String>('play-all')));
      await tester.tap(find.byKey(const ValueKey<String>('card-play')).at(1));
      expect(playAll, 1);
      expect(played, <int>[1]);
      await _shot(tester, id);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final lang in <String>['en', 'de']) {
    final id = 'up_next_queue_$lang';
    testWidgets(id, (tester) async {
      tester.view.physicalSize = const Size(844 * 2, 390 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      AppLanguage.current = lang;
      final queue = PlayQueue()
        ..start('IMDb Top 250', List.generate(5, (i) => fakeMovie(200 + i)));
      final playNow = <int>[];
      await tester.pumpWidget(testApp(
          AppDesign.netflix,
          Scaffold(
            backgroundColor: Colors.black,
            body: Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: 420,
                child: Material(
                  color: const Color(0xFF1C1C1E),
                  child: UpNextQueuePanel(
                      queue: queue, onPlayNow: playNow.add),
                ),
              ),
            ),
          ),
          locale: Locale(lang)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      expect(find.text(lang == 'de' ? 'Als Nächstes' : 'Up next'),
          findsOneWidget);
      await _shot(tester, id);
      // Removing an entry shortens the queue.
      await tester.tap(find.byTooltip(
              lang == 'de' ? 'Aus der Warteschlange entfernen' : 'Remove from queue')
          .first);
      await tester.pump();
      expect(queue.upNext.length, 3);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
