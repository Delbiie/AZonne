// 4.6.0 Phase A/E: renders every main screen for every design at phone,
// phone landscape, tablet and PC sizes in EN (all sizes) and DE (phone, PC).
// Only runs with FQ_AUDIT=<out dir>, e.g.
//   FQ_AUDIT=/workspace/screens/v460/before flutter test test/pro460/audit_test.dart --update-goldens
// Every shot also fails on overflow, so it doubles as a layout check.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_setup.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/addons/ui/addons_screen.dart';
import 'package:flixquest/catalog/catalog_controller.dart';
import 'package:flixquest/catalog/details_play.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/desktop/desktop_window.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flixquest/mobile/app/mobile_shell.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/mobile/screens/discover_screen.dart';
import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:flixquest/mobile/screens/my_flixquest_screen.dart';
import 'package:flixquest/mobile/screens/new_and_hot_screen.dart';
import 'package:flixquest/mobile/screens/search_screen.dart';
import 'package:flixquest/mobile/screens/title_details_screen.dart';
import 'package:flixquest/mobile/screens/welcome_screen.dart';
import 'package:flixquest/mobile/widgets/media_art.dart';
import 'package:flixquest/models/genres.dart';
import 'package:flixquest/screens/common/about.dart';
import 'package:flixquest/screens/common/settings.dart';
import 'package:flixquest/screens/common/downloads_screen.dart';
import 'package:flixquest/desktop/desktop_settings_screen.dart';
import 'package:flixquest/services/app_session_state_store.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';
import 'audit_extra.dart';
import 'audit_harness.dart';

final String? _out = Platform.environment['FQ_AUDIT'];
final String? _only = Platform.environment['FQ_AUDIT_ONLY'];
// FQ_AUDIT_FRAME=1: PC shots as a window (custom title bar) instead of
// full screen.
final bool _frame = Platform.environment['FQ_AUDIT_FRAME'] == '1';
// FQ_AUDIT_TEXTS=<file>: appends every rendered text (id<TAB>text) for the
// untranslated-string hunt.
final String? _texts = Platform.environment['FQ_AUDIT_TEXTS'];
// FQ_AUDIT_FOCUS=<file>: walks the screen with a controller's D-pad (down x40,
// then up x40) and appends id<TAB>distinct-down<TAB>back-at-top<TAB>labels,
// the gamepad focus-trap hunt.
final String? _focus = Platform.environment['FQ_AUDIT_FOCUS'];

String _focusLabel(FocusNode? n) {
  if (n == null) return '-';
  final ctx = n.context;
  if (ctx == null || !ctx.mounted) return n.debugLabel ?? 'node';
  String? text;
  void visit(Element e) {
    if (text != null) return;
    final w = e.widget;
    if (w is RichText) {
      final t = w.text.toPlainText().trim();
      if (t.isNotEmpty) text = t;
    }
    if (text == null) e.visitChildren(visit);
  }

  try {
    (ctx as Element).visitChildren(visit);
  } catch (_) {
    return n.debugLabel ?? 'node';
  }
  return (text ?? n.debugLabel ?? ctx.widget.runtimeType.toString())
      .replaceAll('\n', ' ');
}

void _offDebug(String id, FocusNode f, Rect screen) {
  final sc = <String>[];
  f.context!.visitAncestorElements((e) {
    if (e is StatefulElement && e.state is ScrollableState) {
      final p = (e.state as ScrollableState).position;
      sc.add(
          '${p.axis.name}:${p.pixels.round()}/${p.maxScrollExtent.round()} vp=${p.viewportDimension}');
    }
    final t = e.widget.runtimeType.toString();
    if (!t.startsWith('_') && sc.length < 4) sc.add(t);
    return sc.length < 60;
  });
  debugPrint(
      'FOCUSOFF $id ${_focusLabel(f)} ${f.rect} screen=$screen ${sc.join('>')}');
}

Future<void> _probeFocus(WidgetTester tester, String id) async {
  final pad = GamepadInput.instance;
  pad.setControllers(<String>['DualSense']);
  await tester.pump();
  final screen =
      Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
  Future<void> step(PadButton b) async {
    pad.press(b);
    pad.releaseAll();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 400));
  }

  // Traversable nodes in the focused scope that are on screen.
  List<FocusNode> candidates() {
    final scope = FocusManager.instance.primaryFocus?.nearestScope ??
        FocusManager.instance.rootScope;
    return <FocusNode>[
      for (final n in scope.traversalDescendants)
        if (n is! FocusScopeNode &&
            n.context != null &&
            n.rect.overlaps(screen) &&
            n.rect.width > 4 &&
            n.rect.height > 4)
          n
    ];
  }

  final seen = <FocusNode>{};
  var offscreen = 0;
  for (var i = 0; i < 40; i++) {
    await step(PadButton.down);
    final f = FocusManager.instance.primaryFocus;
    if (f != null) {
      seen.add(f);
      if (!f.rect.overlaps(screen)) {
        offscreen++;
        _offDebug(id, f, screen);
      }
    }
  }
  final bottom = FocusManager.instance.primaryFocus;
  final below = bottom == null
      ? <FocusNode>[]
      : candidates()
          .where((n) => n.rect.top >= bottom.rect.bottom - 1)
          .toList();
  String desc(FocusNode? n) =>
      n == null ? '-' : '${_focusLabel(n)}@${n.rect.top.round()}';
  final bottomDesc =
      'bottom=${desc(bottom)} below:[${below.take(4).map(desc).join(', ')}]';
  // More presses up than down: the first press down only focuses.
  for (var i = 0; i < 60; i++) {
    await step(PadButton.up);
    final f = FocusManager.instance.primaryFocus;
    if (f != null && !f.rect.overlaps(screen)) {
      offscreen++;
      _offDebug(id, f, screen);
    }
  }
  final top = FocusManager.instance.primaryFocus;
  final above = top == null
      ? <FocusNode>[]
      : candidates().where((n) => n.rect.bottom <= top.rect.top + 1).toList();
  final err = tester.takeException();
  File(_focus!).writeAsStringSync(
      '$id\t${seen.length}\tbelow=${below.length}\tabove=${above.length}\toff=$offscreen\t${err ?? ''}\t'
      '$bottomDesc top=${desc(top)} above:[${above.take(4).map(desc).join(', ')}]\n',
      mode: FileMode.append);
  pad.reset();
  await tester.pump(const Duration(seconds: 1));
}

Future<SearchSuggestions> _suggestions() async => SearchSuggestions(
      topSearches: <MediaItem>[for (var i = 0; i < 6; i++) fakeMovie(i)],
      movieGenres: <Genres>[
        Genres(genreID: 28, genreName: 'Action'),
        Genres(genreID: 35, genreName: 'Comedy'),
        Genres(genreID: 18, genreName: 'Drama'),
        Genres(genreID: 878, genreName: 'Science Fiction'),
      ],
      seriesGenres: <Genres>[
        Genres(genreID: 80, genreName: 'Crime'),
        Genres(genreID: 99, genreName: 'Documentary'),
      ],
    );

Map<MobileTab, WidgetBuilder> auditTabs() => <MobileTab, WidgetBuilder>{
      MobileTab.home: (_) => HomeScreen(
            source: FakeFeed(),
            findTint: null,
            showTitleLogos: false,
            now: () => DateTime(2026, 10, 17),
          ),
      MobileTab.newAndHot: (_) => NewAndHotScreen(
          source: FakeHot(),
          now: () => DateTime(2026, 10, 17),
          showTitleLogos: false),
      MobileTab.discover: (_) =>
          DiscoverScreen(countResults: (_) async => 1234),
      MobileTab.search: (_) =>
          const SearchScreen(loadSuggestions: _suggestions),
      MobileTab.mine: (_) => const MyAZonneScreen(),
    };

/// id -> (tab to open in the shell, or a page).
final Map<String, (MobileTab?, Widget Function()?)> auditScreens =
    <String, (MobileTab?, Widget Function()?)>{
  'home': (MobileTab.home, null),
  'new': (MobileTab.newAndHot, null),
  'discover': (MobileTab.discover, null),
  'search': (MobileTab.search, null),
  'addons_tab': (MobileTab.addons, null),
  'mine': (MobileTab.mine, null),
  'details_movie': (
    null,
    () => TitleDetailsScreen(
          item: fakeMovie(9),
          source: FakeDetails(),
          history: const WatchHistory(),
          showTitleLogos: false,
          now: () => DateTime(2026, 10, 17),
        )
  ),
  'details_series': (
    null,
    () => TitleDetailsScreen(
          item: fakeShow(3),
          source: FakeSeriesDetails(),
          history: const WatchHistory(),
          showTitleLogos: false,
          now: () => DateTime(2026, 10, 17),
        )
  ),
  'addon_manager': (null, () => const AddonsScreen()),
  'addon_setup': (
    null,
    () => AddonSetupScreen(
          manifest: setupManifestForAudit(),
          baseManifestUrl: 'https://cfg.invalid/manifest.json',
        )
  ),
  'sources': (null, () => sourceChooserPage()),
  'buffering_warmup': (null, () => bufferingWarmupPage()),
  'buffering_prebuffer': (null, () => bufferingPrebufferPage()),
  'settings': (null, () => const Settings()),
  'about': (null, () => const AboutPage()),
  'pc_settings': (null, () => const DesktopSettingsScreen()),
  'downloads': (null, () => const DownloadsScreen()),
  for (final (i, step) in const <(int, String)>[
    (0, 'lang'),
    (1, 'look'),
    (2, 'ready')
  ])
    'welcome_$step': (null, () => WelcomeFlow(onDone: () {}, initialPage: i)),
};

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
  });

  for (final size in auditSizes) {
    for (final lang in <String>['en', 'de']) {
      if (lang == 'de' && (size.id == 'land' || size.id == 'tablet')) continue;
      for (final design in AppDesign.presets) {
        for (final entry in auditScreens.entries) {
          final id = '${entry.key}_${design.id}_${size.id}_$lang';
          final skip =
              _out == null || (_only != null && !RegExp(_only!).hasMatch(id));
          testWidgets(id, skip: skip, (tester) async {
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
            size.apply(tester);
            debugIsDesktopOverride = size.desktop;
            DesktopWindow.instance.debugReady = _frame && size.desktop;
            addTearDown(() => DesktopWindow.instance.debugReady = false);
            AppLanguage.current = lang;
            await addonStore.chooseDesign(
                DesignPresets.addonJson(design), DesignPresets.keys);
            final body = tab != null
                ? MobileShell(
                    preferences: sharedPrefsSingleton, tabBuilders: auditTabs())
                : page!();
            await tester
                .pumpWidget(auditApp(design, body, locale: Locale(lang)));
            await settle(tester);
            final err = tester.takeException();
            if (_texts != null) {
              final out = StringBuffer();
              for (final e in find.byType(RichText).evaluate()) {
                final t = (e.widget as RichText).text.toPlainText().trim();
                if (t.isNotEmpty) {
                  out.writeln('$id\t${t.replaceAll('\n', ' ')}');
                }
              }
              File(_texts!)
                  .writeAsStringSync(out.toString(), mode: FileMode.append);
            }
            await expectLater(find.byType(MaterialApp),
                matchesGoldenFile(Uri.file('$_out/$id.png')));
            expect(err, isNull, reason: 'no overflow/exception in $id');
            if (_focus != null) await _probeFocus(tester, id);
            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(seconds: 1));
          });
        }
      }
    }
  }
}
