import '../torrent/video_file_failsafe.dart';
import 'source_candidate.dart';
import 'source_ranking.dart';

final RegExp _nonVideoTail = RegExp(
  r'\.(exe|scr|lnk|bat|cmd|com|msi|vbs|vbe|js|jse|ps1|pif|hta|jar|apk|cpl|wsf|reg|dll|'
  r'rar|zip|7z|iso|img|bin|r\d\d|tar|gz|txt|nfo|srt|sub|idx|ass|ssa|part|!qb)$',
  caseSensitive: false,
);

final RegExp _sampleOnlyFile = RegExp(
  r'(^|[\\/_.\-\s])(sample|trailer|teaser)([._\-\s]|$)',
  caseSensitive: false,
);

final RegExp _seasonPackHint = RegExp(
  r'(?:complete(?:\s+series|\s+season)?|season\s+\d+|staffel\s+\d+|'
  r'\bs\d{1,2}\b(?!\s*[ex]))',
  caseSensitive: false,
);

/// Pre-ranking stream identity and payload safety check. Returns a [Demotion]
/// when the stream explicitly carries a non-video/archive/sample file or a
/// conflicting episode/season for a series request, or null when clean.
Demotion? inspectStreamIdentity(SourceCandidate c, RankingPrefs prefs) {
  final s = c.stream;
  if (s == null) return null;

  final fileName = (s.fileName ?? '').trim();
  if (fileName.isNotEmpty) {
    final base = fileName.split(RegExp(r'[\\/]')).last;
    if (_nonVideoTail.hasMatch(base)) {
      return Demotion.unplayable;
    }
    final stem = base.replaceFirst(RegExp(r'\.[^.]+$'), '');
    if (_sampleOnlyFile.hasMatch(stem) &&
        (s.videoSize == null || s.videoSize! < 120 * 1024 * 1024)) {
      return Demotion.unplayable;
    }
  }

  final expSeason = prefs.expectedSeason;
  final expEpisode = prefs.expectedEpisode;
  if (expSeason != null && expEpisode != null) {
    final texts = <String>[
      if (fileName.isNotEmpty) fileName,
      if ((s.title ?? '').isNotEmpty) s.title!,
      if ((s.description ?? '').isNotEmpty) s.description!,
    ];
    for (final text in texts) {
      final eps = episodesIn(text);
      if (eps.isEmpty) continue;
      final folderSeason = seasonOfPath(text);
      final matchesExpected = eps.any((pair) {
        final (epS, epE) = pair;
        if (epE != expEpisode) return false;
        final resolvedSeason = epS ?? folderSeason;
        return resolvedSeason == null || resolvedSeason == expSeason;
      });
      if (!matchesExpected) {
        // Season/complete packs explicitly labelled for the season may list a
        // pack title without listing every episode, though if explicit single
        // episode markers disagree and no pack hint applies, demote.
        if (!_seasonPackHint.hasMatch(text) || eps.length == 1) {
          return Demotion.wrongEpisode;
        }
      }
    }
  }

  return null;
}
