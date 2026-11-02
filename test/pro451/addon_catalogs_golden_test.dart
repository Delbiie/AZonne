import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/addons/ui/addon_browser_screen.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';

final _genresAsked = <String?>[];

class _FakeStremio extends StremioClient {
  @override
  Future<List<StremioMeta>> catalog(String base, String type, String id,
      {Map<String, String> extra = const <String, String>{}}) async {
    _genresAsked.add(extra['genre']);
    return <StremioMeta>[
      for (var i = 0; i < 18; i++)
        StremioMeta(
          id: 'tt${id.hashCode.abs() % 1000}${(int.tryParse(extra['skip'] ?? '0') ?? 0) + i}',
          type: type,
          name: '${extra['genre'] ?? 'Title'} $id #${i + 1}',
          poster: null,
          releaseInfo: '${2000 + i}',
          imdbRating: '7.${i % 10}',
        ),
    ];
  }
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

const _out = '/workspace/screens/v451';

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

  Future<void> shot(String name) async {
    await expectLater(find.byType(MaterialApp),
        matchesGoldenFile('goldens/addon_catalogs/$name.png'));
    final f = File('test/pro451/goldens/addon_catalogs/$name.png');
    if (autoUpdateGoldenFiles && f.existsSync()) {
      Directory(_out).createSync(recursive: true);
      f.copySync('$_out/addon_catalogs_$name.png');
    }
  }

  for (final design in <AppDesign>[AppDesign.classic, AppDesign.presets.last]) {
    testWidgets('${design.id}: add-on catalog with genre filter',
        (tester) async {
      phone(tester);
      await addonStore.chooseDesign(
          DesignPresets.addonJson(design), DesignPresets.keys);
      final ref = addonStore.catalogs().first;
      await tester.pumpWidget(testApp(design, AddonCatalogScreen(ref: ref)));
      await settle(tester);
      _genresAsked.clear();
      expect(find.text('Comedy'), findsWidgets, reason: 'genre chips shown');
      await tester.tap(find.text('Comedy').first);
      await settle(tester);
      expect(_genresAsked.last, 'Comedy',
          reason: 'the filter reloads the catalog with genre=Comedy');
      expect(tester.takeException(), isNull);
      await shot('${design.id}_genre_comedy');
    });

    testWidgets('${design.id}: add-on browser lists its own catalogs',
        (tester) async {
      phone(tester);
      await addonStore.chooseDesign(
          DesignPresets.addonJson(design), DesignPresets.keys);
      await tester.pumpWidget(testApp(design, const AddonBrowserScreen()));
      await settle(tester);
      expect(find.text('List 0 · Movies', skipOffstage: false), findsWidgets);
      expect(tester.takeException(), isNull);
      await shot('${design.id}_browser');
    });
  }
}
