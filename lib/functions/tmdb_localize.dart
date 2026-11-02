// 4.6.1: TMDB text in the app language, English per field when TMDB has no
// translation (it returns "" for a missing overview/tagline and a generic
// "Folge 5" for a missing episode name).
import '../l10n/tx.dart';
import '../models/tv.dart';

/// The TMDB language for the app-language setting (not the device locale).
String tmdbLanguage(String appLanguage) {
  final l = appLanguage.trim();
  if (l.isEmpty) return 'en-US';
  if (l.contains('-')) return l;
  return switch (l.toLowerCase()) {
    'en' => 'en-US',
    'de' => 'de-DE',
    'es' => 'es-ES',
    'ar' => 'ar-SA',
    'hi' => 'hi-IN',
    'fr' => 'fr-FR',
    'it' => 'it-IT',
    _ => l,
  };
}

bool isEnglish(String language) => language.toLowerCase().startsWith('en');

bool _blank(Object? v) => v == null || (v is String && v.trim().isEmpty);

/// A placeholder episode name TMDB uses when the title isn't translated.
bool isGenericEpisodeName(String? name) =>
    name == null ||
    name.trim().isEmpty ||
    RegExp(r'^(Folge|Episode|Episodio|Épisode|Episódio|Aflevering|Odcinek|Avsnitt|Jakso|Epizoda|Bölüm)\s*\d+$',
            caseSensitive: false)
        .hasMatch(name.trim());

/// Fills empty text fields of a TMDB details response (movie, series or
/// season, requested with `append_to_response=translations`) from the
/// English translation. Untouched when there are no translations.
Map<String, dynamic> applyEnglishFallback(Map<String, dynamic> json) {
  final t = json['translations'];
  final list = t is Map ? t['translations'] : null;
  if (list is! List) return json;
  Map? english;
  for (final e in list) {
    if (e is! Map || e['iso_639_1'] != 'en') continue;
    if (english == null || e['iso_3166_1'] == 'US') english = e;
  }
  final data = english?['data'];
  if (data is! Map) return json;
  for (final field in const <String>['overview', 'tagline', 'title', 'name']) {
    if (!json.containsKey(field)) continue;
    if (_blank(json[field]) && !_blank(data[field])) json[field] = data[field];
  }
  return json;
}

/// Per episode (matched by number): an empty overview or a placeholder name
/// in the app language is taken from the English season.
List<EpisodeList> mergeEpisodeFallback(
    List<EpisodeList> primary, List<EpisodeList> english) {
  final byNumber = <int, EpisodeList>{
    for (final e in english)
      if (e.episodeNumber != null) e.episodeNumber!: e,
  };
  for (final e in primary) {
    final en = byNumber[e.episodeNumber];
    if (en == null) continue;
    if (_blank(e.overview) && !_blank(en.overview)) e.overview = en.overview;
    if (isGenericEpisodeName(e.name) && !isGenericEpisodeName(en.name)) {
      e.name = en.name;
    }
  }
  return primary;
}

/// Whether any episode lacks text in the app language.
bool needsEpisodeFallback(List<EpisodeList> episodes) =>
    episodes.any((e) => _blank(e.overview) || isGenericEpisodeName(e.name));

/// The text to show: the app-language one, else the fallback.
String pickText(String? localized, String? fallback) =>
    !_blank(localized) ? localized!.trim() : (fallback ?? '').trim();

/// TMDB's production status ("Released", "Returning Series", …) in the app
/// language. TMDB sends it in English whatever the request language (4.7.1).
String? tmdbStatusLabel(String? status) {
  if (status == null || status.trim().isEmpty) return status;
  return switch (status.trim()) {
    'Released' => tx('Released'),
    'Rumored' => tx('Rumored'),
    'Planned' => tx('Planned'),
    'In Production' => tx('In Production'),
    'Post Production' => tx('Post Production'),
    'Canceled' || 'Cancelled' => tx('Canceled'),
    'Returning Series' => tx('Returning Series'),
    'Ended' => tx('Ended'),
    'Pilot' => tx('Pilot'),
    final other => other,
  };
}
