// Item 3 (4.4.0): measured cost of Home per design. Prints one line per
// design ("PERF <design> ...") and guards the budgets so it can't regress.
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/mobile/app/mobile_shell.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'harness.dart';

int _count<T>() => find.byType(T).evaluate().length;

int _renderCount(bool Function(RenderObject r) test) {
  var n = 0;
  void visit(RenderObject r) {
    if (test(r)) n++;
    r.visitChildren(visit);
  }

  final root = WidgetsBinding.instance.rootElement?.renderObject;
  if (root != null) visit(root);
  return n;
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

  tearDown(() => DesignHost.apply(AppDesign.classic));

  for (final design in AppDesign.presets) {
    testWidgets('${design.id}: Home scroll cost', (tester) async {
      tester.view.physicalSize = const Size(393 * 2.625, 2200);
      tester.view.devicePixelRatio = 2.625;
      tester.view.padding = const FakeViewPadding(top: 63, bottom: 63);
      addTearDown(tester.view.reset);
      await addonStore.chooseDesign(
          DesignPresets.addonJson(design), DesignPresets.keys);
      await tester.pumpWidget(testApp(
        design,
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
      ));
      await settle(tester);

      final blurs = _renderCount((r) => r is RenderBackdropFilter);
      // Backdrop reads: grouped filters share one per group.
      final groups = <Object?>{};
      var reads = 0;
      _renderCount((r) {
        if (r is RenderBackdropFilter) {
          final key = r.backdropKey;
          if (key == null) {
            reads++;
          } else if (groups.add(key)) {
            reads++;
          }
        }
        return false;
      });
      final clips = _renderCount((r) => r is RenderClipRRect);
      final opacity = _renderCount((r) => r is RenderOpacity);
      final shadows = _renderCount((r) =>
          r is RenderPhysicalModel ||
          (r is RenderDecoratedBox &&
              r.decoration is BoxDecoration &&
              ((r.decoration as BoxDecoration).boxShadow?.isNotEmpty ??
                  false)));
      final shrink = find
          .byWidgetPredicate((w) =>
              (w is ListView && w.shrinkWrap) ||
              (w is GridView && w.shrinkWrap))
          .evaluate()
          .length;

      // Rebuilt elements while Home scrolls 1500 dp in 30 frames.
      var rebuilds = 0, builds = 0;
      final old = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (e, builtOnce) {
        builds++;
        if (builtOnce) rebuilds++;
      };
      final scrollable = find
          .descendant(
              of: find.byType(HomeScreen), matching: find.byType(Scrollable))
          .first;
      final pos = tester.state<ScrollableState>(scrollable).position;
      final sw = Stopwatch()..start();
      for (var i = 1; i <= 30; i++) {
        pos.jumpTo((i * 50.0).clamp(0, pos.maxScrollExtent));
        await tester.pump(const Duration(milliseconds: 16));
      }
      sw.stop();
      debugOnRebuildDirtyWidget = old;
      final perFrame = rebuilds / 30;
      // ignore: avoid_print
      print('PERF ${design.id} blur=$blurs reads=$reads '
          'builds/frame=${(builds / 30).toStringAsFixed(1)} clipRRect=$clips '
          'opacity=$opacity shadows=$shadows shrinkWrap=$shrink '
          'rebuilds/frame=${perFrame.toStringAsFixed(1)} '
          'scroll30=${sw.elapsedMilliseconds}ms '
          'boundaries=${_count<RepaintBoundary>()}');
      expect(tester.takeException(), isNull);
      // Budgets: only Apple's floating glass bar may blur.
      expect(reads, design.kind == DesignKind.apple ? lessThanOrEqualTo(1) : 0);
      expect(shrink, 0);
      expect(perFrame, lessThan(kDebugMode ? 400 : 400));
    });
  }
}
