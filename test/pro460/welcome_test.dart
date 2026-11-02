// 4.6.0 C6: the first-run welcome shows once, can be skipped, steps through
// language, look and the summary, and picking a look applies it.
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/mobile/screens/welcome_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';

Future<SharedPreferences> _prefs(Map<String, Object> v) async {
  SharedPreferences.setMockInitialValues(v);
  sharedPrefsSingleton = await SharedPreferences.getInstance();
  await EasyLocalization.ensureInitialized();
  await addonStore.load();
  for (final a in List<InstalledAddon>.of(addonStore.all)) {
    await addonStore.remove(a.key);
  }
  return sharedPrefsSingleton;
}

void main() {
  tearDown(() => DesignHost.apply(AppDesign.classic));

  testWidgets('seen before: straight to the app', (tester) async {
    final p = await _prefs(<String, Object>{welcomeSeenKey: true});
    await tester.pumpWidget(testApp(AppDesign.classic,
        FirstRunGate(prefs: Future.value(p), child: const Text('the app'))));
    await tester.pumpAndSettle();
    expect(find.text('the app'), findsOneWidget);
    expect(find.byType(WelcomeFlow), findsNothing);
  });

  testWidgets('first run: Skip opens the app and remembers it', (tester) async {
    final p = await _prefs(<String, Object>{});
    await tester.pumpWidget(testApp(AppDesign.classic,
        FirstRunGate(prefs: Future.value(p), child: const Text('the app'))));
    await tester.pumpAndSettle();
    expect(find.byType(WelcomeFlow), findsOneWidget);
    expect(find.text('the app'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('welcome-skip')));
    await tester.pumpAndSettle();
    expect(find.text('the app'), findsOneWidget);
    expect(p.getBool(welcomeSeenKey), isTrue);
  });

  testWidgets('steps: pick a look, then Start watching finishes',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final p = await _prefs(<String, Object>{});
    await tester.pumpWidget(testApp(AppDesign.classic,
        FirstRunGate(prefs: Future.value(p), child: const Text('the app'))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('welcome-lang-de')), findsOneWidget);
    expect(find.byKey(const ValueKey('welcome-back')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('welcome-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('design-netflix')));
    await tester.pumpAndSettle();
    expect(addonStore.design.id, 'netflix');
    await tester.tap(find.byKey(const ValueKey('welcome-next')));
    await tester.pumpAndSettle();
    expect(find.text('Start watching'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('welcome-next')));
    await tester.pumpAndSettle();
    expect(find.text('the app'), findsOneWidget);
    expect(p.getBool(welcomeSeenKey), isTrue);
  });

  testWidgets('D3: arrow keys step, system back goes a step back, Esc skips',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final p = await _prefs(<String, Object>{});
    await tester.pumpWidget(testApp(AppDesign.classic,
        FirstRunGate(prefs: Future.value(p), child: const Text('the app'))));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('welcome-back')), findsOneWidget);
    // Android back on step 2: step 1, not out of the app.
    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(handled, isTrue);
    expect(find.byType(WelcomeFlow), findsOneWidget);
    expect(find.byKey(const ValueKey('welcome-back')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('the app'), findsOneWidget);
    expect(p.getBool(welcomeSeenKey), isTrue);
  });
}
