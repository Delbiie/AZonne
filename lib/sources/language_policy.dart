// Which audio track to play and whether to show subtitles, from the app's
// language. Pure functions; the player and the source ranking call these.
//
// Rule (Winston, 4.5.0; replaces the 4.4.0 app-language rule):
// - Subtitles are off by default.
// - Audio in English or German (or unknown): no subtitles.
// - Audio in any other language (Japanese anime, Korean, French ...):
//   German subtitles, else English ones. With the app in English the
//   order is English, then German.
// - Where subtitles come from: tracks inside the stream first, then
//   subtitle add-ons, then OpenSubtitles.
// - Audio: within a multi-audio stream the app-language track, else
//   English, else the stream's default.

/// The app's language now (set by SettingsProvider), for code that has no
/// BuildContext (source ranking).
abstract final class AppLanguage {
  static String current = 'en';
}

/// ISO 639-1 for a language name or code ("ger", "deu", "German",
/// "Deutsch", "de-DE", "pt_BR"); null when it isn't one.
String? normalizeLanguage(String? raw) {
  if (raw == null) return null;
  var s = raw.trim().toLowerCase();
  if (s.isEmpty || s == 'und' || s == 'unknown' || s == 'mul' || s == 'zxx') {
    return null;
  }
  // "[ENG]", "(German)", "1. Deutsch": skip leading marks.
  s = s.replaceFirst(RegExp(r'^[^a-zà-ÿа-я]+'), '');
  s = s.split(RegExp(r'[-_ (\[\]).,/|]')).first;
  final named = _names[s];
  if (named != null) return named;
  if (s.length == 2 && RegExp(r'^[a-z]{2}$').hasMatch(s)) {
    return s == 'iw' ? 'he' : s;
  }
  return _three[s];
}

const _three = <String, String>{
  'eng': 'en',
  'ger': 'de',
  'deu': 'de',
  'gsw': 'de',
  'fre': 'fr',
  'fra': 'fr',
  'spa': 'es',
  'ita': 'it',
  'por': 'pt',
  'rus': 'ru',
  'jpn': 'ja',
  'jap': 'ja',
  'kor': 'ko',
  'chi': 'zh',
  'zho': 'zh',
  'cmn': 'zh',
  'yue': 'zh',
  'hin': 'hi',
  'ara': 'ar',
  'dut': 'nl',
  'nld': 'nl',
  'pol': 'pl',
  'tur': 'tr',
  'swe': 'sv',
  'nor': 'no',
  'nob': 'no',
  'dan': 'da',
  'fin': 'fi',
  'cze': 'cs',
  'ces': 'cs',
  'hun': 'hu',
  'gre': 'el',
  'ell': 'el',
  'heb': 'he',
  'tha': 'th',
  'vie': 'vi',
  'ind': 'id',
  'ukr': 'uk',
  'rum': 'ro',
  'ron': 'ro',
  'bul': 'bg',
  'hrv': 'hr',
  'srp': 'sr',
  'slv': 'sl',
  'slo': 'sk',
  'slk': 'sk',
  'per': 'fa',
  'fas': 'fa',
  'tam': 'ta',
  'tel': 'te',
  'mal': 'ml',
  'ben': 'bn',
  'kan': 'kn',
  'lat': 'es',
  'esp': 'es',
};

const _names = <String, String>{
  'english': 'en',
  'englisch': 'en',
  'german': 'de',
  'deutsch': 'de',
  'french': 'fr',
  'français': 'fr',
  'francais': 'fr',
  'spanish': 'es',
  'español': 'es',
  'espanol': 'es',
  'castellano': 'es',
  'latino': 'es',
  'italian': 'it',
  'italiano': 'it',
  'portuguese': 'pt',
  'português': 'pt',
  'russian': 'ru',
  'japanese': 'ja',
  'korean': 'ko',
  'chinese': 'zh',
  'mandarin': 'zh',
  'cantonese': 'zh',
  'hindi': 'hi',
  'arabic': 'ar',
  'dutch': 'nl',
  'polish': 'pl',
  'turkish': 'tr',
  'swedish': 'sv',
  'norwegian': 'no',
  'danish': 'da',
  'finnish': 'fi',
  'czech': 'cs',
  'hungarian': 'hu',
  'greek': 'el',
  'hebrew': 'he',
  'thai': 'th',
  'vietnamese': 'vi',
  'indonesian': 'id',
  'ukrainian': 'uk',
  'romanian': 'ro',
  'persian': 'fa',
  'farsi': 'fa',
  'tamil': 'ta',
  'telugu': 'te',
  'brazilian': 'pt',
};

/// The two-letter codes AZonne recognises (the values of [_names]/[_three]).
final Set<String> _isoCodes = <String>{
  ..._names.values,
  ..._three.values,
};

/// An audio track as the player reports it.
class AudioTrackInfo {
  const AudioTrackInfo(
      {this.language,
      this.label,
      this.isDefault = false,
      this.supported = true});
  final String? language;
  final String? label;
  final bool isDefault;

  /// False when this device cannot decode the track (it is listed, greyed
  /// out, and never picked).
  final bool supported;

  /// The ISO code of the track: its language field, else the first language
  /// token in the label ("DTS-HD MA 5.1 Deutsch", "AC3 (ger)",
  /// "Audio 2 - Deutsch"). Codec and number tokens never count.
  String? get code {
    final direct = normalizeLanguage(language);
    if (direct != null) return direct;
    final raw = label;
    if (raw == null || raw.isEmpty) return null;
    final tokens = raw
        .split(RegExp(r'[^A-Za-z\u00C0-\u024F]+'))
        .where((t) => t.isNotEmpty);
    for (final t in tokens) {
      final lower = t.toLowerCase();
      if (lower.length > 3) {
        // Full language names ("Deutsch", "English", "Español") are how
        // MPV/ffmpeg print most track titles; codec and quality words
        // ("TrueHD", "Atmos", "Master") are not in the name table.
        final named = _names[lower];
        if (named != null) return named;
        continue;
      }
      // Codec/quality fragments ("HD", "MA", "DTS") are two/three letters
      // too: only real ISO codes count.
      if (lower.length == 2 && !_isoCodes.contains(lower)) continue;
      final c = normalizeLanguage(lower);
      if (c != null) return c;
    }
    return null;
  }
}

/// What the stream says about its audio, besides the player's tracks.
class StreamLanguageHints {
  const StreamLanguageHints({
    this.titleLanguages = const <String>{},
    this.multiAudio = false,
    this.hintLanguage,
    this.originalLanguage,
    this.isAnime = false,
    this.evidenceKey,
  });

  /// 4.7.5 L1: where the file's real audio tracks are kept once known
  /// (audio_evidence.dart); null: not kept.
  final String? evidenceKey;

  /// Languages tagged in the release name/description (GER, ENG, 🇩🇪 …).
  final Set<String> titleLanguages;

  /// "MULTi", "DUAL" in the name.
  final bool multiAudio;

  /// A language the add-on states (behaviorHints / a `language` field).
  final String? hintLanguage;

  /// TMDB's original_language, the last resort.
  final String? originalLanguage;

  /// An anime title (Kitsu/MAL ids, an anime catalog, Japanese animation):
  /// Japanese audio when nothing else says otherwise.
  final bool isAnime;

  StreamLanguageHints copyWith({String? originalLanguage, bool? isAnime}) =>
      StreamLanguageHints(
        titleLanguages: titleLanguages,
        multiAudio: multiAudio,
        hintLanguage: hintLanguage,
        originalLanguage: originalLanguage ?? this.originalLanguage,
        isAnime: isAnime ?? this.isAnime,
        evidenceKey: evidenceKey,
      );
}

/// The audio languages to try, best first: the viewer's own pick for this
/// title, the app language, then English.
List<String> audioLanguageOrder(String appLanguage, {String? remembered}) {
  final out = <String>[];
  for (final l in <String?>[remembered, appLanguage, 'en']) {
    final c = normalizeLanguage(l);
    if (c != null && !out.contains(c)) out.add(c);
  }
  return out;
}

/// The audio track to select, deterministically: the first language of
/// [audioLanguageOrder] the stream has (tags as ISO 639-1/2 codes or names:
/// "de", "ger", "deu", "Deutsch", "German", "GER", "English"); within a
/// language not a commentary or audio-description track, then the one the
/// stream marks default, then the first. Null: no such language (the
/// stream's default stays) or fewer than two tracks.
int? pickAudioTrack(List<AudioTrackInfo> tracks, String appLanguage,
    {String? remembered, String? rememberedLabel}) {
  if (tracks.length < 2) return null;
  final wantedLabel = rememberedLabel?.trim().toLowerCase();
  if (wantedLabel != null && wantedLabel.isNotEmpty) {
    for (var i = 0; i < tracks.length; i++) {
      if (tracks[i].supported &&
          (tracks[i].label ?? '').trim().toLowerCase() == wantedLabel) {
        return i;
      }
    }
  }
  int? find(String code) {
    int? hit;
    int? commentary;
    for (var i = 0; i < tracks.length; i++) {
      if (!tracks[i].supported || tracks[i].code != code) continue;
      if (_isCommentary(tracks[i])) {
        commentary ??= i;
        continue;
      }
      if (tracks[i].isDefault) return i;
      hit ??= i;
    }
    return hit ?? commentary;
  }

  for (final code in audioLanguageOrder(appLanguage, remembered: remembered)) {
    final i = find(code);
    if (i != null) return i;
  }
  return null;
}

bool _isCommentary(AudioTrackInfo t) {
  final l = (t.label ?? '').toLowerCase();
  return l.contains('comment') ||
      l.contains('kommentar') ||
      l.contains('audio desc') ||
      l.contains('audiodeskription') ||
      RegExp(r'\bad\b').hasMatch(l);
}

/// The language of the audio that will play, best evidence first:
///  1. the selected player track's tags (ISO 639-1/2, names), then the
///     track the stream marks default, or its only track;
///  2. release-name tags (GER/DEU/ENG/JAP, flags; for a MULTi/DUAL release
///     the app language, else English, when tagged: that track is picked);
///  3. the add-on's stated language;
///  4. TMDB's original language; an anime title with none: Japanese.
/// Null when nothing is known.
String? detectAudioLanguage({
  List<AudioTrackInfo> tracks = const <AudioTrackInfo>[],
  int? selectedTrack,
  StreamLanguageHints hints = const StreamLanguageHints(),
  required String appLanguage,
}) {
  final app = normalizeLanguage(appLanguage) ?? 'en';
  if (selectedTrack != null &&
      selectedTrack >= 0 &&
      selectedTrack < tracks.length) {
    final c = tracks[selectedTrack].code;
    if (c != null) return c;
  }
  if (tracks.isNotEmpty) {
    final d = tracks.where((t) => t.isDefault).map((t) => t.code).nonNulls;
    if (d.isNotEmpty) return d.first;
    if (tracks.length == 1 && tracks.first.code != null) {
      return tracks.first.code;
    }
  }
  final tagged = <String>{
    for (final l in hints.titleLanguages)
      if (normalizeLanguage(l) case final c?) c,
  };
  if (tagged.length == 1 && !hints.multiAudio) return tagged.first;
  if (tagged.isNotEmpty) {
    if (tagged.contains(app)) return app;
    if (tagged.contains('en')) return 'en';
    if (!hints.multiAudio) return tagged.first;
  }
  final hint = normalizeLanguage(hints.hintLanguage);
  if (hint != null) return hint;
  final original = normalizeLanguage(hints.originalLanguage);
  if (original != null) return original;
  return hints.isAnime ? 'ja' : null;
}

/// Where a subtitle comes from; earlier wins.
enum SubtitleOrigin {
  /// Inside the stream (HLS/DASH text tracks).
  embedded,

  /// Shipped with the source by its provider.
  provider,

  /// From a subtitle add-on.
  addon,

  /// Searched online (OpenSubtitles through the scraper).
  openSubtitles,
  other,
}

class SubtitleOffer {
  const SubtitleOffer({
    required this.language,
    required this.origin,
    this.id,
    this.forced = false,
    this.hearingImpaired = false,
  });
  final String? language;
  final SubtitleOrigin origin;

  /// The caller's handle for it (a URL, an index).
  final Object? id;

  /// Forced (signs and foreign parts only) tracks don't count as full
  /// subtitles.
  final bool forced;
  final bool hearingImpaired;

  String? get code => normalizeLanguage(language);
}

class SubtitleDecision {
  const SubtitleDecision._(this.needed, this.language, this.pick);

  /// Subtitles off.
  static const off = SubtitleDecision._(false, null, null);

  /// Whether the audio needs subtitles at all.
  final bool needed;

  /// The language wanted (German, else English).
  final String? language;

  /// The offer to turn on; null when [needed] but none is available yet
  /// (the caller may fetch more: add-ons, OpenSubtitles).
  final SubtitleOffer? pick;

  @override
  String toString() => 'SubtitleDecision(needed: $needed, lang: $language, '
      'pick: ${pick?.origin.name}:${pick?.code})';
}

/// Audio in these needs no subtitles (Winston, 4.5.0).
const subtitleFreeAudio = <String>{'en', 'de'};

/// The languages to look for, in order, when [audioLanguage] plays;
/// empty means no subtitles. English or German audio: none. Unknown audio:
/// none (off rather than guess). Anything else: German, then English (an
/// English app: English, then German).
List<String> wantedSubtitleLanguages({
  required String? audioLanguage,
  required String appLanguage,
}) {
  final audio = normalizeLanguage(audioLanguage);
  if (audio == null || subtitleFreeAudio.contains(audio)) {
    return const <String>[];
  }
  final app = normalizeLanguage(appLanguage) ?? 'en';
  return app == 'en' ? const <String>['en', 'de'] : const <String>['de', 'en'];
}

/// Off unless the audio is neither English nor German; then the best offer
/// in German, else English (see [wantedSubtitleLanguages]); within a
/// language embedded before add-on before OpenSubtitles, full before forced,
/// regular before hearing-impaired.
SubtitleDecision decideSubtitles({
  required String? audioLanguage,
  required String appLanguage,
  List<SubtitleOffer> offers = const <SubtitleOffer>[],
}) {
  final wanted = wantedSubtitleLanguages(
      audioLanguage: audioLanguage, appLanguage: appLanguage);
  if (wanted.isEmpty) return SubtitleDecision.off;
  for (final lang in wanted) {
    final matching = offers.where((o) => o.code == lang && !o.forced).toList()
      ..sort((a, b) {
        final r = a.origin.index.compareTo(b.origin.index);
        if (r != 0) return r;
        return (a.hearingImpaired ? 1 : 0).compareTo(b.hearingImpaired ? 1 : 0);
      });
    if (matching.isNotEmpty) {
      return SubtitleDecision._(true, lang, matching.first);
    }
  }
  return SubtitleDecision._(true, wanted.first, null);
}

/// Audio-language order for auto-play: the app language, then English.
List<String> preferredAudioLanguages(String appLanguage) {
  final app = normalizeLanguage(appLanguage) ?? 'en';
  return <String>[app, if (app != 'en') 'en'];
}

/// Japanese animation by its TMDB genres ("Animation"/"Animation" in German,
/// genre id 16) and production country (JP), or an anime id (kitsu:, mal:,
/// anilist:, anidb:).
bool isAnimeTitle({
  List<String> genres = const <String>[],
  List<String> countries = const <String>[],
  List<String> ids = const <String>[],
}) {
  if (ids.any((i) => RegExp(r'^(kitsu|mal|anilist|anidb):').hasMatch(i))) {
    return true;
  }
  final animated = genres.any((g) {
    final l = g.toLowerCase().trim();
    return l == '16' || l.startsWith('anim') || l == 'anime';
  });
  if (genres.any((g) => g.toLowerCase().trim() == 'anime')) return true;
  return animated &&
      countries.any((c) =>
          c.toUpperCase().trim() == 'JP' || c.toLowerCase().contains('japan'));
}
