// 4.4.1 item 1: the source chooser as each app's audio/quality sheet, for
// every design in English (393 dp) and German (360 dp). Any overflow fails.
// `--update-goldens` copies the shots to /workspace/screens/v441/chooser.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/design/design_sheets.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/ui/source_chooser.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';
import 'word_breaks.dart';
import '../sources/smart_play_ui_test.dart' show snap, sample, prefsNoCaps;

Future<void> _shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  final f = File('test/pro441/goldens/$name.png');
  if (autoUpdateGoldenFiles && f.existsSync()) {
    Directory('/workspace/screens/v441/chooser').createSync(recursive: true);
    f.copySync('/workspace/screens/v441/chooser/$name.png');
  }
}

class _Sheet extends StatelessWidget {
  const _Sheet(this.child);
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final look = SheetLook.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Align(
        alignment: Alignment.bottomCenter,
        child: Material(
          color: look.background,
          shape: look.shape,
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      ),
    );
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
      final id = '${design.id}_$lang';
      Future<void> pump(WidgetTester tester) async {
        final width = lang == 'de' ? 360.0 : 393.0;
        tester.view.physicalSize = Size(width * 2, 800 * 2);
        tester.view.devicePixelRatio = 2;
        tester.view.padding = const FakeViewPadding(top: 48, bottom: 32);
        addTearDown(tester.view.reset);
        AppLanguage.current = lang;
        await addonStore.chooseDesign(
            DesignPresets.addonJson(design), DesignPresets.keys);
        await tester.pumpWidget(testApp(
            design,
            _Sheet(SourceChooser(
              initial: snap(sample()),
              prefs: prefsNoCaps,
              title: 'Big Buck Bunny (2008)',
              onChoice: (_) {},
            )),
            locale: Locale(lang)));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: 'no overflow');
      }

      testWidgets('$id chooser countdown', (tester) async {
        await pump(tester);
        expect(find.byKey(const ValueKey<String>('play-now')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('choose-another')),
            findsOneWidget);
        final play =
            tester.getRect(find.byKey(const ValueKey<String>('play-now')));
        final other = tester
            .getRect(find.byKey(const ValueKey<String>('choose-another')));
        if (design.kind == DesignKind.apple) {
          expect(other.top, greaterThanOrEqualTo(play.bottom),
              reason: 'iOS stacks the buttons');
        } else {
          expect(other.left >= play.right || other.right <= play.left, isTrue,
              reason: 'side by side');
        }
        expectNoBrokenWords(tester, '${id}_countdown');
        expectNoOverlappingText(tester, '${id}_countdown');
        await _shot(tester, '${id}_countdown');
        await tester.pumpWidget(const SizedBox());
      });

      testWidgets('$id chooser list', (tester) async {
        await pump(tester);
        await tester.tap(find.byKey(const ValueKey<String>('choose-another')));
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull, reason: 'no overflow');
        if (design.kind != DesignKind.classic) {
          expect(
              find.byKey(const ValueKey<String>('cand-tick')), findsOneWidget);
        }
        final title = find.byKey(const ValueKey<String>('source-title'));
        expect(title, findsOneWidget);
        if (design.kind == DesignKind.disney) {
          final t = tester.widget<Text>(title);
          expect(t.data, t.data!.toUpperCase());
        }
        expectNoBrokenWords(tester, '${id}_list');
        expectNoOverlappingText(tester, '${id}_list');
        await _shot(tester, '${id}_list');
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
