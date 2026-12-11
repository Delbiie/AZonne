// 4.5.0 item 7: time to the source decision and to the player hand-off,
// before (4.4.1 rules) and after, replaying recorded answer times
// (fixtures/search_recording.json) on fake time through the real gatherer,
// ranking and decision code.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/source_search.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flutter_test/flutter_test.dart';

final _rec = jsonDecode(
        File('test/pro450/fixtures/search_recording.json').readAsStringSync())
    as Map<String, dynamic>;
var _n = 0;

List<SourceCandidate> _answer(Map<String, dynamic> s) {
  final key = s['key'] as String;
  if (s['builtIn'] case final List<dynamic> q) {
    final code = key.split(':').last;
    return <SourceCandidate>[
      SourceCandidate.builtIn(
        VideoProvider(codeName: code, fullName: code, content: 'all'),
        ProviderLoadResult(success: true, videoLinks: <RegularVideoLinks>[
          for (final x in q)
            RegularVideoLinks(
                url: 'https://$code/$x.m3u8',
                quality: x == 'auto' ? null : x,
                isM3U8: s['hls'] == true),
        ]),
      ),
    ];
  }
  return <SourceCandidate>[
    for (final t in (s['addon'] as List).cast<String>())
      SourceCandidate.addon(StremioStream(
        name: 'Torrents',
        title: t,
        infoHash: (_n++).toRadixString(16).padLeft(40, '0'),
        addonName: 'Torrents',
      )),
  ];
}

List<SourceJob> _jobs(Map<String, dynamic> sc, {required Duration imdbWait}) =>
    <SourceJob>[
      for (final s in (sc['sources'] as List).cast<Map<String, dynamic>>())
        SourceJob(
          key: s['key'] as String,
          name: s['key'] as String,
          isAddon: (s['key'] as String).startsWith('addon:'),
          fetch: () async {
            if ((s['key'] as String).startsWith('addon:')) {
              await Future<void>.delayed(imdbWait);
            }
            final ms = s['ms'] as int?;
            if (ms == null) return Completer<List<SourceCandidate>>().future;
            await Future<void>.delayed(Duration(milliseconds: ms));
            return _answer(s);
          },
        ),
    ];

class Run {
  Run(this.decision, this.handoff, this.pick, this.reason);
  final Duration decision;
  final Duration handoff;
  final String pick;
  final String reason;
}

const countdown = Duration(seconds: 5);

/// [after]: 4.5.0 rules; [dwell]: how long the details page was open
/// before Play (the prefetch head start), 0 = Play from elsewhere.
Run simulate(Map<String, dynamic> sc,
    {required bool after, Duration dwell = Duration.zero}) {
  late Run out;
  fakeAsync((fa) {
    AppLanguage.current = sc['app'] as String;
    final prefs = RankingPrefs(
      preferredLanguages: preferredAudioLanguages(sc['app'] as String),
      originalLanguage: sc['original'] as String,
      allowTorrents: true,
    );
    final providerList = Duration(milliseconds: _rec['providerList'] as int);
    final imdb = Duration(milliseconds: _rec['imdbLookup'] as int);
    final subsTime = Duration(milliseconds: _rec['subtitles'] as int);
    // Play is pressed at t = dwell; the details page opened at t = 0.
    final play = dwell;
    var t0 = Duration.zero;
    SourceGatherer? g;
    Duration? subsReady;
    void start() {
      g = SourceGatherer(_jobs(sc, imdbWait: imdb),
          timeout: Duration(seconds: after ? 8 : 15),
          softTimeout: after ? const Duration(seconds: 4) : null);
      unawaited(g!.run());
      subsReady = fa.elapsed + imdb + subsTime;
    }

    // Before: nothing until Play, then the provider list, then the search.
    // After: the details page fetches the list and starts the search.
    if (after) {
      fa.elapse(providerList);
      start();
    } else {
      fa.elapse(play);
      fa.elapse(providerList);
      start();
    }
    if (fa.elapsed < play) fa.elapse(play - fa.elapsed);
    t0 = play;
    Duration? decided;
    var reason = '';
    RankedCandidate? pick;
    void check() {
      if (decided != null) return;
      final snap = g!.snapshot;
      final ranked = rankCandidates(snap.candidates, prefs);
      final best = bestCandidate(ranked);
      if (after) {
        final r = decideSearch(snap, best, prefs, upgradeLater: true);
        if (r == SearchReason.wait) return;
        reason = r.name;
      } else {
        if (!snap.complete) return;
        reason = 'complete';
      }
      decided = fa.elapsed;
      pick = best;
    }

    for (var i = 0; i < 400 && decided == null; i++) {
      check();
      if (decided == null) fa.elapse(const Duration(milliseconds: 50));
    }
    // The countdown, then the player waits for add-on subtitles.
    var handoff = decided! + countdown;
    final subsWait =
        after ? const Duration(milliseconds: 1500) : const Duration(seconds: 4);
    final ready = subsReady!;
    if (ready > handoff) {
      final wait = ready - handoff;
      handoff += wait < subsWait ? wait : subsWait;
    }
    final c = pick!.candidate;
    out = Run(decided! - t0, handoff - t0,
        '${c.origin.name} ${c.label} ${c.detail.split('\n').first}', reason);
    g!.cancel();
    fa.flushTimers(flushPeriodicTimers: false);
  });
  return out;
}

String _s(Duration d) => (d.inMilliseconds / 1000).toStringAsFixed(2);

void main() {
  tearDown(() => AppLanguage.current = 'en');

  test('decision and hand-off before/after for every recorded scenario', () {
    final rows = <String>[
      '| scenario | before: decide / hand-off | after cold | after, 3 s on details | after pick |',
      '|---|---|---|---|---|',
    ];
    for (final sc in (_rec['scenarios'] as List).cast<Map<String, dynamic>>()) {
      final before = simulate(sc, after: false);
      final cold = simulate(sc, after: true);
      final warm = simulate(sc, after: true, dwell: const Duration(seconds: 3));
      rows.add('| ${sc['id']} | ${_s(before.decision)} / ${_s(before.handoff)}'
          ' s | ${_s(cold.decision)} / ${_s(cold.handoff)} s (${cold.reason})'
          ' | ${_s(warm.decision)} / ${_s(warm.handoff)} s | ${cold.pick} |');
      expect(cold.decision, lessThan(before.decision), reason: '${sc['id']}');
      expect(warm.handoff, lessThanOrEqualTo(cold.handoff));
      // 5.1.0: when the best stream so far is not in the app language the
      // chooser waits for the stream add-ons (where the dubs come from)
      // instead of giving up at the 4 s soft deadline, so a German start is
      // never missed. The wait stays bounded by the gatherer's 8 s hard
      // limit; a first-language pick still decides at once.
      final bound = cold.reason == 'good'
          ? const Duration(milliseconds: 4400)
          : const Duration(milliseconds: 8100);
      expect(cold.decision, lessThanOrEqualTo(bound),
          reason: '${sc['id']} (${cold.reason})');
    }
    final table = rows.join('\n');
    // ignore: avoid_print
    print(table);
    // Written into the (ignored) build folder, so the report also works on
    // Windows and Linux checkouts alike.
    final report = File('build/450-search-timings.md')
      ..parent.createSync(recursive: true);
    report.writeAsStringSync(
        '# 4.5.0 search timings (recorded answer times, fake clock)\n\n'
        'decide = Play pressed to source chosen; hand-off = to the player '
        'opening, with the default 5 s countdown and the subtitle wait.\n\n'
        '$table\n');
  });

  test('German app waits for the German torrent, not the English 4K', () {
    final sc = (_rec['scenarios'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((s) => s['id'] == 'de_app_german_torrent');
    final r = simulate(sc, after: true);
    expect(r.reason, 'good');
    expect(r.pick, contains('German'));
    expect(r.decision.inMilliseconds, inInclusiveRange(2900, 3000));
  });

  test('nothing in the app language: decided when the add-ons are in', () {
    final sc = (_rec['scenarios'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((s) => s['id'] == 'de_app_no_german');
    final r = simulate(sc, after: true);
    // 5.1.0: the 4 s soft deadline no longer ends the search while stream
    // add-ons are still answering (the last one lands at ~6.8 s, the hard
    // limit is 8 s); the pick is then the best English stream.
    expect(r.reason, 'soft');
    expect(r.decision.inMilliseconds, inInclusiveRange(7100, 7250));
    expect(r.pick, isNot(contains('German')));
  });
}
