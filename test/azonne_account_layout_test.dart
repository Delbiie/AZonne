import 'package:flixquest/desktop/desktop_window.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/desktop/experience/account_screen.dart';
import 'package:flixquest/desktop/experience/desktop_experience.dart';
import 'package:flixquest/desktop/experience/settings_hub.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pro481/window_state_test.dart' show FakeNative;

void main() {
  setUp(() async {
    debugIsDesktopOverride = true;
    DesktopWindow.instance.native = FakeNative();
    DesktopWindow.instance.debugReady = true;
  });
  tearDown(() {
    debugIsDesktopOverride = null;
    DesktopWindow.instance.debugReady = false;
    DesignHost.apply(AppDesign.classic);
  });

  for (final tv in [false, true]) {
    for (final design in AppDesign.presets) {
      for (final size in [const Size(800, 500), const Size(1440, 900)]) {
        testWidgets('${design.id} ${tv ? "TV" : "PC"} $size account dialog',
            (tester) async {
          SharedPreferences.setMockInitialValues({
            DesktopExperience.setupKey: true,
            DesktopExperience.modeKey: tv ? 'television' : 'pc',
          });
          await DesktopExperience.instance.load();
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(MaterialApp(
            theme: applyDesign(ThemeData.dark(useMaterial3: true), design),
            builder: (_, child) => DesktopExperienceHost(
                child: DesignHost(
                    design: design, playIntro: false, child: child!)),
            home: const AzonneAccountScreen(),
          ));
          await tester.pumpAndSettle();
          final signIn = find.text('Anmelden oder registrieren');
          await tester.ensureVisible(signIn);
          await tester.pumpAndSettle();
          await tester.tap(signIn);
          await tester.pumpAndSettle();
          expect(find.byType(AzonneLoginPanel), findsOneWidget);
          expect(find.text('Schließen').hitTestable(), findsOneWidget);
          final email = find.byType(TextFormField).first;
          await tester.ensureVisible(email);
          await tester.pumpAndSettle();
          await tester.enterText(email, 'not-an-email');
          final submit = find.widgetWithText(FilledButton, 'Anmelden');
          await tester.ensureVisible(submit);
          await tester.pumpAndSettle();
          await tester.tap(submit);
          await tester.pumpAndSettle();
          expect(find.text('Bitte gib eine gültige E-Mail-Adresse ein.'),
              findsOneWidget);
          final register = find.text('Noch kein Konto? Kostenlos registrieren');
          await tester.ensureVisible(register);
          await tester.pumpAndSettle();
          await tester.tap(register);
          await tester.pumpAndSettle();
          expect(find.text('Konto erstellen'), findsOneWidget);
          expect(find.text('Mit Google fortfahren'), findsOneWidget);
          // Persistent header remains reachable even when content is scrolled.
          await tester.tap(find.text('Zurück'));
          await tester.pumpAndSettle();
          expect(find.byType(AzonneLoginPanel), findsNothing);
          expect(find.byType(AzonneAccountScreen), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }
    }
  }

  testWidgets('settings back returns inside flyout before closing it',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      DesktopExperience.setupKey: true,
      DesktopExperience.modeKey: 'television',
    });
    await DesktopExperience.instance.load();
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => DesktopExperienceHost(child: child!),
      home: Builder(
          builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => openSettingsFlyout(
                      context,
                      Builder(
                          builder: (inner) => Scaffold(
                                  body: TextButton(
                                child: const Text('Deeper setting'),
                                onPressed: () => Navigator.of(inner).push(
                                    MaterialPageRoute<void>(
                                        builder: (_) => const Scaffold(
                                            body: Text('Nested page')))),
                              )))),
                  child: const Text('Open settings'),
                ),
              )),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deeper setting'));
    await tester.pumpAndSettle();
    expect(find.text('Nested page'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Deeper setting'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Open settings').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
