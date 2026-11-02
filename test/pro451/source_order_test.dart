// 4.5.1 item 7: the app language at its best quality first, else English;
// the source list starts with the stream auto-play takes.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/sources/source_list.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/ui/source_chooser.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';

var _n = 0;
SourceCandidate _t(String release, {int seeders = 200, String size = '4 GB'}) =>
    SourceCandidate.addon(StremioStream(
      name: 'Torrentio\n',
      title: '$release\n👤 $seeders 💾 $size ⚙️ 1337x',
      infoHash: (_n++).toRadixString(16).padLeft(40, '0'),
      addonName: 'Torrentio',
    ))
      ..order = _n;

const _de = RankingPrefs(
    preferredLanguages: <String>['de', 'en'],
    originalLanguage: 'en',
    capabilities:
        DeviceCapabilities(hevc: true, hdr10: true, dolbyVision: true));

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
  final en4k = _t('Dune.Part.Two.2024.2160p.BluRay.REMUX.HEVC.DV.TrueHD.Atmos',
      seeders: 900, size: '70 GB');
  final en1080 = _t('Dune.Part.Two.2024.1080p.BluRay.x264.DTS', seeders: 500);
  final de720 = _t('Dune.Part.Two.2024.German.720p.WEB.x264', seeders: 90);
  final de1080 =
      _t('Dune.Part.Two.2024.German.DL.1080p.BluRay.x264', seeders: 60);
  final de4kWeb = _t('Dune.Part.Two.2024.German.DL.2160p.WEB.HEVC',
      seeders: 40, size: '18 GB');
  final de4kDead =
      _t('Dune.Part.Two.2024.German.2160p.UHD.BluRay.REMUX', seeders: 0);
  final fr = _t('Dune.Part.Two.2024.FRENCH.2160p.WEB.HEVC', seeders: 300);
  final all = <SourceCandidate>[
    en4k,
    en1080,
    de720,
    de1080,
    de4kWeb,
    de4kDead,
    fr,
  ];

  test('German at its best fit quality first, then English, dead last', () {
    final ranked = rankCandidates(all, _de);
    final ids = ranked.map((r) => r.candidate.id).toList();
    expect(ids.take(3), <String>[de4kWeb.id, de1080.id, de720.id]);
    expect(ids[3], en4k.id, reason: 'English when German runs out');
    expect(ids.last, de4kDead.id, reason: 'no seeders: not fit');
    expect(bestCandidate(ranked)!.candidate.id, de4kWeb.id);
  });

  test('no German at all: English first, not French', () {
    final ranked = rankCandidates(<SourceCandidate>[fr, en1080, en4k], _de);
    expect(ranked.first.candidate.id, en4k.id);
  });

  test('Best match puts the auto-pick first; other sorts do not', () {
    final ranked = rankCandidates(all, _de);
    final pinned =
        applySourceFilter(ranked, const SourceFilter(), autoPickId: de1080.id);
    expect(pinned.first.candidate.id, de1080.id);
    expect(pinned, hasLength(ranked.length));
    final bySize = applySourceFilter(
        ranked, const SourceFilter(sort: SourceSort.size),
        autoPickId: de1080.id);
    expect(bySize.first.candidate.id, isNot(de1080.id));
  });

  group('source list', () {
    setUpAll(() async {
      dotenv.testLoad(
          fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
      await loadTestFonts();
    });
    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await EasyLocalization.ensureInitialized();
    });
    tearDown(() {
      DesignHost.apply(AppDesign.classic);
      AppLanguage.current = 'en';
    });

    testWidgets('source_list_german_pick', (tester) async {
      tester.view.physicalSize = const Size(412 * 2, 900 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      AppLanguage.current = 'de';
      SourceChoice? chosen;
      await tester.pumpWidget(testApp(
          AppDesign.netflix,
          Scaffold(
            backgroundColor: Colors.black,
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SourceChooser(
                initial:
                    GatherSnapshot(all, const <JobStatus>[], complete: true),
                prefs: _de,
                title: 'Dune: Part Two (2024)',
                startInList: true,
                runtime: const Duration(minutes: 166),
                onChoice: (c) => chosen = c,
              ),
            ),
          ),
          locale: const Locale('de')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final rows = tester
          .widgetList(find.byWidgetPredicate((w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('cand-')))
          .map((w) => (w.key! as ValueKey<String>).value)
          .toList();
      expect(rows.first, 'cand-${de4kWeb.id}');
      await _shot(tester, 'source_list_german_pick');
      await tester.tap(find.byKey(ValueKey<String>('cand-${de4kWeb.id}')));
      await tester.pumpAndSettle();
      expect(chosen?.chosen?.candidate.id, de4kWeb.id);
    });
  });
}
