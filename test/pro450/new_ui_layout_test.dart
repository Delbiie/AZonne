// 4.5.0 overlap/overflow pass on the new UI not covered elsewhere: the
// resume cache screen (each design, English 393 dp / German 360 dp) and the
// player toast (upgrade and fallback, landscape and a narrow portrait
// phone). `--update-goldens` copies the shots to /workspace/screens/v450.
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/l10n/tx.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/resume_cache.dart';
import 'package:flixquest/sources/ui/player_toast.dart';
import 'package:flixquest/sources/ui/resume_cache_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';
import '../pro441/word_breaks.dart';

const gib = 1 << 30;

Future<void> _shot(WidgetTester tester, String dir, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  final f = File('test/pro450/goldens/$name.png');
  if (autoUpdateGoldenFiles && f.existsSync()) {
    Directory('/workspace/screens/v450/$dir').createSync(recursive: true);
    f.copySync('/workspace/screens/v450/$dir/$name.png');
  }
}

class _Backend implements ResumeCacheBackend {
  @override
  Future<int> bytesOf(String infoHash) async => 3 * gib;
  @override
  Future<int> freeBytes() async => 41 * gib;
  @override
  Future<void> pin(Set<String> infoHashes) async {}
  @override
  Future<int> purge(String infoHash) async => 0;
}

List<Map<String, Object?>> _entries(DateTime now) => <Map<String, Object?>>[
      LastSource(
        titleKey: 'tv:1:2:11',
        kind: LastSourceKind.torrent,
        savedAt: now.subtract(const Duration(hours: 3)),
        title: 'Die unendliche Geschichte der Nordlichter',
        subtitle: 'S2 · E11',
        originName: 'Torrentio',
        quality: '4K',
        height: 2160,
        infoHash: 'a' * 40,
        position: const Duration(minutes: 21),
        duration: const Duration(minutes: 52),
        bytes: 7 * gib + (300 << 20),
        cached: true,
      ).toJson(),
      LastSource(
        titleKey: 'movie:2',
        kind: LastSourceKind.builtIn,
        savedAt: now.subtract(const Duration(days: 2)),
        title: 'The Night Train',
        originName: 'VixSrc',
        providerCode: 'vixsrc',
        quality: '1080p',
        height: 1080,
        position: const Duration(minutes: 64),
        duration: const Duration(minutes: 118),
      ).toJson(),
      LastSource(
        titleKey: 'movie:3',
        kind: LastSourceKind.torrent,
        savedAt: now.subtract(const Duration(days: 6)),
        title: 'Glass Rivers',
        originName: 'Peerflix',
        quality: '1080p',
        height: 1080,
        infoHash: 'b' * 40,
        position: const Duration(minutes: 12),
        duration: const Duration(minutes: 97),
        bytes: 2 * gib,
        cached: true,
      ).toJson(),
    ];

/// A frame of "video" with the toast's route context.
class _Video extends StatelessWidget {
  const _Video();
  @override
  Widget build(BuildContext context) => const Scaffold(
        backgroundColor: Colors.black,
        body: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[Color(0xFF1D2B64), Color(0xFFF8A55F)],
            ),
          ),
          child: SizedBox.expand(),
        ),
      );
}

void main() {
  late Directory dir;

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
    dir = Directory.systemTemp.createTempSync('fq-resume-ui');
    File('${dir.path}/fq_resume_cache.json')
        .writeAsStringSync(jsonEncode(_entries(DateTime.now())));
  });

  tearDown(() {
    DesignHost.apply(AppDesign.classic);
    AppLanguage.current = 'en';
    dir.deleteSync(recursive: true);
  });

  for (final design in AppDesign.presets) {
    for (final lang in <String>['en', 'de']) {
      final id = 'resume_${design.id}_$lang';
      testWidgets(id, (tester) async {
        tester.view.physicalSize = lang == 'de'
            ? const Size(360 * 2, 780 * 2)
            : const Size(393 * 2, 852 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        AppLanguage.current = lang;
        await addonStore.chooseDesign(
            DesignPresets.addonJson(design), DesignPresets.keys);
        final prefs = PlaybackPrefs()..resetForTest();
        final cache = ResumeCache(
            prefs: prefs,
            backend: _Backend(),
            file: () async => File('${dir.path}/fq_resume_cache.json'));
        await tester.pumpWidget(testApp(
            design, ResumeCacheScreen(cache: cache, prefs: prefs),
            locale: Locale(lang)));
        // The panel reads the cache file (real I/O) before it lists titles.
        final entry =
            find.byKey(const ValueKey<String>('resume-entry-tv:1:2:11'));
        for (var i = 0; i < 100 && entry.evaluate().isEmpty; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: 'no overflow');
        expect(find.byKey(const ValueKey<String>('resume-entry-tv:1:2:11')),
            findsOneWidget);
        expect(find.textContaining(tx('Clear resume cache')), findsWidgets);
        expectNoBrokenWords(tester, id);
        expectNoOverlappingText(tester, id);
        expectClearOfBar(tester, id);
        await _shot(tester, 'resume', id);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  for (final (id, lang, size, text) in <(String, String, Size, String)>[
    ('toast_upgrade_en', 'en', const Size(852, 393), 'Upgraded to {0}'),
    ('toast_upgrade_de', 'de', const Size(780, 360), 'Upgraded to {0}'),
    (
      'toast_fallback_de',
      'de',
      const Size(780, 360),
      'Torrent too slow, back to {0}'
    ),
    (
      'toast_fallback_de_portrait',
      'de',
      const Size(360, 780),
      'Torrent too slow, back to {0}'
    ),
  ]) {
    testWidgets(id, (tester) async {
      tester.view.physicalSize = size * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      AppLanguage.current = lang;
      await tester.pumpWidget(
          testApp(AppDesign.classic, const _Video(), locale: Locale(lang)));
      await tester.pump();
      final arg = text.startsWith('Upgraded')
          ? '4K'
          : 'AZonne Showbox Mirror Server Europe';
      showPlayerToast(tester.element(find.byType(_Video)), tx(text, [arg]),
          icon: text.startsWith('Upgraded')
              ? Icons.high_quality_rounded
              : Icons.sd_rounded);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'no overflow');
      final toast = tester.getRect(find.byKey(const ValueKey('player-toast')));
      expect(toast.left, greaterThanOrEqualTo(16));
      expect(toast.right, lessThanOrEqualTo(size.width - 16));
      expectNoBrokenWords(tester, id);
      expectNoOverlappingText(tester, id);
      await _shot(tester, 'toast', id);
      await tester.pump(const Duration(seconds: 4));
      expect(find.byKey(const ValueKey('player-toast')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
