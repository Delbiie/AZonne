// 4.5.0 item 5: EN <-> DE switches repeatedly with the home tab (nav bar),
// Settings pushed on top, the language page and an open sheet. After each
// switch no text anywhere in the tree (offstage routes included) may still be
// in the previous language.
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/l10n/live_language.dart';
import 'package:flixquest/l10n/pro_strings.g.dart';
import 'package:flixquest/l10n/tx.dart';
import 'package:flixquest/mobile/widgets/page_kit.dart';
import 'package:flixquest/mobile/widgets/settings_kit.dart';
import 'package:flixquest/mobile/app/mobile_shell.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/screens/common/language_choose.dart';
import 'package:flixquest/screens/common/settings.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/translations/codegen_loader.g.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../pro440/harness.dart';

Iterable<MapEntry<String, String>> _flat(Map<String, dynamic> m,
    [String p = '']) sync* {
  for (final e in m.entries) {
    final v = e.value;
    if (v is Map<String, dynamic>) {
      yield* _flat(v, '$p${e.key}.');
    } else if (v is String) {
      yield MapEntry('$p${e.key}', v);
    }
  }
}

String _norm(String s) => s.trim().toLowerCase();

/// Texts that exist only in [lang] (and differ in the other language).
Set<String> _onlyIn(String lang) {
  final en = Map.fromEntries(_flat(CodegenLoader.mapLocales['en']!));
  final de = Map.fromEntries(_flat(CodegenLoader.mapLocales['de']!));
  final a = <String>{}, b = <String>{}, same = <String>{};
  void add(String e, String d) {
    if (e.contains('{') || d.contains('{') || e.length < 4) return;
    // A word both languages use ("Standard") is never stale.
    if (_norm(e) == _norm(d)) {
      same.add(_norm(e));
      return;
    }
    a.add(_norm(e));
    b.add(_norm(d));
  }

  for (final k in en.keys) {
    if (de[k] != null) add(en[k]!, de[k]!);
  }
  proStrings['de']!.forEach(add);
  // Language names on the picker are endonyms on purpose.
  const endonyms = <String>{'deutsch', 'english', 'español', 'العربية'};
  return (lang == 'en' ? a.difference(b) : b.difference(a))
      .difference(endonyms)
      .difference(same);
}

List<String> _texts(WidgetTester tester) => <String>[
      for (final e in find.byType(RichText, skipOffstage: false).evaluate())
        (e.widget as RichText).text.toPlainText(),
    ];

void _expectNoStale(WidgetTester tester, String now, String round) {
  final stale = _onlyIn(now == 'de' ? 'en' : 'de');
  final bad = <String>{
    for (final t in _texts(tester))
      for (final line in t.split('\n'))
        if (stale.contains(_norm(line))) line,
  };
  expect(bad, isEmpty, reason: '$round: still ${now == 'de' ? 'EN' : 'DE'}');
  expect(AppLanguage.current, now);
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
  });

  tearDown(() {
    DesignHost.apply(AppDesign.classic);
    AppLanguage.current = 'en';
  });

  test('compiled translations match the JSON files', () {
    for (final lang in <String>['en', 'de']) {
      final json =
          jsonDecode(File('assets/translations/$lang.json').readAsStringSync())
              as Map<String, dynamic>;
      expect(Map.fromEntries(_flat(CodegenLoader.mapLocales[lang]!)),
          Map.fromEntries(_flat(json)),
          reason: '$lang: run easy_localization:generate');
    }
  });

  for (final design in AppDesign.presets) {
    testWidgets('${design.id}: EN<->DE x6 leaves no stale text',
        (tester) async {
      tester.view.physicalSize = const Size(393 * 2, 800 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      AppLanguage.current = 'en';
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
          )));
      await settle(tester);
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.push(MaterialPageRoute<void>(builder: (_) => const Settings()));
      await settle(tester);
      nav.push(
          MaterialPageRoute<void>(builder: (_) => const AppLanguageChoose()));
      await settle(tester);
      _expectNoStale(tester, 'en', 'start');

      SettingsProvider settings() => Provider.of<SettingsProvider>(
          tester.element(find.byType(AppLanguageChoose)),
          listen: false);

      var lang = 'en';
      for (var round = 1; round <= 6; round++) {
        lang = lang == 'en' ? 'de' : 'en';
        if (round.isOdd) {
          // Through the real row on the language page.
          final name = lang == 'de' ? 'Deutsch' : 'English';
          await tester.tap(find.text(name).first);
        } else {
          // With a sheet open on Settings: switch from code.
          nav.pop();
          await settle(tester);
          unawaited(showAppSheet<void>(tester.element(find.byType(Settings)),
              builder: (_) => Column(mainAxisSize: MainAxisSize.min, children: [
                    SheetTitle(tr('occasional_theme')),
                    Text(tr('automatic_theme_description')),
                    Text(tx('Selected')),
                  ])));
          await settle(tester);
          var finished = false;
          unawaited(switchAppLanguage(tester.element(find.byType(Settings)),
                  settings0(tester), lang)
              .then((_) => finished = true));
          await settle(tester);
          expect(finished, isTrue);
          _expectNoStale(tester, lang, 'round $round with sheet');
          Navigator.of(tester.element(find.byType(SheetTitle))).pop();
          await settle(tester);
          nav.push(MaterialPageRoute<void>(
              builder: (_) => const AppLanguageChoose()));
        }
        await settle(tester);
        _expectNoStale(tester, lang, 'round $round');
        expect(settings().appLanguage, lang);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  slowLoaderTests();

  testWidgets('quick taps: the last choice wins', (tester) async {
    AppLanguage.current = 'en';
    await tester.pumpWidget(testApp(AppDesign.classic, const Settings()));
    await settle(tester);
    final ctx = tester.element(find.byType(Settings));
    final s = settings0(tester);
    final a = switchAppLanguage(ctx, s, 'de');
    final b = switchAppLanguage(ctx, s, 'en');
    final c = switchAppLanguage(ctx, s, 'de');
    var finished = false;
    unawaited(
        Future.wait(<Future<void>>[a, b, c]).then((_) => finished = true));
    for (var i = 0; i < 50 && !finished; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(finished, isTrue);
    await settle(tester);
    expect(s.appLanguage, 'de');
    expect(EasyLocalization.of(ctx)!.locale, const Locale('de'));
    _expectNoStale(tester, 'de', 'quick taps');
    await tester.pumpWidget(const SizedBox());
  });
}

SettingsProvider settings0(WidgetTester tester) =>
    Provider.of<SettingsProvider>(tester.element(find.byType(Settings).first),
        listen: false);

/// Loads like the asset loader on a phone: asynchronously, German slower.
class _SlowLoader extends AssetLoader {
  const _SlowLoader();
  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async {
    await Future<void>.delayed(
        Duration(milliseconds: locale.languageCode == 'de' ? 400 : 60));
    return CodegenLoader.mapLocales[locale.languageCode];
  }
}

class _Probe extends StatelessWidget {
  const _Probe();
  @override
  Widget build(BuildContext context) {
    // Like the settings pages: rebuilt when a setting changes.
    context.watch<SettingsProvider>();
    return Column(children: <Widget>[
      Text(tr('app_language'), key: const ValueKey<String>('tr')),
      Text(tx('Selected'), key: const ValueKey<String>('tx')),
    ]);
  }
}

Widget _slowApp() => EasyLocalization(
      supportedLocales: const <Locale>[Locale('en'), Locale('de')],
      path: 'assets/translations',
      assetLoader: const _SlowLoader(),
      startLocale: const Locale('en'),
      saveLocale: false,
      child: ChangeNotifierProvider(
        create: (_) => SettingsProvider(),
        child: Builder(
            builder: (context) => MaterialApp(
                  locale: context.locale,
                  supportedLocales: context.supportedLocales,
                  localizationsDelegates: context.localizationDelegates,
                  home: const _Probe(),
                )),
      ),
    );

String _shown(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey<String>(key))).data!;

void slowLoaderTests() {
  testWidgets('slow load: tr() and tx() never show different languages',
      (tester) async {
    AppLanguage.current = 'en';
    await tester.pumpWidget(_slowApp());
    await tester.pump(const Duration(seconds: 1));
    final ctx = tester.element(find.byType(_Probe));
    final s = Provider.of<SettingsProvider>(ctx, listen: false);
    var finished = false;
    unawaited(switchAppLanguage(ctx, s, 'de').then((_) => finished = true));
    for (var i = 0; i < 40 && !finished; i++) {
      await tester.pump(const Duration(milliseconds: 25));
      final a = _shown(tester, 'tr'), b = _shown(tester, 'tx');
      final de = (a == 'App-Sprache', b == 'Ausgewählt');
      expect(de.$1, de.$2, reason: 'mixed frame: "$a" / "$b"');
    }
    expect(finished, isTrue);
    await tester.pump();
    expect(_shown(tester, 'tr'), 'App-Sprache');
    expect(_shown(tester, 'tx'), 'Ausgewählt');
  });

  testWidgets('slow load: DE then EN quickly ends in English', (tester) async {
    AppLanguage.current = 'en';
    await tester.pumpWidget(_slowApp());
    await tester.pump(const Duration(seconds: 1));
    final ctx = tester.element(find.byType(_Probe));
    final s = Provider.of<SettingsProvider>(ctx, listen: false);
    final a = switchAppLanguage(ctx, s, 'de');
    await tester.pump(const Duration(milliseconds: 10));
    final b = switchAppLanguage(ctx, s, 'en');
    var finished = false;
    unawaited(Future.wait(<Future<void>>[a, b]).then((_) => finished = true));
    for (var i = 0; i < 60 && !finished; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(finished, isTrue);
    await tester.pump();
    expect(s.appLanguage, 'en');
    expect(tr('app_language'), 'App language');
    expect(_shown(tester, 'tr'), 'App language');
    expect(_shown(tester, 'tx'), 'Selected');
  });
}
