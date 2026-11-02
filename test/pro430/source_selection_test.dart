import 'dart:convert';

import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/smart_play.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/ui/source_selection_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

SourceCandidate _direct(String addon, String title) =>
    SourceCandidate.addon(StremioStream(
        name: addon,
        title: title,
        url: 'https://$addon/$title',
        addonName: addon));

SourceCandidate _debrid(String addon, String title) =>
    SourceCandidate.addon(StremioStream(
        name: '[RD+] $addon',
        title: title,
        url: 'https://rd/$title',
        addonName: addon));

SourceCandidate _torrent(String addon, String title) =>
    SourceCandidate.addon(StremioStream(
        name: addon,
        title: '$title\n👤 50',
        infoHash: 'a' * 40,
        addonName: addon));

SourceJob _job(String key, List<SourceCandidate> out) =>
    SourceJob(key: key, name: key, fetch: () async => out, isAddon: true);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('candidates know their kind of link', () {
    expect(_direct('a', '1080p').sourceType, SourceType.direct);
    expect(_debrid('a', '1080p').sourceType, SourceType.debrid);
    expect(_torrent('a', '1080p').sourceType, SourceType.torrent);
  });

  test('the gatherer tags each candidate with its source key', () async {
    final g = SourceGatherer(<SourceJob>[
      _job('addon:one', <SourceCandidate>[_direct('One', '1080p')]),
      _job('addon:two', <SourceCandidate>[_direct('Two', '720p')]),
    ]);
    final snap = await g.run();
    expect(snap.candidates.map((c) => c.sourceKey),
        <String>['addon:one', 'addon:two']);
  });

  test('sources off for search are not asked', () {
    final p = PlaybackPrefs()..searchOff = <String>{'addon:two'};
    final jobs = selectJobs(<SourceJob>[
      _job('addon:one', const <SourceCandidate>[]),
      _job('addon:two', const <SourceCandidate>[]),
      _job('builtin:x', const <SourceCandidate>[]),
    ], p);
    expect(jobs.map((j) => j.key), <String>['addon:one', 'builtin:x']);
  });

  test('kind toggles and auto-play exclusions demote, never hide', () {
    final best = _direct('One', '2160p')..sourceKey = 'addon:one';
    final other = _direct('Two', '720p')..sourceKey = 'addon:two';
    final debrid = _debrid('Three', '1080p')..sourceKey = 'addon:three';
    final all = <SourceCandidate>[best, other, debrid];

    var ranked = rankCandidates(
        all, const RankingPrefs(autoPlayOff: <String>{'addon:one'}));
    expect(ranked.firstWhere((r) => r.candidate == best).demotion,
        Demotion.manualOnly);
    // The 4K one stays in the list but auto-play takes the next best.
    expect(bestCandidate(ranked)!.candidate, debrid);
    expect(
        fallbackOrder(ranked).map((r) => r.candidate), isNot(contains(best)));

    ranked = rankCandidates(all, const RankingPrefs(allowDebrid: false));
    expect(ranked.firstWhere((r) => r.candidate == debrid).demotion,
        Demotion.typeOff);
    expect(bestCandidate(ranked)!.candidate, best);

    ranked = rankCandidates(all, const RankingPrefs(allowDirect: false));
    expect(bestCandidate(ranked)!.candidate, debrid);
    expect(ranked, hasLength(3));
  });

  test('selection settings persist', () async {
    final p = PlaybackPrefs();
    await p.load();
    await p.update((p) {
      p.allowDebrid = false;
      p.searchOff.add('builtin:slow');
      p.autoPlayOff.add('addon:cam');
    });
    await p.noteSources(<String, String>{'builtin:slow': 'Slow server'});
    final again = PlaybackPrefs();
    await again.load();
    expect(again.allowDebrid, isFalse);
    expect(again.allowDirect, isTrue);
    expect(again.searchOff, <String>{'builtin:slow'});
    expect(again.autoPlayOff, <String>{'addon:cam'});
    expect(again.seenSources['builtin:slow'], 'Slow server');
  });

  testWidgets('the screen lists add-ons and servers and toggles them',
      (tester) async {
    final p = PlaybackPrefs();
    final store = AddonStore(MemoryAddonStorage());
    await tester.runAsync(() async {
      await p.load();
      await p.noteSources(<String, String>{'builtin:vix': 'VixSrc'});
      await store.load();
      await store.installJson(<String, dynamic>{
        'id': 'org.test.streams',
        'name': 'Test Streams',
        'version': '1.0.0',
        'resources': <String>['stream'],
        'types': <String>['movie'],
        'idPrefixes': <String>['tt'],
        'catalogs': <Object>[],
      }, url: 'https://example.com/manifest.json');
    });
    await tester.runAsync(loadTestFonts);
    phoneView(tester);
    await tester
        .pumpWidget(testApp(SourceSelectionScreen(prefs: p, store: store)));
    expect(find.text('Test Streams'), findsOneWidget);
    expect(find.text('VixSrc'), findsOneWidget);

    await tester.runAsync(() async {
      await tester
          .tap(find.byKey(const ValueKey('auto-addon:org.test.streams')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump();
    expect(p.autoPlayOff, <String>{'addon:org.test.streams'});

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('search-builtin:vix')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump();
    expect(p.searchOff, <String>{'builtin:vix'});
    // Auto-play follows search: a source not searched can't be auto-played.
    final auto =
        tester.widget<Switch>(find.byKey(const ValueKey('auto-builtin:vix')));
    expect(auto.value, isFalse);
    expect(auto.onChanged, isNull);
    await tester.pumpAndSettle();
    await shot430('item5_source_selection');
    final raw = await tester.runAsync(() async =>
        (await SharedPreferences.getInstance()).getString('fqpro_playback_v1'));
    final saved = jsonDecode(raw!) as Map;
    expect(saved['searchOff'], <String>['builtin:vix']);
  });
}
