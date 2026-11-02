import 'dart:io';

import 'package:better_player_plus/better_player_plus.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/screens/common/player/player_language_sheet.dart';
import 'package:flixquest/screens/common/player/player_sheet_ui.dart';
import 'package:flixquest/sources/language_alternatives.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';
import '../pro450/fake_video.dart';

var _n = 0;
SourceCandidate _t(String release, {int seeders = 200}) =>
    SourceCandidate.addon(StremioStream(
      name: 'Torrentio\n',
      title: '$release\n👤 $seeders ⚙️ 1337x',
      infoHash: (_n++).toRadixString(16).padLeft(40, '0'),
      addonName: 'Torrentio',
    ))
      ..order = _n;

Future<void> _shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  final f = File('test/pro451/goldens/$name.png');
  if (autoUpdateGoldenFiles && f.existsSync()) {
    Directory('/workspace/screens/v451').createSync(recursive: true);
    f.copySync('/workspace/screens/v451/$name.png');
  }
}

void main() {
  group('languageAlternatives', () {
    final en = _t('Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1.Atmos.x265');
    final de4k = _t('Dune.Part.Two.2024.German.DL.2160p.WEB.x265', seeders: 1);
    final de1080 = _t('Dune.Part.Two.2024.German.1080p.WEB.x264');
    final fr = _t('Dune.Part.Two.2024.FRENCH.1080p.WEB.x264');
    final it = _t('Dune.Part.Two.2024.iTALiAN.720p.WEB.x264');
    const prefs = RankingPrefs(preferredLanguages: <String>['de', 'en']);

    test('best fit source per other language, app language first', () {
      final ranked =
          rankCandidates(<SourceCandidate>[en, de4k, de1080, fr, it], prefs);
      final alts = languageAlternatives(ranked, en,
          order: prefs.preferredLanguages, originalLanguage: 'en');
      expect(alts.first.language, 'de');
      // The 4K German release has 1 seeder: not fit, the 1080p one is.
      expect(alts.first.candidate.id, de1080.id);
      expect(alts.map((a) => a.language), containsAll(<String>['fr', 'it']));
      expect(alts.map((a) => a.language), isNot(contains('en')),
          reason: 'the playing language is not an alternative');
    });

    test('failed sources and untagged ones are left out', () {
      final untagged = _t('Dune.Part.Two.2024.1080p.WEB');
      final ranked =
          rankCandidates(<SourceCandidate>[en, de1080, untagged], prefs);
      expect(languageAlternatives(ranked, en, failed: <String>{de1080.id}),
          isEmpty);
    });
  });

  group('PlayerLanguageSheet', () {
    setUpAll(() async {
      dotenv.testLoad(
          fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
      await loadTestFonts();
    });
    setUp(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('better_player_channel'), (call) async {
        if (call.method == 'create') return <String, Object?>{'textureId': 1};
        return null;
      });
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await EasyLocalization.ensureInitialized();
    });
    tearDown(() {
      DesignHost.apply(AppDesign.classic);
      AppLanguage.current = 'en';
    });

    for (final (design, lang) in <(AppDesign, String)>[
      (AppDesign.netflix, 'de'),
      (AppDesign.apple, 'en'),
    ]) {
      final id = 'language_picker_${design.id}_$lang';
      testWidgets(id, (tester) async {
        tester.view.physicalSize = const Size(844 * 2, 390 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        AppLanguage.current = lang;
        final video = FakeVideo();
        final c = BetterPlayerController(const BetterPlayerConfiguration());
        await tester.runAsync(() async {
          c.videoPlayerController = video;
          await c.setupDataSource(
              BetterPlayerDataSource.network('http://127.0.0.1/stream/x.mkv'));
        });
        final en = _t('Dune.Part.Two.2024.2160p.WEB-DL.DDP5.1');
        final de = _t('Dune.Part.Two.2024.German.DL.1080p.WEB.x264');
        final fr = _t('Dune.Part.Two.2024.FRENCH.1080p.WEB.x264');
        final alts = languageAlternatives(
            rankCandidates(<SourceCandidate>[en, de, fr],
                const RankingPrefs(preferredLanguages: <String>['de', 'en'])),
            en,
            order: const <String>['de', 'en'],
            originalLanguage: 'en');
        LanguageAlternative? picked;
        var all = 0;
        await tester.pumpWidget(testApp(
            design,
            Scaffold(
              backgroundColor: Colors.black,
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showPlayerSheet<void>(
                      context: context,
                      builder: (sheet) => PlayerLanguageSheet(
                        controller: c,
                        alternatives: alts,
                        onClose: () => Navigator.pop(sheet),
                        onAlternative: (a) => picked = a,
                        onAllSources: () => all++,
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
            locale: Locale(lang)));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        // Tracks not reported yet: a spinner, not an empty sheet.
        expect(find.byKey(const ValueKey<String>('language-tracks-loading')),
            findsOneWidget);
        await tester.runAsync(() async {
          video.reportAudio(<Map<String, Object?>>[
            nativeTrack(0, 'eng', 'English', selected: true, isDefault: true),
            nativeTrack(1, 'ger', 'Deutsch 5.1', channels: 6),
            nativeTrack(2, 'jpn', null),
          ]);
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(find.byKey(const ValueKey<String>('language-tracks-loading')),
            findsNothing);
        expect(find.byKey(const ValueKey<String>('audio-track-1')),
            findsOneWidget);
        expect(find.text(lang == 'de' ? 'Deutsch' : 'German'), findsWidgets);
        expect(tester.takeException(), isNull);
        await _shot(tester, id);
        final list = find
            .descendant(
                of: find.byKey(const ValueKey<String>('player-language-sheet')),
                matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(
            find.byKey(const ValueKey<String>('language-alt-de')), 120,
            scrollable: list);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey<String>('language-alt-de')),
            findsOneWidget);
        await _shot(tester, '${id}_other_languages');
        await tester.drag(list, const Offset(0, 600));
        await tester.pump(const Duration(milliseconds: 300));
        // A track pick applies to the player (byUser, so it is remembered
        // by the language policy) and closes the sheet.
        await tester.tap(find.byKey(const ValueKey<String>('audio-track-1')));
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(c.betterPlayerAsmsAudioTrack?.language, 'ger');
        expect(find.byKey(const ValueKey<String>('player-language-sheet')),
            findsNothing);
        // Another language's source.
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        await tester.scrollUntilVisible(
            find.byKey(const ValueKey<String>('language-alt-de')), 120,
            scrollable: find
                .descendant(
                    of: find
                        .byKey(const ValueKey<String>('player-language-sheet')),
                    matching: find.byType(Scrollable))
                .first);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const ValueKey<String>('language-alt-de')));
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(picked?.candidate.id, de.id);
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        await tester
            .tap(find.byKey(const ValueKey<String>('language-all-sources')));
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(all, 1);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async => c.dispose());
      });
    }
  });
}
