// 4.5.1 item 1: frame-timing harness for scrolling, above all scrolling UP,
// on Home, the details page, the add-on browser and a catalog grid, in
// every design. Prints "SCROLL <design> <screen> <dir> ..." lines:
//   avg/p90/max  wall ms per pumped frame (build+layout+paint, debug JIT)
//   builds       elements built per frame
//   jumps        frames whose scroll offset moved by itself (a row above
//                the viewport changed height: the visible "stutter up")
//   jumpPx       sum of those corrections
//   ph           frames that showed a loading placeholder for a row that
//                had already loaded
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/addons/ui/addon_browser_screen.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/catalog/details_play.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/mobile/app/mobile_shell.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:flixquest/mobile/screens/title_details_screen.dart';
import 'package:flixquest/models/genres.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';

class _GenreFeed extends FakeFeed {
  @override
  Future<List<Genres>> genres(MediaKind kind) async => <Genres>[
        for (var i = 0; i < 6; i++)
          Genres(
              genreID: (kind == MediaKind.movie ? 10 : 20) + i,
              genreName: 'Genre $i'),
      ];

  @override
  Future<List<MediaItem>> genre(MediaKind kind, int genreId) async =>
      <MediaItem>[
        for (var i = 0; i < 12; i++)
          kind == MediaKind.movie
              ? fakeMovie(genreId * 100 + i)
              : fakeShow(genreId * 100 + i),
      ];
}

class _FakeStremio extends StremioClient {
  @override
  Future<List<StremioMeta>> catalog(String base, String type, String id,
          {Map<String, String> extra = const <String, String>{}}) async =>
      <StremioMeta>[
        for (var i = 0; i < 18; i++)
          StremioMeta(
            id: 'tt${id.hashCode.abs() % 1000}${(int.tryParse(extra['skip'] ?? '0') ?? 0) + i}',
            type: type,
            name: '${extra['genre'] ?? 'Title'} $id #${i + 1}',
            poster: 'https://x.invalid/$id/$i.jpg',
            releaseInfo: '${2000 + i}',
            imdbRating: '7.${i % 10}',
          ),
      ];
}

Map<String, Object?> _manifest() => <String, Object?>{
      'id': 'org.test.lists',
      'version': '1.0.0',
      'name': 'Test Lists',
      'description': 'Catalogs for the scroll harness',
      'resources': <String>['catalog'],
      'types': <String>['movie', 'series'],
      'catalogs': <Object>[
        for (var i = 0; i < 10; i++)
          <String, Object?>{
            'type': i.isEven ? 'movie' : 'series',
            'id': 'list$i',
            'name': 'List $i',
            'extra': <Object>[
              <String, Object?>{
                'name': 'genre',
                'options': <String>['Action', 'Comedy', 'Drama', 'Horror'],
              },
              <String, Object?>{'name': 'skip'},
            ],
          },
      ],
    };

class Stats {
  final ms = <double>[];
  var builds = 0, jumps = 0, placeholders = 0;
  var jumpPx = 0.0;
  String line() {
    final s = List<double>.of(ms)..sort();
    double p(double q) => s.isEmpty ? 0 : s[((s.length - 1) * q).round()];
    final avg = s.isEmpty ? 0 : s.reduce((a, b) => a + b) / s.length;
    return 'avg=${avg.toStringAsFixed(1)} p90=${p(.9).toStringAsFixed(1)} '
        'max=${p(1).toStringAsFixed(1)} '
        'builds=${(builds / (ms.isEmpty ? 1 : ms.length)).toStringAsFixed(0)} '
        'jumps=$jumps jumpPx=${jumpPx.toStringAsFixed(0)} ph=$placeholders';
  }
}

const _debug = false;

bool _placeholderShown() => find
    .byWidgetPredicate((w) {
      final n = w.runtimeType.toString();
      return n == 'SkeletonPulse' ||
          n == '_Placeholder' ||
          n.endsWith('Skeleton');
    }, skipOffstage: false)
    .evaluate()
    .isNotEmpty;

/// Scrolls [pos] to the bottom then back to the top in [step] dp frames.
Future<(Stats, Stats)> measure(WidgetTester tester, ScrollPosition pos,
    {double step = 70}) async {
  final down = Stats(), up = Stats();
  Future<void> frame(Stats s, double target) async {
    var built = 0;
    final old = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (_, __) => built++;
    pos.jumpTo(target.clamp(0, pos.maxScrollExtent));
    final want = pos.pixels;
    final sw = Stopwatch()..start();
    await tester.pump(const Duration(milliseconds: 16));
    sw.stop();
    debugOnRebuildDirtyWidget = old;
    s.ms.add(sw.elapsedMicroseconds / 1000);
    s.builds += built;
    final moved = (pos.pixels - want).abs();
    if (moved > 0.5) {
      s.jumps++;
      s.jumpPx += moved;
      if (const bool.fromEnvironment('SCROLL_DEBUG') || _debug) {
        // ignore: avoid_print
        print(
            '  jump at want=${want.toStringAsFixed(0)} -> ${pos.pixels.toStringAsFixed(0)} max=${pos.maxScrollExtent.toStringAsFixed(0)}');
      }
    }
    if (_placeholderShown()) s.placeholders++;
  }

  // Load everything once, so "up" only meets rows that have loaded.
  for (var i = 0; i < 200 && pos.pixels < pos.maxScrollExtent - 1; i++) {
    await frame(down, pos.pixels + step);
    await settle(tester);
  }
  await settle(tester);
  down.placeholders = 0; // first loads are expected going down
  for (var i = 0; i < 200 && pos.pixels > 0; i++) {
    await frame(up, pos.pixels - step);
  }
  return (down, up);
}

ScrollPosition _pos(WidgetTester tester, Finder of) {
  final s = find
      .descendant(of: of, matching: find.byType(Scrollable))
      .evaluate()
      .map((e) => (e as StatefulElement).state as ScrollableState)
      .where((s) => s.axisDirection == AxisDirection.down)
      .first;
  return s.position;
}

void _report(String design, String screen, (Stats, Stats) r) {
  // ignore: avoid_print
  print('SCROLL $design $screen down ${r.$1.line()}');
  // ignore: avoid_print
  print('SCROLL $design $screen UP   ${r.$2.line()}');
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
    addonStore.client = _FakeStremio();
    AddonCatalogRow.clearCache();
    await addonStore.installJson(_manifest(),
        url: 'https://x.invalid/manifest.json');
  });

  tearDown(() => DesignHost.apply(AppDesign.classic));

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(393 * 2.625, 852 * 2.625);
    tester.view.devicePixelRatio = 2.625;
    tester.view.padding = const FakeViewPadding(top: 63, bottom: 63);
    addTearDown(tester.view.reset);
  }

  for (final design in AppDesign.presets) {
    testWidgets('${design.id}: home', (tester) async {
      phone(tester);
      await addonStore.chooseDesign(
          DesignPresets.addonJson(design), DesignPresets.keys);
      await tester.pumpWidget(testApp(
        design,
        MobileShell(
          preferences: sharedPrefsSingleton,
          tabBuilders: <MobileTab, WidgetBuilder>{
            MobileTab.home: (_) => HomeScreen(
                  source: _GenreFeed(),
                  findTint: null,
                  showTitleLogos: false,
                  now: () => DateTime(2026, 10, 17),
                ),
          },
        ),
      ));
      await settle(tester);
      final r = await measure(tester, _pos(tester, find.byType(HomeScreen)));
      _report(design.id, 'home', r);
      expect(r.$2.jumps, 0, reason: 'scrolling up must not jump');
      expect(r.$2.placeholders, 0, reason: 'loaded rows must not reload');
      expect(tester.takeException(), isNull);
    });

    testWidgets('${design.id}: details', (tester) async {
      phone(tester);
      await addonStore.chooseDesign(
          DesignPresets.addonJson(design), DesignPresets.keys);
      await tester.pumpWidget(testApp(
        design,
        TitleDetailsScreen(
          item: fakeMovie(7),
          source: FakeDetails(),
          history: const WatchHistory(),
          showTitleLogos: false,
          now: () => DateTime(2026, 10, 17),
        ),
      ));
      await settle(tester);
      final r =
          await measure(tester, _pos(tester, find.byType(TitleDetailsScreen)));
      _report(design.id, 'details', r);
      expect(r.$2.jumps, 0, reason: 'scrolling up must not jump');
      expect(tester.takeException(), isNull);
    });

    testWidgets('${design.id}: addon browser', (tester) async {
      phone(tester);
      await addonStore.chooseDesign(
          DesignPresets.addonJson(design), DesignPresets.keys);
      await tester.pumpWidget(testApp(design, const AddonBrowserScreen()));
      await settle(tester);
      final r =
          await measure(tester, _pos(tester, find.byType(AddonBrowserScreen)));
      _report(design.id, 'browser', r);
      expect(r.$2.jumps, 0, reason: 'scrolling up must not jump');
      expect(r.$2.placeholders, 0, reason: 'loaded rows must not reload');
      expect(tester.takeException(), isNull);
    });

    testWidgets('${design.id}: catalog grid', (tester) async {
      phone(tester);
      await addonStore.chooseDesign(
          DesignPresets.addonJson(design), DesignPresets.keys);
      final ref = addonStore.catalogs().first;
      await tester.pumpWidget(testApp(design, AddonCatalogScreen(ref: ref)));
      await settle(tester);
      final r =
          await measure(tester, _pos(tester, find.byType(AddonCatalogScreen)));
      _report(design.id, 'grid', r);
      expect(r.$2.jumps, 0, reason: 'scrolling up must not jump');
      expect(tester.takeException(), isNull);
    });
  }
}
