import 'dart:async';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/desktop/experience/desktop_experience.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/mobile/screens/credits_screen.dart';
import 'package:flixquest/models/credits.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pro440/harness.dart';

Credits people() => Credits(
      cast: [
        for (var i = 0; i < 40; i++)
          Cast(
              id: i,
              order: i,
              name: 'Actor $i',
              roles: [Roles(character: 'A character', episodeCount: 12)])
      ],
      crew: [
        Crew(
            id: 90,
            name: 'Director 90',
            department: 'Directing',
            job: 'Director')
      ],
    );

void main() {
  setUpAll(loadTestFonts);
  setUp(() async {
    debugIsDesktopOverride = true;
    SharedPreferences.setMockInitialValues({
      DesktopExperience.setupKey: true,
      DesktopExperience.modeKey: 'pc',
    });
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    await DesktopExperience.instance.load();
  });
  tearDown(() {
    debugIsDesktopOverride = null;
    DesignHost.apply(AppDesign.classic);
  });
  for (final tv in [false, true]) {
    for (final design in AppDesign.presets) {
      testWidgets('${design.id} ${tv ? "TV" : "PC"} full cast and crew',
          (tester) async {
        await sharedPrefsSingleton.setString(
            DesktopExperience.modeKey, tv ? 'television' : 'pc');
        await DesktopExperience.instance.load();
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(testApp(design,
            CreditsScreen(title: 'A series', credits: Future.value(people())),
            windowsExperience: true));
        await settle(tester);
        expect(find.text('Actor 0').hitTestable(), findsOneWidget);
        final first = tester.getTopLeft(find.text('Actor 0'));
        final second = tester.getTopLeft(find.text('Actor 1'));
        expect(second.dy, first.dy, reason: 'Windows uses multiple columns');
        expect(second.dx, greaterThan(first.dx));
        await tester.scrollUntilVisible(find.text('Actor 39'), 400,
            scrollable: find.byType(Scrollable).last);
        await settle(tester);
        expect(find.text('Actor 39').hitTestable(), findsOneWidget);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 6000));
        await settle(tester);
        final crew =
            find.textContaining(RegExp(r'^crew$', caseSensitive: false));
        await tester.ensureVisible(crew);
        await settle(tester);
        await tester.tap(crew);
        await settle(tester);
        expect(find.text('Director 90').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets('failed credits request retries with a new future',
      (tester) async {
    final initial = Completer<Credits>();
    var retries = 0;
    await tester.pumpWidget(testApp(
        AppDesign.classic,
        CreditsScreen(
            credits: initial.future,
            reload: () async {
              retries++;
              return people();
            }),
        windowsExperience: true));
    await tester.pump();
    initial.completeError(StateError('temporary connection failure'));
    await settle(tester);
    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(retries, 1);
    expect(find.text('Actor 0').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
