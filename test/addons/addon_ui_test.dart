import 'package:flixquest/addons/addon_discovery.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/flixquest_addon.dart';
import 'package:flixquest/addons/ui/addon_streams.dart';
import 'package:flixquest/addons/ui/addons_screen.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/mobile/widgets/settings_kit.dart';
import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:flixquest/catalog/home_feed_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const manifest = {
  'id': 'test.addon',
  'name': 'Test Add-on',
  'version': '1.0.0',
  'resources': ['catalog', 'stream', 'meta'],
  'types': ['movie', 'series'],
  'catalogs': [
    {'type': 'movie', 'id': 'top', 'name': 'Top'},
    {'type': 'series', 'id': 'top', 'name': 'Top'},
  ],
};

Future<void> resetStore() async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  sharedPrefsSingleton = await SharedPreferences.getInstance();
  await addonStore.load();
  for (final a in addonStore.all) {
    await addonStore.remove(a.key);
  }
}

void main() {
  setUp(resetStore);

  testWidgets('manager lists, toggles and deletes; persists to prefs',
      (tester) async {
    await addonStore.put(InstalledAddon(
        kind: AddonKind.stremio,
        json: Map<String, dynamic>.from(manifest),
        url: 'https://example.invalid/manifest.json'));
    await addonStore.installJson({
      'flixquest': 1,
      'id': 'theme.one',
      'name': 'Theme One',
      'theme': {'accent': '#ff0000'}
    });
    await tester.pumpWidget(const MaterialApp(home: AddonsScreen()));
    await tester.pump();
    expect(find.text('Test Add-on'), findsOneWidget);
    // In the list, and as the active design in the "Your look" panel.
    expect(find.text('Theme One'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('look-design')), findsOneWidget);
    expect(find.textContaining('Designs · v'), findsOneWidget);

    await tester.tap(find.byType(AppSwitch).first);
    await tester.pump();
    expect(addonStore.all.first.enabled, isFalse);
    expect(sharedPrefsSingleton.getString(AddonStore.storageKey),
        contains('"enabled":false'));

    await tester.tap(find.text('Theme One').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(addonStore.all.map((a) => a.id), ['test.addon']);
  });

  testWidgets('add sheet: bad JSON shows an error, good JSON installs',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AddonsScreen()));
    await tester.tap(find.byTooltip('Add by URL or JSON'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '{oops');
    await tester.tap(find.text('Install JSON'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Not valid JSON'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last,
        '{"flixquest":1,"id":"p","name":"Pasted","layout":{"hide":["ads"]}}');
    await tester.tap(find.text('Install JSON'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(addonStore.all.map((a) => a.name), ['Pasted']);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Installed Pasted.'), findsOneWidget);
  });

  testWidgets('discover tab copes with no network', (tester) async {
    // The app's sources but the hosted list, whose logos would load.
    final discovery = AddonDiscovery(addonStore.client,
        sources: discoverySources
            .where((s) => s.url != hostedInstancesAsset)
            .toList(),
        // Uncached: an earlier test may have left a cached load pending in
        // its own fake-async zone, which would never complete here.
        loadAsset: (p) => rootBundle.loadString(p, cache: false));
    await tester
        .pumpWidget(MaterialApp(home: AddonsScreen(discovery: discovery)));
    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    // Test binding blocks HTTP: network sources fail, the built-in picks
    // still load from the app bundle, failures are counted, no crash.
    expect(find.textContaining('unavailable'), findsOneWidget);
    expect(find.text('DESIGNS'), findsOneWidget);
    // The layout presets lead the Designs section.
    expect(find.text('Netflix-style'), findsWidgets);
  });

  testWidgets('installed design activates directly from discovery preview',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await addonStore.installJson(DesignPresets.addonJson(AppDesign.prime));
    await addonStore.installJson(DesignPresets.addonJson(AppDesign.netflix));
    final discovery = AddonDiscovery(addonStore.client,
        sources: const [
          DiscoverySource('AZonne picks', builtInCatalogAsset,
              kind: SourceKind.asset)
        ],
        loadAsset: (p) => rootBundle.loadString(p, cache: false));
    await tester.pumpWidget(MaterialApp(
        home: AddonsScreen(initialDiscover: true, discovery: discovery)));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.tap(find.text('Prime Video-style').first);
    await tester.pumpAndSettle();
    expect(find.text('Use this design'), findsOneWidget);
    await tester.tap(find.text('Use this design'));
    await tester.pumpAndSettle();
    expect(addonStore.activeFor(LookSlot.design)?.key,
        DesignPresets.keyOf(AppDesign.prime));
    expect(
        addonStore.all.where((a) => a.lookSlot == LookSlot.design && a.enabled),
        hasLength(1));
  });

  testWidgets('stream picker shows failures per add-on instead of crashing',
      (tester) async {
    await addonStore.put(InstalledAddon(
        kind: AddonKind.stremio,
        json: Map<String, dynamic>.from(manifest),
        url: 'https://example.invalid/manifest.json'));
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: AddonStreamList(type: 'movie', ids: ['tt1'], title: 'X'),
      ),
    ));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('TEST ADD-ON'), findsOneWidget);
    expect(find.text('This add-on did not answer.'), findsOneWidget);
  });

  testWidgets('home rows follow layout add-ons and include catalog rows',
      (tester) async {
    await addonStore.put(InstalledAddon(
        kind: AddonKind.stremio,
        json: Map<String, dynamic>.from(manifest),
        url: 'https://example.invalid/manifest.json'));
    await addonStore.installJson({
      'flixquest': 1,
      'id': 'layout',
      'layout': {
        'home': ['my_list', 'addon:test.addon', '*'],
        'hide': ['top_10', 'ads']
      }
    });
    late List<Widget> rows;
    final entries = <(String, Widget)>[
      (HomeRowIds.hero, const Text('hero')),
      (HomeRowIds.topTen, const Text('top10')),
      (HomeRowIds.trending, const Text('trending')),
      (HomeRowIds.addonRows, const SizedBox.shrink()),
      (HomeRowIds.myList, const Text('mylist')),
    ];
    await tester.pumpWidget(ChangeNotifierProvider<AddonStore>.value(
      value: addonStore,
      child: MaterialApp(
        home: Builder(builder: (context) {
          rows = arrangeHomeRows(context, entries, HomeFilter.movies);
          return const SizedBox();
        }),
      ),
    ));
    String describe(Widget w) => w is Text
        ? w.data!
        : (w.key as ValueKey<String>?)?.value.split('|').last ??
            w.runtimeType.toString();
    expect(rows.map(describe), [
      'mylist',
      'addon:test.addon/movie/top',
      'hero',
      'trending',
    ]);
    // Without the layout add-on: default order, add-on row at addon_rows,
    // series filter picks the series catalog.
    await addonStore.remove('flixquest:layout');
    await tester.pumpWidget(ChangeNotifierProvider<AddonStore>.value(
      value: addonStore,
      child: MaterialApp(
        home: Builder(builder: (context) {
          rows = arrangeHomeRows(context, entries, HomeFilter.series);
          return const SizedBox();
        }),
      ),
    ));
    expect(rows.map(describe), [
      'hero',
      'top10',
      'trending',
      'addon:test.addon/series/top',
      'mylist',
    ]);
  });

  test('theme add-on is applied to ThemeData', () async {
    await addonStore.installJson({
      'flixquest': 1,
      'id': 't',
      'theme': {
        'accent': '#ff2e88',
        'background': '#07070b',
        'fontFamily': 'serif'
      }
    });
    final t = applyAddonTheme(ThemeData.dark(), addonStore.theme);
    expect(t.colorScheme.primary, const Color(0xffff2e88));
    final themedScheme = ColorScheme.fromSeed(
        seedColor: const Color(0xffff2e88), brightness: Brightness.dark);
    expect(t.colorScheme.primaryContainer, themedScheme.primaryContainer);
    expect(t.colorScheme.onPrimaryContainer, themedScheme.onPrimaryContainer);
    expect(t.scaffoldBackgroundColor, const Color(0xff07070b));
    expect(
        t.colorScheme.surfaceContainerHigh,
        Color.alphaBlend(
            Colors.white.withValues(alpha: .07), const Color(0xff07070b)));
    expect(
        t.colorScheme.surfaceContainerHighest,
        Color.alphaBlend(
            Colors.white.withValues(alpha: .11), const Color(0xff07070b)));
    expect(t.textTheme.bodyMedium!.fontFamily, 'serif');
    expect(applyAddonTheme(ThemeData.dark(), const AddonTheme()),
        isA<ThemeData>());
  });
}
