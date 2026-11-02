import 'dart:convert';

import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/addons/ui/addon_streams.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/desktop/experience/adaptive_sheet.dart';
import 'package:flixquest/desktop/experience/desktop_experience.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/sources/ui/source_badges.dart';
import 'package:flixquest/sources/ui/source_chooser.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pro430/source_list_test.dart' show sample, caps;
import 'pro440/harness.dart';

Widget desktopTestApp(AppDesign design, Widget home) =>
    testApp(design, home, windowsExperience: true);

void main() {
  setUpAll(() async {
    dotenv.testLoad(
        fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
    await loadTestFonts();
  });
  tearDown(() {
    debugIsDesktopOverride = null;
    DesignHost.apply(AppDesign.classic);
  });

  Future<void> mode(bool tv) async {
    debugIsDesktopOverride = true;
    SharedPreferences.setMockInitialValues({
      DesktopExperience.setupKey: true,
      DesktopExperience.modeKey: tv ? 'television' : 'pc',
    });
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    await DesktopExperience.instance.load();
  }

  for (final tv in [false, true]) {
    for (final design in AppDesign.presets) {
      testWidgets(
          '${design.id} ${tv ? "TV" : "PC"}: filter and choose in centered dialog',
          (tester) async {
        await mode(tv);
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SourceChoice? chosen;
        await tester.pumpWidget(desktopTestApp(
            design,
            DesktopExperienceScope(
              child: Scaffold(
                  body: Builder(
                      builder: (context) => TextButton(
                            child: const Text('Open sources'),
                            onPressed: () => showAdaptiveSheet<void>(
                                context: context,
                                builder: (dialogContext) => SourceChooser(
                                      title: 'A film with several sources',
                                      initial: GatherSnapshot(
                                          sample(), const [],
                                          complete: true),
                                      prefs: caps,
                                      autoPlay: false,
                                      onChoice: (value) {
                                        chosen = value;
                                        Navigator.of(dialogContext).pop();
                                      },
                                    )),
                          ))),
            )));
        await settle(tester);
        await tester.tap(find.text('Open sources'));
        await settle(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Schließen').hitTestable(), findsOneWidget);
        final filter = find.byKey(const ValueKey('src-type-torrent'));
        expect(filter.hitTestable(), findsOneWidget);
        await tester.tap(filter);
        await settle(tester);
        expect(find.byType(SourceTile), findsNWidgets(3));
        final first = find.byType(SourceTile).first;
        await tester.ensureVisible(first);
        await settle(tester);
        await tester.tap(first);
        await settle(tester);
        expect(chosen?.chosen?.candidate.isTorrent, isTrue);
        expect(find.text('Open sources').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
        '${tv ? "TV" : "PC"}: add-on failure hides configured URL and retry restores results',
        (tester) async {
      await mode(tv);
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var streamCalls = 0;
      final oldClient = addonStore.client;
      addonStore.client = StremioClient(client: MockClient((request) async {
        if (request.url.path.endsWith('manifest.json')) {
          return http.Response(
              jsonEncode({
                'id': 'qa.sources',
                'name': 'QA sources',
                'version': '1.0.0',
                'resources': ['stream'],
                'types': ['movie'],
                'catalogs': [],
              }),
              200);
        }
        if (++streamCalls == 1)
          return http.Response('private-server-error', 503);
        return http.Response(
            jsonEncode({
              'streams': [
                {
                  'name': 'QA 1080p',
                  'title': 'Restored source',
                  'url': 'https://cdn.invalid/test.mp4',
                }
              ]
            }),
            200);
      }));
      addTearDown(() => addonStore.client = oldClient);
      await addonStore.load();
      for (final addon in List<InstalledAddon>.of(addonStore.all)) {
        await addonStore.remove(addon.key);
      }
      await addonStore
          .installFromUrl('https://qa.invalid/private-token/manifest.json');
      await tester.pumpWidget(desktopTestApp(
          AppDesign.classic,
          DesktopExperienceScope(
            child: Scaffold(
                body: AddonStreamList(
                    type: 'movie', ids: const ['tt12345'], title: 'QA film')),
          )));
      await settle(tester);
      expect(find.text('This add-on did not answer.'), findsOneWidget);
      expect(find.textContaining('private-token'), findsNothing);
      expect(find.textContaining('private-server-error'), findsNothing);
      await tester.tap(find.text('Retry'));
      await settle(tester);
      expect(find.textContaining('Restored source'), findsOneWidget);
      expect(find.text('This add-on did not answer.'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
