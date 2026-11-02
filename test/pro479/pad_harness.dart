// 4.7.9: the real PC shell (UiZoom, DesignHost, the controller overlay) with
// long rows, driven by the D-pad, the stick and the arrow keys.
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/catalog/home_feed_controller.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/constants/theme_data.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/desktop/desktop_frame.dart';
import 'package:flixquest/desktop/desktop_window.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/desktop/ui_zoom.dart';
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flixquest/gamepad/pad_overlay.dart';
import 'package:flixquest/mobile/app/mobile_shell.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:flixquest/mobile/widgets/media_art.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/models/genres.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/bookmark_provider.dart';
import 'package:flixquest/provider/offline_download_provider.dart';
import 'package:flixquest/provider/recently_watched_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/provider/wellness_provider.dart';
import 'package:flixquest/services/app_session_state_store.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/translations/codegen_loader.g.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';
import '../pro460/audit_harness.dart';
import '../pro460/audit_test.dart' show auditTabs;

/// As on the PC: Windows widgets and keyboard-style focus highlights.
final TargetPlatformVariant onWindows =
    TargetPlatformVariant.only(TargetPlatform.windows);

GamepadInput get pad => GamepadInput.instance;

/// Rows of [perRow] titles (the real feed has 20).
class LongFeed extends FakeFeed {
  LongFeed([this.perRow = 20]);
  final int perRow;
  @override
  Future<List<MediaItem>> list(MediaKind kind, HomeList list) async {
    final base = (kind == MediaKind.movie ? 0 : 1000) + list.index * 100;
    return <MediaItem>[
      for (var i = 0; i < perRow; i++)
        kind == MediaKind.movie ? fakeMovie(base + i) : fakeShow(base + i),
    ];
  }

  @override
  Future<List<Genres>> genres(MediaKind kind) async => <Genres>[
        Genres(genreID: 28, genreName: 'Action'),
        Genres(genreID: 35, genreName: 'Comedy'),
      ];
}

Map<MobileTab, WidgetBuilder> padTabs() => <MobileTab, WidgetBuilder>{
      ...auditTabs(),
      MobileTab.home: (_) => HomeScreen(
            source: LongFeed(),
            findTint: null,
            showTitleLogos: false,
            now: () => DateTime(2026, 10, 17),
          ),
    };

final GlobalKey<NavigatorState> padNav = GlobalKey<NavigatorState>();

/// [auditApp] with the controller overlay where the app has it.
Widget padApp(AppDesign design, Widget home,
        {Locale locale = const Locale('en'), double? zoom}) =>
    EasyLocalization(
      supportedLocales: const <Locale>[Locale('en'), Locale('de')],
      path: 'assets/translations',
      assetLoader: const CodegenLoader(),
      startLocale: locale,
      saveLocale: false,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<AddonStore>.value(value: addonStore),
          ChangeNotifierProvider(create: (_) => SettingsProvider()),
          ChangeNotifierProvider(create: (_) => AppDependencyProvider()),
          ChangeNotifierProvider<RecentProvider>(create: (_) => AuditRecent()),
          ChangeNotifierProvider<BookmarkProvider>(
              create: (_) => AuditBookmarks()),
          ChangeNotifierProvider<WellnessProvider>(
              create: (_) => AuditWellness()),
          ChangeNotifierProvider(
              create: (_) =>
                  OfflineDownloadProvider(service: AuditDownloads())),
        ],
        child: Builder(builder: (context) {
          final addonTheme = addonStore.theme;
          final mode = addonTheme.mode ?? 'dark';
          final theme = applyDesign(
            applyAddonTheme(
              Styles.themeData(
                appThemeMode: mode,
                isM3Enabled: true,
                lightDynamicColor: null,
                darkDynamicColor: null,
                context: context,
                appColor: AppColorsList().appColors(mode != 'light').first,
              ),
              addonTheme,
            ),
            design,
          );
          return MaterialApp(
            navigatorKey: padNav,
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            debugShowCheckedModeBanner: false,
            theme: theme,
            builder: (context, child) => DesktopFrame(
                child: UiZoom(
                    scale: zoom,
                    child: DesignHost(
                        design: design,
                        playIntro: false,
                        child: Stack(fit: StackFit.expand, children: [
                          GamepadOverlay(child: child!),
                        ])))),
            home: home,
          );
        }),
      ),
    );

Future<void> padSetUpAll() async {
  dotenv.testLoad(
      fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
  await loadTestFonts();
  FallbackImage.offline = true;
  MediaArt.offline = true;
}

/// Pumps the shell on [tab] in [design] at [size] (logical) and [dpr].
Future<void> pumpShell(WidgetTester t,
    {MobileTab tab = MobileTab.home,
    String design = 'classic',
    Size size = const Size(1280, 720),
    double dpr = 1,
    double? zoom,
    Widget? page}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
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
  debugIsDesktopOverride = true;
  DesktopWindow.instance.debugReady = true;
  AppLanguage.current = 'en';
  final d = AppDesign.presets.firstWhere((p) => p.id == design);
  await addonStore.chooseDesign(DesignPresets.addonJson(d), DesignPresets.keys);
  t.view.physicalSize = size * dpr;
  t.view.devicePixelRatio = dpr;
  pad.reset();
  pad.defaults = PadDefaults(navigator: padNav);
  pad.setControllers(const <String>['DualSense Wireless Controller']);
  final body = page ??
      MobileShell(preferences: sharedPrefsSingleton, tabBuilders: padTabs());
  await t.pumpWidget(padApp(d, body, zoom: zoom));
  await settle(t);
}

void padTearDown() {
  pad.reset();
  DesignHost.apply(AppDesign.classic);
  AppLanguage.current = 'en';
  debugIsDesktopOverride = null;
  DesktopWindow.instance.fullScreen.value = false;
  DesktopWindow.instance.debugReady = false;
}

/// One press like a real pad: down, a few frames, up.
Future<void> tap(WidgetTester t, PadButton b, {int times = 1}) async {
  for (var i = 0; i < times; i++) {
    pad.press(b);
    await t.pump(const Duration(milliseconds: 16));
    pad.release(b);
    for (var f = 0; f < 20; f++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }
}

FocusNode? get focused => FocusManager.instance.primaryFocus;

/// A short description of what has focus: its semantics label or text.
String describeFocus() {
  final n = focused;
  if (n == null) return '<none>';
  final ctx = n.context;
  if (ctx == null) return '<no context ${n.debugLabel}>';
  String? label;
  void visit(Element e) {
    if (label != null) return;
    final w = e.widget;
    if (w is Semantics && w.properties.label != null) {
      label = w.properties.label;
      return;
    }
    if (w is Text && w.data != null) {
      label = w.data;
      return;
    }
    e.visitChildElements(visit);
  }

  (ctx as Element).visitChildElements(visit);
  return '${label ?? ctx.widget.runtimeType}${n is FocusScopeNode ? ' (scope)' : ''}';
}

Rect? focusRect() {
  final n = focused;
  if (n == null || n.context == null || n is FocusScopeNode) return null;
  return n.rect;
}

/// The vertical page offset under the focused item.
double? pageOffset() {
  final ctx = focused?.context;
  if (ctx == null) return null;
  return Scrollable.maybeOf(ctx, axis: Axis.vertical)?.position.pixels;
}

/// The ring's rect in global coordinates.
Rect? ringRect(WidgetTester t) {
  final f = find.byKey(const ValueKey('pad-ring'));
  if (f.evaluate().isEmpty) return null;
  final box = t.renderObject(f) as RenderBox;
  final tl = box.localToGlobal(Offset.zero);
  final br = box.localToGlobal(box.size.bottomRight(Offset.zero));
  return Rect.fromPoints(tl, br);
}
