// 4.7.7: the PC window resized live through every size and state (snapped
// quarter/half, 800x500 minimum, laptop, 1080p, ultrawide, 4K at 100-200 %
// scaling, windowed with the title bar and borderless full screen). Every
// main screen, every design, EN + DE, in ONE widget tree per run, so state
// kept across a resize (cached sizes, column counts, scroll offsets) is
// exercised the way a user dragging the window edge does.
//
// Default: every screen in the classic + netflix designs, EN + DE.
// FQ_SWEEP_ALL=1: all five designs. FQ_SWEEP_SHOTS=<dir>: a PNG per step.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/desktop/desktop_window.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/mobile/app/mobile_shell.dart';
import 'package:flixquest/mobile/widgets/media_art.dart';
import 'package:flixquest/services/app_session_state_store.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';
import '../pro460/audit_harness.dart';
import '../pro460/audit_test.dart' show auditScreens, auditTabs;
import 'sweep_sizes.dart';

final bool _all = Platform.environment['FQ_SWEEP_ALL'] == '1';
final String? _shots = Platform.environment['FQ_SWEEP_SHOTS'];
final String? _only = Platform.environment['FQ_SWEEP_ONLY'];

void main() {
  setUpAll(() async {
    dotenv.testLoad(
        fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
    await loadTestFonts();
    FallbackImage.offline = true;
    MediaArt.offline = true;
  });

  tearDown(() {
    DesignHost.apply(AppDesign.classic);
    AppLanguage.current = 'en';
    debugIsDesktopOverride = null;
    DesktopWindow.instance.fullScreen.value = false;
    DesktopWindow.instance.debugReady = false;
  });

  final designs = _all
      ? AppDesign.presets
      : AppDesign.presets
          .where((d) => d.id == 'classic' || d.id == 'netflix')
          .toList();
  for (final lang in <String>['en', 'de']) {
    for (final design in designs) {
      for (final entry in auditScreens.entries) {
        final id = 'sweep_${entry.key}_${design.id}_$lang';
        if (_only != null && !RegExp(_only!).hasMatch(id)) continue;
        testWidgets(id, (tester) async {
          final (tab, page) = entry.value;
          SharedPreferences.setMockInitialValues(<String, Object>{
            if (tab != null)
              AppSessionStateStore.handheldDestinationKey: tab.id,
          });
          sharedPrefsSingleton = await SharedPreferences.getInstance();
          await EasyLocalization.ensureInitialized();
          await addonStore.load();
          for (final a in List<InstalledAddon>.of(addonStore.all)) {
            await addonStore.remove(a.key);
          }
          addonStore.client = FakeStremio();
          AddonCatalogRow.clearCache();
          await addonStore.installJson(auditManifest(),
              url: 'https://x.invalid/manifest.json');
          debugIsDesktopOverride = true;
          final win = DesktopWindow.instance;
          win.debugReady = true;
          AppLanguage.current = lang;
          await addonStore.chooseDesign(
              DesignPresets.addonJson(design), DesignPresets.keys);
          sweepSizes.first.apply(tester);
          addTearDown(tester.view.reset);
          final body = tab != null
              ? MobileShell(
                  preferences: sharedPrefsSingleton, tabBuilders: auditTabs())
              : page!();
          await tester.pumpWidget(auditApp(design, body, locale: Locale(lang)));
          await settle(tester);
          final errors = <String>[];
          final details = <String>[];
          final prior = FlutterError.onError;
          FlutterError.onError = (d) {
            if (details.length < 3) details.add(d.toString());
            prior?.call(d);
          };
          addTearDown(() => FlutterError.onError = prior);
          void check(String step) {
            final e = tester.takeException();
            if (e != null) errors.add('$step: $e');
          }

          check('start');
          for (final s in sweepSizes) {
            s.apply(tester);
            win.fullScreen.value = s.fullScreen;
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 16));
            check('${s.id} (first frame)');
            await settle(tester);
            check(s.id);
            if (_shots != null) {
              await expectLater(find.byType(MaterialApp),
                  matchesGoldenFile(Uri.file('$_shots/${id}_${s.id}.png')));
            }
            final size = tester.view.physicalSize / tester.view.devicePixelRatio;
            final app = tester.getSize(find.byType(MaterialApp));
            expect(app, size, reason: '$id ${s.id}: app fills the window');
          }
          expect(errors, isEmpty,
              reason: '${errors.join('\n')}\n${details.join('\n')}');
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 1));
        });
      }
    }
  }
}
