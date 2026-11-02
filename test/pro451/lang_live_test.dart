// Live: which stream the German app auto-picks for popular titles (4.5.1).
// Torrentio (public, default config) + VixSrc built-in, ranked with the
// app in German. Writes /workspace/451-lang-live.md.
@Tags(<String>['live'])
library;

import 'dart:io';

import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/sources/bitrate.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flixquest/video_providers/vixsrc.dart';
import 'package:flutter_test/flutter_test.dart';

class _T {
  const _T(this.name, this.type, this.imdb, this.tmdb, {this.s, this.e});
  final String name, type, imdb;
  final int tmdb;
  final int? s, e;
}

const _titles = <_T>[
  _T('Superman (2025)', 'movie', 'tt5950044', 1061474),
  _T('Dune: Part Two (2024)', 'movie', 'tt15239678', 693134),
  _T('Oppenheimer (2023)', 'movie', 'tt15398776', 872585),
  _T('The Penguin S01E01', 'series', 'tt15435876', 194764, s: 1, e: 1),
  _T('Squid Game S02E01', 'series', 'tt10919420', 93405, s: 2, e: 1),
];

String _first(SourceCandidate c) =>
    (c.stream?.title ?? c.originName).split('\n').first;

String _why(RankedCandidate r, RankingPrefs p) {
  final c = r.candidate;
  final lr = languageRankOf(c, p.preferredLanguages, p.originalLanguage);
  final langs = candidateLanguages(c, p.originalLanguage);
  return 'lang rank $lr (${langs.isEmpty ? 'unknown' : langs.join('+')}), '
      '${r.effectiveHeight}p-eq, ${c.quality.seeders ?? '-'} seeders, '
      '${c.isTorrent ? 'torrent' : c.origin.name}, ${r.demotion.name}';
}

void main() {
  test('German app picks', () async {
    final client = StremioClient(timeout: const Duration(seconds: 20));
    final out = StringBuffer()
      ..writeln('# 4.5.1 language live check (${DateTime.now()} UTC+2)')
      ..writeln()
      ..writeln('App language de -> preferred audio [de, en]. Sources: '
          'Torrentio (public, default config) + VixSrc built-in. Pick = '
          'smartBest(rankCandidates) with an unmeasured network, as the '
          'chooser does on a fresh start; "4.5.0 pick" = the same without '
          'the language guard (the bug).')
      ..writeln();
    var germanPicked = 0, germanOffered = 0;
    for (final t in _titles) {
      final id = t.s == null ? t.imdb : '${t.imdb}:${t.s}:${t.e}';
      final cands = <SourceCandidate>[];
      var order = 0;
      try {
        final streams = await client.streams(
            'https://torrentio.strem.fun', t.type, id,
            addonName: 'Torrentio');
        for (final s in streams) {
          cands.add(SourceCandidate.addon(s, order: order++));
        }
      } catch (e) {
        out.writeln('- Torrentio failed for ${t.name}: $e');
      }
      ProviderLoadResult? v;
      try {
        v = await (t.s == null
                ? VixSrc.loadMovie(t.tmdb)
                : VixSrc.loadEpisode(
                    tvId: t.tmdb, seasonNumber: t.s!, episodeNumber: t.e!))
            .timeout(const Duration(seconds: 20));
        if (v.success) {
          cands.add(SourceCandidate.builtIn(VideoProvider.directVixSrc, v,
              order: order++));
        }
      } catch (_) {}
      final p = RankingPrefs(
        preferredLanguages: preferredAudioLanguages('de'),
        originalLanguage: t.name.startsWith('Squid') ? 'ko' : 'en',
      );
      final ranked = rankCandidates(cands, p);
      final pick = smartBest(ranked, meter: NetworkMeter(), prefs: p);
      final old = smartBest(ranked, meter: NetworkMeter());
      final german = cands.where((c) => c.quality.languages.contains('de'));
      if (german.isNotEmpty) germanOffered++;
      if (pick != null && pick.candidate.quality.languages.contains('de')) {
        germanPicked++;
      }
      out
        ..writeln('## ${t.name} ($id)')
        ..writeln('- streams: ${cands.length} (German-tagged: '
            '${german.length}); VixSrc: ${v?.success == true ? 'yes, audio '
                '${v!.audioLanguages.isEmpty ? 'untagged' : v.audioLanguages.join('/')}' : 'no'}')
        ..writeln('- **pick: ${pick == null ? 'none' : _first(pick.candidate)}** '
            '- ${pick == null ? '' : _why(pick, p)}')
        ..writeln('- 4.5.0 pick: ${old == null ? 'none' : _first(old.candidate)}'
            ' - ${old == null ? '' : _why(old, p)}')
        ..writeln('- top 5 ranked:');
      for (final r in ranked.take(5)) {
        out.writeln('  - ${_first(r.candidate)} - ${_why(r, p)}');
      }
      out.writeln();
    }
    out.writeln('Summary: German stream picked for $germanPicked of '
        '${_titles.length} titles; German offered for $germanOffered.');
    File('/workspace/451-lang-live.md').writeAsStringSync(out.toString());
    // ignore: avoid_print
    print(out);
    expect(germanPicked, germanOffered);
  }, timeout: const Timeout(Duration(minutes: 4)));
}
