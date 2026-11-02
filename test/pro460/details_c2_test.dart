// 4.6.0 C2: the details tab bars hug their label (Netflix red bar right on
// top of the word, others right under it) instead of floating at the
// header's edges.
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/catalog/details_play.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/mobile/screens/title_details_screen.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';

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

  for (final design in AppDesign.presets) {
    if (design.kind == DesignKind.classic || design.kind == DesignKind.apple) {
      continue;
    }
    testWidgets('${design.id}: tab bar sits right at its label',
        (tester) async {
      tester.view.physicalSize = const Size(393 * 2, 852 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await addonStore.chooseDesign(
          DesignPresets.addonJson(design), DesignPresets.keys);
      DesignHost.apply(design);
      await tester.pumpWidget(testApp(
          design,
          TitleDetailsScreen(
            item: fakeMovie(9),
            source: FakeDetails(),
            history: const WatchHistory(),
            showTitleLogos: false,
            now: () => DateTime(2026, 10, 17),
          )));
      await settle(tester);
      final tab = find.byKey(const ValueKey<String>('details-tab-moreLikeThis'));
      await tester.scrollUntilVisible(tab, 200,
          scrollable: find.byType(Scrollable).first);
      await settle(tester);
      final text = tester.getRect(
          find.descendant(of: tab, matching: find.byType(Text)).first);
      final bars = tester
          .widgetList<AnimatedContainer>(
              find.descendant(of: tab, matching: find.byType(AnimatedContainer)))
          .length;
      expect(bars, 1);
      final bar = tester.getRect(
          find.descendant(of: tab, matching: find.byType(AnimatedContainer)));
      final gap = design.kind == DesignKind.netflix
          ? text.top - bar.bottom
          : bar.top - text.bottom;
      expect(gap, inInclusiveRange(0, 14), reason: '$bar vs $text');
      expect(bar.width, closeTo(text.width, 1));
    });
  }
}
