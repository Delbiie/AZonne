// 4.7.0 A1/A3: on a PC monitor the details page fills the width and its
// Back button sits in the top-left corner like every app bar's Back.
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

  for (final width in <double>[1920, 2560, 3440]) {
    for (final design in AppDesign.presets) {
      testWidgets('${design.id} @$width: back top-left, pane to the edge',
          (tester) async {
        tester.view.physicalSize = Size(width, 1440);
        tester.view.devicePixelRatio = 1;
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
        final back = tester.getCenter(find.byTooltip('Back').first);
        expect(back.dx, closeTo(28, 1));
        expect(back.dy, closeTo(28, 1));
        final pane = tester
            .getRect(find.byKey(const ValueKey<String>('details-wide-pane')));
        expect(pane.right, width);
        expect(pane.top, 0);
      });
    }
  }
}
