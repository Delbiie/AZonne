/// Sorting and filtering for the full source list ("Choose another").
library;

import '../l10n/tx.dart';

import 'bitrate.dart';
import 'source_candidate.dart';
import 'source_ranking.dart';
import 'stream_quality.dart';

enum SourceSort {
  best,
  quality,
  size,
  bitrate,
  seeders,
  addon;

  /// In the app language (the chooser's sort menu and chip).
  String get label => switch (this) {
        best => tx('Best match'),
        quality => tx('Quality'),
        size => tx('Size'),
        bitrate => tx('Bitrate'),
        seeders => tx('Seeders'),
        addon => tx('Add-on'),
      };
}

/// Resolution buckets used by the quality filter.
enum ResBucket {
  uhd('4K'),
  fhd('1080p'),
  hd('720p'),
  sd('SD');

  const ResBucket(this.label);
  final String label;

  static ResBucket of(SourceCandidate c) {
    final h = c.quality.height ?? (c.adaptive ? 1080 : 0);
    if (h >= 2160) return uhd;
    if (h >= 1080) return fhd;
    if (h >= 720) return hd;
    return sd;
  }
}

/// HDR as the filter sees it.
enum HdrKind {
  dv('Dolby Vision'),
  hdr10Plus('HDR10+'),
  hdr('HDR'),
  sdr('SDR');

  const HdrKind(this.label);
  final String label;

  static Set<HdrKind> of(StreamQuality q) => <HdrKind>{
        if (q.dolbyVision) dv,
        if (q.hdr10Plus) hdr10Plus,
        if (q.hdr) hdr,
        if (!q.anyHdr) sdr,
      };
}

class SourceFilter {
  const SourceFilter({
    this.res = const <ResBucket>{},
    this.hdr = const <HdrKind>{},
    this.codecs = const <VideoCodec>{},
    this.audio = const <String>{},
    this.languages = const <String>{},
    this.addons = const <String>{},
    this.types = const <SourceType>{},
    this.sort = SourceSort.best,
  });

  /// Empty set: any.
  final Set<ResBucket> res;
  final Set<HdrKind> hdr;
  final Set<VideoCodec> codecs;
  final Set<String> audio;
  final Set<String> languages;
  final Set<String> addons;
  final Set<SourceType> types;
  final SourceSort sort;

  int get activeCount => <bool>[
        res.isNotEmpty,
        hdr.isNotEmpty,
        codecs.isNotEmpty,
        audio.isNotEmpty,
        languages.isNotEmpty,
        addons.isNotEmpty,
        types.isNotEmpty,
      ].where((b) => b).length;

  SourceFilter copyWith({
    Set<ResBucket>? res,
    Set<HdrKind>? hdr,
    Set<VideoCodec>? codecs,
    Set<String>? audio,
    Set<String>? languages,
    Set<String>? addons,
    Set<SourceType>? types,
    SourceSort? sort,
  }) =>
      SourceFilter(
        res: res ?? this.res,
        hdr: hdr ?? this.hdr,
        codecs: codecs ?? this.codecs,
        audio: audio ?? this.audio,
        languages: languages ?? this.languages,
        addons: addons ?? this.addons,
        types: types ?? this.types,
        sort: sort ?? this.sort,
      );

  SourceFilter cleared() => SourceFilter(sort: sort);

  bool matches(SourceCandidate c) {
    final q = c.quality;
    if (res.isNotEmpty && !res.contains(ResBucket.of(c))) return false;
    if (hdr.isNotEmpty && HdrKind.of(q).intersection(hdr).isEmpty) {
      return false;
    }
    if (codecs.isNotEmpty && !codecs.contains(q.codec)) return false;
    if (audio.isNotEmpty && !audio.contains(q.audio)) return false;
    if (languages.isNotEmpty && q.languages.intersection(languages).isEmpty) {
      return false;
    }
    if (addons.isNotEmpty && !addons.contains(c.originName)) return false;
    if (types.isNotEmpty && !types.contains(c.sourceType)) return false;
    return true;
  }
}

/// Toggles [v] in [s] (a new set).
Set<T> toggled<T>(Set<T> s, T v) =>
    s.contains(v) ? (<T>{...s}..remove(v)) : <T>{...s, v};

/// Filters and sorts; [SourceSort.best] keeps the ranking's order. Every
/// other sort is a stable re-sort that keeps unfit streams after fit ones.
List<RankedCandidate> applySourceFilter(
  List<RankedCandidate> ranked,
  SourceFilter f, {
  Duration? runtime,
  String? autoPickId,
}) {
  final out = <(int, RankedCandidate)>[
    for (var i = 0; i < ranked.length; i++)
      if (f.matches(ranked[i].candidate)) (i, ranked[i]),
  ];
  if (f.sort == SourceSort.best) {
    // 4.5.1 item 7: "Best match" starts with the stream auto-play takes
    // (smartBest can skip a higher-ranked one that would buffer), so the
    // list and the auto-pick never disagree about which is first.
    final list = [for (final e in out) e.$2];
    final i = autoPickId == null
        ? -1
        : list.indexWhere((r) => r.candidate.id == autoPickId);
    if (i > 0) list.insert(0, list.removeAt(i));
    return list;
  }
  int key(RankedCandidate r) => switch (f.sort) {
        SourceSort.quality => r.effectiveHeight * 10 +
            (r.candidate.quality.dolbyVision ? 3 : 0) +
            (r.candidate.quality.anyHdr ? 2 : 0) +
            (r.candidate.quality.source == ReleaseSource.remux ? 1 : 0),
        SourceSort.size => r.candidate.quality.sizeBytes ?? -1,
        SourceSort.bitrate =>
          estimateBitrate(r.candidate, runtime: runtime).kbps,
        SourceSort.seeders =>
          r.candidate.isTorrent ? (r.candidate.quality.seeders ?? 0) : -1,
        _ => 0,
      };
  out.sort((a, b) {
    if (a.$2.autoPlayable != b.$2.autoPlayable) {
      return a.$2.autoPlayable ? -1 : 1;
    }
    if (f.sort == SourceSort.addon) {
      final r = a.$2.candidate.originName
          .toLowerCase()
          .compareTo(b.$2.candidate.originName.toLowerCase());
      if (r != 0) return r;
    } else {
      final r = key(b.$2).compareTo(key(a.$2));
      if (r != 0) return r;
    }
    return a.$1.compareTo(b.$1);
  });
  return [for (final e in out) e.$2];
}

/// What the list holds, for the filter chips (only values present, with
/// counts, in a stable order).
class SourceFacets {
  SourceFacets(Iterable<RankedCandidate> ranked) {
    for (final r in ranked) {
      final c = r.candidate;
      final q = c.quality;
      _inc(res, ResBucket.of(c));
      for (final h in HdrKind.of(q)) {
        _inc(hdr, h);
      }
      if (q.codec != VideoCodec.unknown) _inc(codecs, q.codec);
      if (q.audio != null) _inc(audio, q.audio!);
      for (final l in q.languages) {
        _inc(languages, l);
      }
      if (c.originName.isNotEmpty) _inc(addons, c.originName);
      _inc(types, c.sourceType);
    }
  }

  final Map<ResBucket, int> res = <ResBucket, int>{};
  final Map<HdrKind, int> hdr = <HdrKind, int>{};
  final Map<VideoCodec, int> codecs = <VideoCodec, int>{};
  final Map<String, int> audio = <String, int>{};
  final Map<String, int> languages = <String, int>{};
  final Map<String, int> addons = <String, int>{};
  final Map<SourceType, int> types = <SourceType, int>{};

  static void _inc<K>(Map<K, int> m, K k) => m[k] = (m[k] ?? 0) + 1;
}

/// Stream languages by name, in the app's language.
Map<String, String> get languageNames => <String, String>{
      'en': tx('English'),
      'es': tx('Spanish'),
      'fr': tx('French'),
      'de': tx('German'),
      'it': tx('Italian'),
      'pt': tx('Portuguese'),
      'ru': tx('Russian'),
      'ja': tx('Japanese'),
      'ko': tx('Korean'),
      'zh': tx('Chinese'),
      'hi': tx('Hindi'),
      'ar': tx('Arabic'),
      'tr': tx('Turkish'),
      'pl': tx('Polish'),
      'nl': tx('Dutch'),
      'uk': tx('Ukrainian'),
      'ta': tx('Tamil'),
      'te': tx('Telugu'),
      'am': tx('Amharic'),
    };

/// [code]'s name in the app's language ("German", "Deutsch"), or the
/// upper-cased code. Used in place of flag emoji, which Windows draws as
/// letter pairs and some Android fonts not at all (4.6.0).
String languageLabel(String code) =>
    languageNames[code.toLowerCase()] ?? code.toUpperCase();

/// The country whose flag stands for each language (where it is most used).
const _flagCountries = <String, String>{
  'en': 'GB',
  'it': 'IT',
  'es': 'ES',
  'fr': 'FR',
  'de': 'DE',
  'pt': 'PT',
  'ru': 'RU',
  'uk': 'UA',
  'ja': 'JP',
  'ko': 'KR',
  'zh': 'CN',
  'hi': 'IN',
  'nl': 'NL',
  'pl': 'PL',
  'tr': 'TR',
  'sv': 'SE',
  'no': 'NO',
  'da': 'DK',
  'fi': 'FI',
  'cs': 'CZ',
  'sk': 'SK',
  'hu': 'HU',
  'ro': 'RO',
  'bg': 'BG',
  'el': 'GR',
  'he': 'IL',
  'ar': 'SA',
  'fa': 'IR',
  'th': 'TH',
  'vi': 'VN',
  'id': 'ID',
  'ms': 'MY',
  'tl': 'PH',
  'hr': 'HR',
  'sr': 'RS',
  'sl': 'SI',
  'lt': 'LT',
  'lv': 'LV',
  'et': 'EE',
  'bn': 'BD',
  'ur': 'PK',
  'ta': 'LK',
  'ka': 'GE',
  'te': 'IN',
  'ml': 'IN',
  'kn': 'IN',
};

/// 4.7.5: the bundled round flag for [code]'s audio
/// (assets/images/language_flags, made by tool/gen_language_flags.py), or
/// null when there is none: callers draw the neutral marker
/// ([neutralFlagAsset]).
String? languageFlagAsset(String code) {
  final cc = _flagCountries[code.toLowerCase()];
  return cc == null
      ? null
      : 'assets/images/language_flags/${cc.toLowerCase()}.svg';
}

/// The neutral marker for an unknown or flagless language.
const neutralFlagAsset = 'assets/images/language_flags/und.svg';

/// A flag emoji for a language code, or the upper-cased code when there is
/// none.
String languageFlag(String code) {
  const countries = _flagCountries;
  final cc = countries[code];
  if (cc == null) return code.toUpperCase();
  return String.fromCharCodes(<int>[
    for (final u in cc.codeUnits) 0x1F1E6 + u - 0x41,
  ]);
}
