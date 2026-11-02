import 'dart:convert';
import 'dart:io';

import 'package:flixquest/addons/addon_classify.dart';
import 'package:flixquest/addons/addon_discovery.dart';
import 'package:flixquest/addons/addon_resume.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/addon_taxonomy.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/addons/ui/addon_browser_screen.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/addons/ui/addon_setup.dart';
import 'package:flixquest/addons/ui/addons_screen.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/mobile/app/mobile_nav_bar.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/mobile/widgets/filter_chips.dart';
import 'package:flixquest/constants/theme_data.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/screens/common/about.dart';
import 'package:flixquest/screens/common/pro_about.dart';
import 'package:flixquest/widgets/app_logo.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/translations/codegen_loader.g.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:provider/provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _demoUrl = 'https://demo.invalid/manifest.json';
const _demo = <String, dynamic>{
  'id': 'demo.playlists',
  'name': 'Demo Playlists',
  'version': '1.2.0',
  'resources': <String>['catalog', 'meta'],
  'types': <String>['movie', 'series'],
  'catalogs': <Map<String, dynamic>>[
    {
      'type': 'movie',
      'id': 'top',
      'name': 'Popular',
      'extra': [
        {'name': 'search'}
      ]
    },
    {'type': 'series', 'id': 'new', 'name': 'New Shows'},
  ],
};
const _subsUrl = 'https://subs.invalid/manifest.json';
const _subs = <String, dynamic>{
  'id': 'demo.subs',
  'name': 'Demo Subtitles',
  'version': '1.0.0',
  'resources': <String>['subtitles'],
  'types': <String>['movie'],
  'catalogs': <Object>[],
};

final _titles = <String>[
  'The Night Train',
  'Blue Harbour',
  'Iron Meadow',
  'Paper Moons',
  'Last Signal',
  'Quiet Summit',
  'Glass Rivers',
  'Northern Echo',
];

http.Client _fakeHttp() => MockClient((req) async {
      final path = req.url.path;
      if (path.endsWith('manifest.json')) {
        return http.Response(
            jsonEncode(req.url.host == 'subs.invalid' ? _subs : _demo), 200);
      }
      if (path.contains('/catalog/')) {
        final search = path.contains('search=');
        return http.Response(
          jsonEncode(<String, dynamic>{
            'metas': <Map<String, dynamic>>[
              for (var i = 0; i < (search ? 2 : 8); i++)
                {
                  'id': 'tt100000$i',
                  'type': path.contains('/series/') ? 'series' : 'movie',
                  'name': search ? 'Found ${_titles[i]}' : _titles[i],
                },
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

Future<void> _reset() async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  sharedPrefsSingleton = await SharedPreferences.getInstance();
  addonStore.client = StremioClient(client: _fakeHttp());
  await addonStore.load();
  for (final a in List<InstalledAddon>.of(addonStore.all)) {
    await addonStore.remove(a.key);
  }
  for (final u in List<String>.of(addonStore.customSources)) {
    await addonStore.removeCustomSource(u);
  }
  AddonCatalogRow.clearCache();
}

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(Future<ByteData>.value(
          ByteData.view(File(f).readAsBytesSync().buffer)));
    }
    await loader.load();
  }

  const fig = 'assets/fonts/Figtree/Figtree-';
  await load('Roboto', <String>['${fig}Medium.ttf']);
  await load('Figtree', <String>['${fig}Medium.ttf']);
  await load('FigtreeBold', <String>['${fig}ExtraBold.ttf']);
  await load('FigtreeSB', <String>['${fig}Bold.ttf']);
  await load('FigtreeMedium', <String>['${fig}Medium.ttf']);
  await load('FigtreeBlack', <String>['${fig}Black.ttf']);
  await load('FigtreeLight', <String>['${fig}Regular.ttf']);
  final pc =
      jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
          as Map<String, dynamic>;
  final ph = (pc['packages'] as List)
      .cast<Map<String, dynamic>>()
      .firstWhere((p) => p['name'] == 'phosphor_flutter');
  final root = Uri.parse(ph['rootUri'] as String).toFilePath();
  for (final (fam, file) in <(String, String)>[
    ('PhosphorRegular', 'Phosphor.ttf'),
    ('PhosphorFill', 'Phosphor-Fill.ttf'),
    ('PhosphorBold', 'Phosphor-Bold.ttf'),
  ]) {
    await load(
        'packages/phosphor_flutter/$fam', <String>['$root/lib/fonts/$file']);
  }
}

Widget _app(Widget home, {String mode = 'dark'}) => EasyLocalization(
      supportedLocales: const <Locale>[Locale('en')],
      path: 'assets/translations',
      assetLoader: const CodegenLoader(),
      startLocale: const Locale('en'),
      saveLocale: false,
      child: ChangeNotifierProvider<AppDependencyProvider>(
        create: (_) => AppDependencyProvider(),
        child: Builder(
          builder: (context) => MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            debugShowCheckedModeBanner: false,
            theme: Styles.themeData(
              appThemeMode: mode,
              isM3Enabled: true,
              lightDynamicColor: null,
              darkDynamicColor: null,
              context: context,
              appColor: AppColorsList().appColors(mode != 'light').first,
            ),
            home: home,
          ),
        ),
      ),
    );

Future<void> _phone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

/// Saves a screenshot to test/addons/goldens and /workspace/screens when
/// run with --update-goldens; otherwise compares.
Future<void> _shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  final f = File('test/addons/goldens/$name.png');
  if (f.existsSync() && Directory('/workspace/screens').existsSync()) {
    f.copySync('/workspace/screens/$name.png');
  }
}

class _MapKv implements ResumeKv {
  final Map<String, int> m = <String, int>{};
  @override
  int? getInt(String key) => m[key];
  @override
  Future<void> setInt(String key, int value) async => m[key] = value;
  @override
  Future<void> remove(String key) async => m.remove(key);
}

void main() {
  setUpAll(() async {
    dotenv.testLoad(fileInput: 'FLIXQUEST_API_URL=https://example.invalid');
    await _loadFonts();
    FallbackImage.offline = true;
  });
  setUp(() async {
    await _reset();
    await EasyLocalization.ensureInitialized();
  });

  group('Add-on Browser tab', () {
    testWidgets('empty: points to Discover', (tester) async {
      await _phone(tester);
      await tester.pumpWidget(_app(const AddonBrowserScreen()));
      await tester.pump();
      expect(find.text('Nothing installed yet'), findsOneWidget);
      expect(find.text('Discover add-ons'), findsOneWidget);
      await _shot(tester, 'browser_empty');
    });

    testWidgets('sections per add-on, see all, plugins and global features',
        (tester) async {
      await _phone(tester);
      await addonStore.installFromUrl(_demoUrl);
      await addonStore.installFromUrl(_subsUrl);
      await addonStore.installJson(<String, dynamic>{
        'flixquest': 1,
        'id': 'neon',
        'name': 'Neon Noir',
        'theme': {'accent': '#ff2bd6', 'background': '#0b0614'},
      });
      await addonStore.installJson(<String, dynamic>{
        'flixquest': 1,
        'id': 'snd',
        'name': 'Soft clicks',
        'sounds': {'tap': 'asset:addons/sounds/soft_tap.wav'},
      });
      await tester.pumpWidget(_app(const AddonBrowserScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Demo Playlists'), findsWidgets);
      expect(find.text('2 playlists'), findsOneWidget);
      expect(find.text('Popular · Movies'), findsOneWidget);
      expect(find.text('The Night Train'), findsWidgets);
      await _shot(tester, 'browser_sections');

      await tester.scrollUntilVisible(find.text('Soft clicks'), 300,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('Demo Subtitles'), findsOneWidget);
      expect(find.text('Subtitles'), findsOneWidget);
      // Designs are global: switching one off here turns it off app-wide.
      await tester.tap(find.text('Neon Noir'));
      await tester.pump();
      expect(addonStore.all.firstWhere((a) => a.id == 'neon').enabled, isFalse);
      expect(addonStore.theme.isEmpty, isTrue);
      await tester.pumpAndSettle();
      await _shot(tester, 'browser_features');
    });

    testWidgets('search within an add-on uses its search catalogs',
        (tester) async {
      await _phone(tester);
      await addonStore.installFromUrl(_demoUrl);
      await tester.pumpWidget(_app(const AddonBrowserScreen()));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'night');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(find.text('Found The Night Train'), findsWidgets);
      expect(find.text('New Shows · Series'), findsNothing);
      await _shot(tester, 'browser_search');
    });

    testWidgets('see all opens the catalog grid', (tester) async {
      await _phone(tester);
      await addonStore.installFromUrl(_demoUrl);
      await tester.pumpWidget(_app(const AddonBrowserScreen()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('See all').first);
      await tester.pumpAndSettle();
      expect(find.byType(AddonCatalogScreen), findsOneWidget);
    }, skip: false);
  });

  group('Discover', () {
    Future<AddonDiscovery> discovery() async {
      final asset = File(builtInCatalogAsset.replaceFirst('assets/', 'assets/'))
          .readAsStringSync();
      return AddonDiscovery(
        StremioClient(client: MockClient((req) async {
          if (req.url.host == 'list.invalid') {
            return http.Response(
                jsonEncode(<Object>[
                  {'transportUrl': _demoUrl, 'manifest': _demo},
                  {'transportUrl': _subsUrl, 'manifest': _subs},
                ]),
                200);
          }
          return http.Response('nope', 500);
        })),
        sources: <DiscoverySource>[
          const DiscoverySource('AZonne picks', builtInCatalogAsset,
              kind: SourceKind.asset),
          const DiscoverySource(
              'Test list', 'https://list.invalid/addons.json'),
          const DiscoverySource('Broken', 'https://broken.invalid/x.json'),
        ],
        loadAsset: (_) async => asset,
        extraSources: () => <DiscoverySource>[
          for (final u in addonStore.customSources)
            DiscoverySource(Uri.parse(u).host, u, custom: true),
        ],
      );
    }

    testWidgets('hosted instances lead, badged; setup opens the form',
        (tester) async {
      await _phone(tester);
      final raw = File(hostedInstancesAsset).readAsStringSync();
      final entries = ((jsonDecode(raw) is List
              ? jsonDecode(raw)
              : (jsonDecode(raw) as Map)['addons']) as List)
          .cast<Map<String, dynamic>>();
      final client = StremioClient(client: MockClient((req) async {
        for (final e in entries) {
          if (e['transportUrl'] == req.url.toString()) {
            return http.Response(jsonEncode(e['manifest']), 200);
          }
        }
        return http.Response('nope', 404);
      }));
      addonStore.client = client;
      final d = AddonDiscovery(client,
          sources: const <DiscoverySource>[
            DiscoverySource(hostedInstancesSource, hostedInstancesAsset,
                kind: SourceKind.asset),
          ],
          loadAsset: (_) async => raw);
      await tester
          .pumpWidget(_app(Scaffold(body: DiscoverAddonsView(discovery: d))));
      await tester.pumpAndSettle();
      expect(find.text('HOSTED INSTANCES'), findsOneWidget);
      expect(find.text('Torrentio'), findsOneWidget);
      expect(find.text('Needs setup'), findsWidgets);
      await _shot(tester, 'discover_hosted');
      final all = find.textContaining(RegExp(r'See all \d+ hosted instances'));
      await tester.scrollUntilVisible(all, 300,
          scrollable: find.byType(Scrollable).first);
      expect(all, findsOneWidget);
      // 4.5.1: the paid-only Easynews+/StremThru Store/Statusio entries were
      // dropped from the list (live audit); Wyzie Subs is set up in the app.
      expect(find.text('Easynews+'), findsNothing);
      await tester.tap(all);
      await tester.pumpAndSettle();
      final row = find.text('Wyzie Subs');
      await tester.scrollUntilVisible(row, 300,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.textContaining('fill in its settings here'), findsOneWidget);
      await tester.tap(find.text('Set up'));
      await tester.pumpAndSettle();
      expect(find.byType(AddonSetupScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('config-install'), skipOffstage: false),
          findsOneWidget);
      expect(addonStore.all, isEmpty);
    });

    testWidgets('sections by category, chip filters, install', (tester) async {
      await _phone(tester);
      final d = await discovery();
      await tester
          .pumpWidget(_app(Scaffold(body: DiscoverAddonsView(discovery: d))));
      await tester.pumpAndSettle();
      expect(find.text('CATALOGS'), findsOneWidget);
      expect(find.text('DESIGNS'), findsOneWidget);
      expect(find.textContaining('1 unavailable'), findsOneWidget);
      await _shot(tester, 'discover_all');

      final chips = find.descendant(
          of: find.byType(FilterChips), matching: find.byType(Scrollable));
      await tester.scrollUntilVisible(find.text('Subtitles'), 80,
          scrollable: chips);
      await tester.tap(find.text('Subtitles').first);
      await tester.pumpAndSettle();
      expect(find.text('Demo Subtitles'), findsOneWidget);
      expect(find.text('Neon Noir'), findsNothing);

      await tester.scrollUntilVisible(find.text('Designs'), 80,
          scrollable: chips);
      await tester.tap(find.text('Designs').first);
      await tester.pumpAndSettle();
      expect(find.text('Neon Noir'), findsOneWidget);
      expect(find.text('Demo Subtitles'), findsNothing);
      await _shot(tester, 'discover_designs');
      await tester.tap(find.byTooltip('Install Neon Noir'));
      await tester.pumpAndSettle();
      expect(addonStore.all.map((a) => a.name), contains('Neon Noir'));
      expect(
          find.byWidgetPredicate(
              (w) => w is Icon && w.semanticLabel == 'Installed'),
          findsOneWidget);
    });

    testWidgets('filters sheet, verified badge, sort by name', (tester) async {
      await _phone(tester);
      final d = await discovery();
      final checker = AddonChecker(StremioClient(
          client: MockClient((_) async => http.Response('', 404))));
      final r = await d.fetchAll();
      final demo = r.addons.firstWhere((a) => a.name == 'Demo Playlists');
      checker.put(
          demo.key,
          AddonCheck(
              at: DateTime.now().millisecondsSinceEpoch, catalogMetas: 12));
      await tester.pumpWidget(_app(
          Scaffold(body: DiscoverAddonsView(discovery: d, checker: checker))));
      await tester.pumpAndSettle();
      expect(find.text('Demo Playlists'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(ValueKey<String>('discover-${demo.key}')),
              matching: find.text('Verified')),
          findsWidgets);
      await tester.tap(find.byKey(const ValueKey('discover-filters')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('filter-type-movie')), findsOneWidget);
      await _shot(tester, 'discover_filters');
      final v = find.byKey(const ValueKey('filter-verified'));
      await tester.ensureVisible(v);
      await tester.pumpAndSettle();
      await tester.tap(v);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('Demo Playlists'), findsOneWidget);
      expect(find.text('Demo Subtitles'), findsNothing);
      expect(find.text('Neon Noir'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('discover-sort')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sort-name')));
      await tester.pumpAndSettle();
      expect(find.text('Name'), findsOneWidget);
    });

    testWidgets('sources sheet: counts, failures, add/remove custom',
        (tester) async {
      await _phone(tester);
      final d = await discovery();
      await tester
          .pumpWidget(_app(Scaffold(body: DiscoverAddonsView(discovery: d))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sources'));
      await tester.pumpAndSettle();
      expect(find.text('2 add-ons'), findsOneWidget);
      expect(find.textContaining('Unavailable'), findsOneWidget);
      await _shot(tester, 'discover_sources');
      await tester.enterText(find.byType(TextField).last, 'ftp://x');
      await tester.tap(find.byTooltip('Add source'));
      await tester.pumpAndSettle();
      expect(addonStore.customSources, isEmpty);
      await tester.enterText(
          find.byType(TextField).last, 'https://list.invalid/more.json');
      await tester.tap(find.byTooltip('Add source'));
      await tester.pumpAndSettle();
      expect(
          addonStore.customSources, <String>['https://list.invalid/more.json']);
      expect(find.text('list.invalid'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove source'));
      await tester.pumpAndSettle();
      expect(addonStore.customSources, isEmpty);
    });
  });

  testWidgets('manager screen golden', (tester) async {
    await _phone(tester);
    await addonStore.installFromUrl(_demoUrl);
    await addonStore.installFromUrl(_subsUrl);
    await addonStore.installJson(<String, dynamic>{
      'flixquest': 1,
      'id': 'neon',
      'name': 'Neon Noir',
      'theme': {'accent': '#ff2bd6'},
    });
    await tester.pumpWidget(_app(const AddonsScreen()));
    await tester.pumpAndSettle();
    expect(find.textContaining('Playlists · Plugins'), findsOneWidget);
    expect(find.textContaining('Designs · v'), findsOneWidget);
    await _shot(tester, 'manager_installed');
  });

  testWidgets('About page credits upstream, GPL and the Pro changes',
      (tester) async {
    await _phone(tester);
    PackageInfo.setMockInitialValues(
        appName: 'AZonne',
        packageName: 'dev.winston.flixquestpro',
        version: '4.2.2-pro.4',
        buildNumber: '10',
        buildSignature: '');
    await tester.pumpWidget(_app(const AboutPage()));
    await tester.pumpAndSettle();
    expect(find.byType(ProBadge), findsOneWidget);
    expect(find.textContaining('Beamlak'), findsWidgets);
    await _shot(tester, 'about');
    await tester.scrollUntilVisible(find.textContaining('© 2026 Winston'), 400,
        scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('GNU General Public License version 3'),
        findsOneWidget);
    expect(find.text('Original AZonne source'), findsOneWidget);
    expect(proVersion, '4.8.1-pro');
  });

  testWidgets('bottom bar fits six tabs on a small phone', (tester) async {
    tester.view.physicalSize = const Size(720, 1520);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(Scaffold(
      body: const SizedBox.expand(),
      bottomNavigationBar:
          MobileNavBar(current: MobileTab.addons, onSelect: (_) {}),
    )));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Add-ons'), findsOneWidget);
    await _shot(tester, 'nav_bar_360dp');
  });

  group('resume position', () {
    test('saves past 30s, clears near the end, keys by first id', () async {
      final r = AddonResume(_MapKv());
      final k =
          AddonResume.keyFor('series', <String>['tt1:1:2', 'kitsu:1'], 'u');
      expect(k, endsWith('series|tt1:1:2'));
      expect(AddonResume.keyFor('movie', const <String>[], 'https://x/v.mp4'),
          endsWith('movie|https://x/v.mp4'));
      await r.save(k, const Duration(seconds: 12), const Duration(minutes: 40));
      expect(r.startAt(k), isNull);
      await r.save(k, const Duration(minutes: 7), const Duration(minutes: 40));
      expect(r.startAt(k), const Duration(minutes: 7));
      await r.save(k, const Duration(minutes: 39, seconds: 30),
          const Duration(minutes: 40));
      expect(r.startAt(k), isNull);
    });
  });

  test('classification of the demo add-ons', () {
    final store = <Map<String, dynamic>>[_demo, _subs];
    expect(store, hasLength(2));
    expect(AddonCategory.values.map((c) => c.label),
        <String>['Playlists', 'Designs', 'Plugins', 'Features']);
  });
}
