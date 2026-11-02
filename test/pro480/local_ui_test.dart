// 4.8.0 B4/B5: the Local files screen, link dialog, AI settings, navigation
// in every design, home row and badges; mouse, keyboard and DualSense.
import 'dart:io';

import 'package:flixquest/catalog/home_feed_controller.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_nav.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/desktop/experience/desktop_experience.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flixquest/local/ai/ai_provider.dart';
import 'package:flixquest/local/ai/oauth.dart';
import 'package:flixquest/local/ai/secret_store.dart';
import 'package:flixquest/local/local_library.dart';
import 'package:flixquest/local/local_models.dart';
import 'package:flixquest/local/local_resolver.dart';
import 'package:flixquest/local/local_settings.dart';
import 'package:flixquest/local/ui/local_ai_settings_screen.dart';
import 'package:flixquest/local/ui/local_badge.dart';
import 'package:flixquest/local/ui/local_files_screen.dart';
import 'package:flixquest/local/ui/local_home_row.dart';
import 'package:flixquest/local/ui/local_link_dialog.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/l10n/tx.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'recognition_test.dart' show FakeTmdb;

class FakeClient implements AiClient {
  FakeClient(this.config, this.ok);
  final AiProviderConfig config;
  @override
  String get name => config.kind.name;
  final bool ok;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
  @override
  Future<AiTestResult> test() async => AiTestResult(ok, ok ? 'ok' : 'HTTP 401');
}

/// Lets real file IO started from a tap finish, pumping between slices.
Future<void> settleIo(WidgetTester t, bool Function() done) async {
  for (var i = 0; i < 60 && !done(); i++) {
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump();
  }
}

void main() {
  late Directory tmp;
  late LocalLibrary lib;
  late LocalSettings settings;
  late String movie, episode, unknown;

  Future<String> put(String rel) async {
    final f = File('${tmp.path}/media/$rel');
    await f.create(recursive: true);
    await f.writeAsBytes(List<int>.filled(4000, rel.length));
    return f.path;
  }

  setUp(() async {
    debugIsDesktopOverride = true;
    SharedPreferences.setMockInitialValues({
      DesktopExperience.setupKey: true,
      DesktopExperience.modeKey: 'pc',
    });
    await DesktopExperience.instance.load();
    tmp = await Directory.systemTemp.createTemp('fq_ui');
    lib = LocalLibrary(storePath: '${tmp.path}/lib.json', minBytes: 1000);
    settings = LocalSettings(path: '${tmp.path}/settings.json');
    LocalResolver.instance = LocalResolver(lib);
    movie = await put('Harry Potter 2 (2002)/HP2.mkv');
    episode = await put('Breaking Bad/Staffel 2/BB.S02E03.mkv');
    unknown = await put('misc/clip0001.mkv');
    await lib.ensureLoaded();
    await lib.addFiles(<String>[movie, episode, unknown]);
    lib.applyRecognition(
        movie,
        const LocalMatch(
            tmdbId: 672,
            type: 'movie',
            title: 'Harry Potter and the Chamber of Secrets',
            year: 2002,
            confidence: .95,
            method: MatchMethod.duration),
        autoThreshold: .9);
    lib.applyRecognition(
        episode,
        const LocalMatch(
            tmdbId: 1396,
            type: 'tv',
            season: 2,
            episode: 3,
            title: 'Breaking Bad',
            confidence: .7,
            method: MatchMethod.filename),
        autoThreshold: .9);
  });
  tearDown(() async {
    debugIsDesktopOverride = null;
    LocalResolver.instance = LocalResolver(LocalLibrary.instance);
    lib.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  Widget app(Widget child) => MaterialApp(home: child);

  LocalFilesScreen screen({Future<String?> Function()? pickFolder}) =>
      LocalFilesScreen(
        library: lib,
        settings: settings,
        tmdb: FakeTmdb(),
        pickFolder: pickFolder,
        pickFiles: () async => const <String>[],
      );

  void big(WidgetTester t) {
    t.view.physicalSize = const Size(1400, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('list, confidence badges, filters and search', (t) async {
    big(t);
    await t.pumpWidget(app(screen()));
    await t.pumpAndSettle();
    expect(
        find.text('Harry Potter and the Chamber of Secrets'), findsOneWidget);
    expect(find.text('95 %'), findsOneWidget);
    expect(find.text('70 % · Review'), findsOneWidget);
    expect(find.text('Unmatched'), findsWidgets);
    expect(find.text('clip0001.mkv'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey<String>('local-filter-review')));
    await t.pumpAndSettle();
    expect(find.text('Breaking Bad'), findsOneWidget);
    expect(find.text('Harry Potter and the Chamber of Secrets'), findsNothing);

    await t.tap(find.byKey(const ValueKey<String>('local-filter-matched')));
    await t.pumpAndSettle();
    expect(
        find.text('Harry Potter and the Chamber of Secrets'), findsOneWidget);
    expect(find.text('Breaking Bad'), findsNothing);
    expect(find.text('clip0001.mkv'), findsNothing);

    await t.tap(find.byKey(const ValueKey<String>('local-filter-unmatched')));
    await t.pumpAndSettle();
    expect(find.text('clip0001.mkv'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey<String>('local-filter-all')));
    await t.enterText(
        find.byKey(const ValueKey<String>('local-search')), 'breaking');
    await t.pumpAndSettle();
    expect(find.text('Breaking Bad'), findsOneWidget);
    expect(find.text('clip0001.mkv'), findsNothing);

    // Grid view.
    await t.enterText(find.byKey(const ValueKey<String>('local-search')), '');
    await t.tap(find.byKey(const ValueKey<String>('local-view-toggle')));
    await t.pumpAndSettle();
    expect(settings.grid, isTrue);
    expect(
        find.byType(GridView).evaluate().isNotEmpty ||
            find.byType(SliverGrid).evaluate().isNotEmpty,
        isTrue);
  });

  testWidgets('add a folder with the picker, then it is listed and scanned',
      (t) async {
    big(t);
    await t.runAsync(() => put('new/Inception (2010).mkv'));
    var asked = 0;
    await t.pumpWidget(app(screen(pickFolder: () async {
      asked++;
      return '${tmp.path}/media/new';
    })));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('local-add-folder')));
    await settleIo(t, () => lib.files.any((f) => f.path.contains('Inception')));
    await t.pump(const Duration(seconds: 5));
    expect(asked, 1);
    expect(lib.folders, contains('${tmp.path}/media/new'));
    expect(find.text('${tmp.path}/media/new'), findsOneWidget);
    expect(
        lib.files.any((f) => f.path.endsWith('Inception (2010).mkv')), isTrue);
  });

  testWidgets(
      'remove keeps the file on disk; delete needs its own confirmation',
      (t) async {
    big(t);
    await t.pumpWidget(app(screen()));
    await t.pumpAndSettle();

    await t.tap(find.text('clip0001.mkv'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('local-action-remove')));
    await t.pumpAndSettle();
    expect(lib.file(unknown), isNull);
    expect(File(unknown).existsSync(), isTrue);

    // Delete: cancelled first, the file stays.
    await t.tap(find.text('Harry Potter and the Chamber of Secrets'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('local-action-delete')));
    await t.pumpAndSettle();
    expect(find.text('Delete the file from the disk?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(File(movie).existsSync(), isTrue);
    expect(lib.file(movie), isNotNull);

    await t.tap(find.text('Harry Potter and the Chamber of Secrets'));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('local-action-delete')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('local-delete-confirm')));
    await settleIo(
        t, () => !File(movie).existsSync() && lib.file(movie) == null);
    await t.pumpAndSettle();
    expect(File(movie).existsSync(), isFalse);
    expect(lib.file(movie), isNull);
    await t.pump(const Duration(seconds: 2)); // the save debounce
    var flushed = false;
    lib.save().then((_) => flushed = true);
    await settleIo(t, () => flushed);
    expect(flushed, isTrue,
        reason: 'Drain real file IO before removing fixture');
  });

  testWidgets('manual link dialog: series, season and episode pickers',
      (t) async {
    big(t);
    LocalMatch? got;
    final f = lib.file(unknown)!;
    await t.pumpWidget(app(Builder(
        builder: (c) => TextButton(
            onPressed: () async =>
                got = await showLocalLinkDialog(c, f, tmdb: FakeTmdb()),
            child: const Text('open')))));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.text('Series'));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey<String>('local-link-query')), 'Breaking Bad');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle(const Duration(seconds: 1));
    await t.tap(find.byKey(const ValueKey<String>('local-link-result-1396')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('local-link-season')));
    await t.pumpAndSettle();
    await t.tap(find.text('2').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('local-link-episode')));
    await t.pumpAndSettle();
    await t.tap(find.text('3. Episode 3').last);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey<String>('local-link-save')));
    await t.pumpAndSettle();
    expect(got, isNotNull);
    expect(got!.tmdbId, 1396);
    expect(got!.season, 2);
    expect(got!.episode, 3);
    expect(got!.imdbId, 'tt0903747');
    expect(got!.method, MatchMethod.manual);
    lib.assignManual(f.path, got!);
    expect(lib.file(unknown)!.status, MatchStatus.manual);
    await t.pump(const Duration(seconds: 2)); // the save debounce
  });

  testWidgets(
      'AI settings: off until a key, key encrypted store, test, '
      'OpenAI browser sign-in, Anthropic sign-in blocked', (t) async {
    big(t);
    final secrets = MemorySecretStore();
    final signIn = OpenAiSignIn(store: secrets);
    await t.pumpWidget(app(LocalAiSettingsScreen(
      settings: settings,
      secrets: secrets,
      signIn: signIn,
      makeClient: (c, _) => FakeClient(c, c.kind == AiProviderKind.xai),
    )));
    await t.pumpAndSettle();
    expect(find.text('Off until a provider below is set up'), findsOneWidget);
    expect(await settings.buildRouter(secrets), isNull);

    await t.tap(find.byKey(const ValueKey<String>('local-ai-key-xai')));
    await t.pumpAndSettle();
    await t.enterText(
        find.byKey(const ValueKey<String>('local-ai-input')), 'xai-test-key');
    await t.tap(find.byKey(const ValueKey<String>('local-ai-input-save')));
    await t.pumpAndSettle();
    expect(secrets.values['ai.key.xai'], 'xai-test-key');
    expect(settings.config(AiProviderKind.xai).enabled, isTrue);
    expect(await settings.buildRouter(secrets), isNotNull);
    expect(
        File('${tmp.path}/settings.json').existsSync()
            ? File('${tmp.path}/settings.json').readAsStringSync()
            : '',
        isNot(contains('xai-test-key')));

    await t.tap(find.byKey(const ValueKey<String>('local-ai-test-xai')));
    await t.pumpAndSettle();
    expect(find.text('Connection works'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('local-ai-test-openai')));
    await t.pumpAndSettle();
    expect(find.text('Connection failed: HTTP 401'), findsOneWidget);

    expect(find.text('Use API key'), findsWidgets);
    settings.config(AiProviderKind.openai).authMode = AiAuthMode.oauth;
    settings.changed();
    await t.pumpAndSettle();
    expect(
        find.byKey(const ValueKey<String>('local-ai-signin')), findsOneWidget);
    expect(find.text('Sign in with browser'), findsWidgets);

    expect(find.textContaining('Anthropic does not allow other apps'),
        findsOneWidget);
    final row = find.byKey(const ValueKey<String>('local-ai-anthropic-signin'));
    expect(row, findsOneWidget);

    // Order: move xAI to the top.
    await t.tap(find.byKey(const ValueKey<String>('local-ai-up-xai')));
    await t.pumpAndSettle();
    expect(settings.providers.first.kind, AiProviderKind.xai);
  });

  testWidgets('keyboard: Tab reaches Add a folder and Enter opens the picker',
      (t) async {
    big(t);
    var asked = 0;
    await t.pumpWidget(app(screen(pickFolder: () async {
      asked++;
      return null;
    })));
    await t.pumpAndSettle();
    var found = false;
    for (var i = 0; i < 30 && !found; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      final ctx = FocusManager.instance.primaryFocus?.context;
      ctx?.visitAncestorElements((e) {
        if (e.widget.key == const ValueKey<String>('local-add-folder')) {
          found = true;
          return false;
        }
        return true;
      });
    }
    expect(found, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(asked, 1);
  });

  testWidgets('DualSense: D-pad moves through the page and Cross activates',
      (t) async {
    big(t);
    final pad = GamepadInput.instance;
    pad.reset();
    pad.setControllers(const <String>['DualSense Wireless Controller']);
    addTearDown(pad.reset);
    var asked = 0;
    await t.pumpWidget(app(screen(pickFolder: () async {
      asked++;
      return null;
    })));
    await t.pumpAndSettle();
    Future<void> press(PadButton b) async {
      pad.press(b);
      pad.release(b);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await t.pumpAndSettle();
    }

    final seen = <String>{};
    for (var i = 0; i < 25; i++) {
      await press(PadButton.down);
      final ctx = FocusManager.instance.primaryFocus?.context;
      ctx?.visitAncestorElements((e) {
        final k = e.widget.key;
        if (k is ValueKey<String> && k.value.startsWith('local-')) {
          seen.add(k.value);
          return false;
        }
        return true;
      });
      if (seen.contains('local-add-folder') && asked == 0) {
        await press(PadButton.cross);
        await t.pumpAndSettle();
        break;
      }
    }
    expect(seen, contains('local-add-folder'));
    expect(asked, 1);
  });

  test('navigation: "Local files" in every design on the PC only', () {
    for (final design in AppDesign.presets) {
      final kind = design;
      debugIsDesktopOverride = true;
      expect(DesignNav.destinations(design).map((d) => d.tab),
          contains(MobileTab.local),
          reason: kind.id);
      debugIsDesktopOverride = false;
      expect(DesignNav.destinations(design).map((d) => d.tab),
          isNot(contains(MobileTab.local)),
          reason: kind.id);
      expect(DesignNav.overflow(design).map((d) => d.tab),
          isNot(contains(MobileTab.local)));
    }
    expect(MobileTab.fromId('local'), isNull);
    expect(MobileTab.available, isNot(contains(MobileTab.local)));
    debugIsDesktopOverride = true;
    expect(MobileTab.fromId('local'), MobileTab.local);
  });

  void assignEpisode() => lib.assignManual(
      episode,
      const LocalMatch(
          tmdbId: 1396,
          type: 'tv',
          season: 2,
          episode: 3,
          title: 'Breaking Bad',
          confidence: 1,
          method: MatchMethod.manual));

  test('home row: matched titles once per series, filter, newest first', () {
    assignEpisode();
    final items = localHomeItems(lib.files);
    expect(items.map((i) => i.id), <int>[1396, 672]);
    expect(localHomeItems(lib.files, filter: HomeFilter.movies).single.id, 672);
    expect(
        localHomeItems(lib.files, filter: HomeFilter.series).single.id, 1396);
    settings.homeRow = false;
  });

  testWidgets('home row and badges render on the PC, not on Android',
      (t) async {
    big(t);
    assignEpisode();
    Widget body() => app(Scaffold(
          body: Column(children: <Widget>[
            const LocalAvailabilityBadge(type: 'movie', tmdbId: 672),
            const LocalAvailabilityBadge(type: 'movie', tmdbId: 671),
            const LocalAvailabilityBadge(
                type: 'tv', tmdbId: 1396, season: 2, episode: 3, compact: true),
            const LocalAvailabilityBadge(
                type: 'tv', tmdbId: 1396, season: 2, episode: 4, compact: true),
            LocalHomeRow(library: lib, settings: settings),
          ]),
        ));
    await t.pumpWidget(body());
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('local-badge-movie-672--')),
        findsOneWidget);
    expect(find.byKey(const ValueKey<String>('local-badge-movie-671--')),
        findsNothing);
    expect(find.byKey(const ValueKey<String>('local-badge-tv-1396-2-3')),
        findsOneWidget);
    expect(find.byKey(const ValueKey<String>('local-badge-tv-1396-2-4')),
        findsNothing);
    expect(
        find.byKey(const ValueKey<String>('home-local-row')), findsOneWidget);
    expect(find.text('On this PC'), findsWidgets);

    settings.homeRow = false;
    settings.changed();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('home-local-row')), findsNothing);

    debugIsDesktopOverride = false;
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(body());
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('local-badge-movie-672--')),
        findsNothing);
    await t.pump(const Duration(seconds: 2)); // the save debounce
  });

  testWidgets('German: the Local files screen speaks German', (t) async {
    big(t);
    AppLanguage.current = 'de';
    addTearDown(() => AppLanguage.current = 'en');
    expect(tx('Local files'), 'Lokale Dateien');
    expect(tx('Use API key'), 'API-Schlüssel verwenden');
    expect(tx('Sign in with browser'), 'Mit Browser anmelden');
    expect(tx('On this PC'), isNot('On this PC'));
    await t.pumpWidget(app(screen()));
    await t.pumpAndSettle();
    expect(find.text('Lokale Dateien'), findsOneWidget);
    expect(find.text('Add a folder'), findsNothing);
    AppLanguage.current = 'en';
    expect(tx('Local files'), 'Local files');
  });
}
