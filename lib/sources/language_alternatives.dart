/// AZonne 4.5.1 item 3: the player's Language sheet offers, next to
/// the playing stream's own audio tracks, the best source found for each
/// other audio language, so a stream with a single (wrong) soundtrack can be
/// swapped for one in the wanted language at the same spot.
library;

import 'language_policy.dart';
import 'source_candidate.dart';
import 'source_ranking.dart';

/// The best source in one audio language.
class LanguageAlternative {
  const LanguageAlternative({
    required this.language,
    required this.candidate,
  });

  /// ISO 639-1 code ("de", "en").
  final String language;
  final SourceCandidate candidate;
}

/// The languages a source is tagged with, normalised. Untagged sources are
/// left out of the alternatives (their language is unknown).
Set<String> candidateLanguages(SourceCandidate c) => <String>{
      for (final l in c.quality.languages)
        if (normalizeLanguage(l) case final code?) code,
    };

/// One entry per audio language on offer, other than the languages of
/// [current] (an untagged [current] counts as [originalLanguage]): the first fit source of that language in [ranked] order (the
/// list is ranked best first), else its first source at all. Ordered by
/// [order] (remembered, app language, English), then by how many sources
/// carry the language.
List<LanguageAlternative> languageAlternatives(
  List<RankedCandidate> ranked,
  SourceCandidate current, {
  Set<String> failed = const <String>{},
  List<String> order = const <String>[],
  String? originalLanguage,
  int max = 8,
}) {
  // An untagged stream most likely carries the title's original language,
  // as the ranking assumes; that one is not offered as "another" language.
  final own = candidateLanguages(current);
  final original = normalizeLanguage(originalLanguage);
  if (own.isEmpty && original != null) own.add(original);
  final best = <String, RankedCandidate>{};
  final count = <String, int>{};
  for (final r in ranked) {
    final c = r.candidate;
    if (c.id == current.id || failed.contains(c.id)) continue;
    for (final l in candidateLanguages(c)) {
      if (own.contains(l)) continue;
      count[l] = (count[l] ?? 0) + 1;
      final had = best[l];
      if (had == null || (!had.autoPlayable && r.autoPlayable)) best[l] = r;
    }
  }
  int rank(String l) {
    final i = order.indexOf(l);
    return i < 0 ? order.length : i;
  }

  final langs = best.keys.toList()
    ..sort((a, b) {
      final o = rank(a).compareTo(rank(b));
      if (o != 0) return o;
      final n = (count[b] ?? 0).compareTo(count[a] ?? 0);
      return n != 0 ? n : a.compareTo(b);
    });
  return <LanguageAlternative>[
    for (final l in langs.take(max))
      LanguageAlternative(language: l, candidate: best[l]!.candidate),
  ];
}
