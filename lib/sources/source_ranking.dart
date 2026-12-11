import 'audio_evidence.dart';
import 'source_candidate.dart';
import 'stream_identity.dart';
import 'stream_quality.dart';

/// What this device can decode and show, from MediaCodec and the display's
/// HDR capabilities. Unknown (null) means "assume yes".
class DeviceCapabilities {
  const DeviceCapabilities({
    this.hevc,
    this.av1,
    this.vp9,
    this.dolbyVision,
    this.hdr10,
    this.hdr10Plus,
    this.hlg,
    this.maxHeight,
  });

  static const unknown = DeviceCapabilities();

  final bool? hevc;
  final bool? av1;
  final bool? vp9;

  /// A Dolby Vision decoder and a display that shows it.
  final bool? dolbyVision;
  final bool? hdr10;
  final bool? hdr10Plus;
  final bool? hlg;

  /// The tallest video the decoders take (e.g. 2160 or 1080).
  final int? maxHeight;

  factory DeviceCapabilities.fromMap(Map<Object?, Object?> m) {
    bool? b(String k) => m[k] is bool ? m[k] as bool : null;
    return DeviceCapabilities(
      hevc: b('hevc'),
      av1: b('av1'),
      vp9: b('vp9'),
      dolbyVision: b('dolbyVision'),
      hdr10: b('hdr10'),
      hdr10Plus: b('hdr10Plus'),
      hlg: b('hlg'),
      maxHeight: m['maxHeight'] is int ? m['maxHeight'] as int : null,
    );
  }

  /// Whether the decoder can play the stream's video at all. HDR the
  /// screen cannot show still plays (tone-mapped), so it only lowers rank.
  bool decodes(StreamQuality q) {
    if (q.codec == VideoCodec.hevc && hevc == false) return false;
    if (q.codec == VideoCodec.av1 && av1 == false) return false;
    if (q.codec == VideoCodec.vp9 && vp9 == false) return false;
    // Profile 5 DV (no HDR10 base layer) needs a DV decoder; hybrid
    // releases tagged both DV and HDR10 fall back to the base layer.
    if (q.dolbyVision && !q.hdr && !q.hdr10Plus && dolbyVision == false) {
      return false;
    }
    final mh = maxHeight;
    if (mh != null && (q.height ?? 0) > mh) return false;
    return true;
  }

  /// Whether the screen shows the stream's HDR as HDR.
  bool showsHdr(StreamQuality q) {
    if (!q.anyHdr) return true;
    if (q.dolbyVision && dolbyVision == true) return true;
    if (q.hdr10Plus && (hdr10Plus ?? hdr10) == true) return true;
    if (q.hdr || q.hdr10Plus) return hdr10 ?? false;
    return dolbyVision ?? false;
  }
}

class RankingPrefs {
  const RankingPrefs({
    this.maxHeight,
    this.excludeTheatrical = true,
    this.minSeeders = 3,
    this.preferredLanguages = const <String>[],
    this.preferDirect = true,
    this.allowTorrents = true,
    this.allowDirect = true,
    this.allowDebrid = true,
    this.allowUsenet = true,
    this.preferUsenet = true,
    this.preferDebrid = true,
    this.debridCachedOnly = true,
    this.autoPlayOff = const <String>{},
    this.capabilities = DeviceCapabilities.unknown,
    this.originalLanguage,
    this.expectedType,
    this.expectedSeason,
    this.expectedEpisode,
  });

  /// The highest resolution to pick (null: no cap). Streams above it rank
  /// after every stream within it.
  final int? maxHeight;

  /// Leave CAM/TS/TC releases out (they stay in the full list, last).
  final bool excludeTheatrical;

  /// Torrents with fewer known seeders are not auto-picked.
  final int minSeeders;

  /// ISO 639-1 codes, most wanted first.
  final List<String> preferredLanguages;

  /// At equal quality, a direct http/debrid link beats a torrent.
  final bool preferDirect;

  /// Torrent streaming is on (and allowed on this network).
  final bool allowTorrents;

  /// Plain direct links and built-in servers are on.
  final bool allowDirect;

  /// Debrid links are on.
  final bool allowDebrid;

  /// Usenet streams (Easynews, NzbDav, TorBox Usenet ...) are on.
  final bool allowUsenet;

  /// Usenet ranks above every other delivery (even TorBox torrents).
  final bool preferUsenet;

  /// Cached Debrid (TorBox, RD, ...) ranks above direct links and P2P.
  final bool preferDebrid;

  /// Only cached Debrid links are auto-played.
  final bool debridCachedOnly;

  /// Source keys listed but never auto-played.
  final Set<String> autoPlayOff;
  final DeviceCapabilities capabilities;

  /// The title's original language (TMDB, ISO 639-1): what a stream with no
  /// language tags most likely carries (built-in servers, untagged
  /// releases).
  final String? originalLanguage;
  final String? expectedType;
  final int? expectedSeason;
  final int? expectedEpisode;

  RankingPrefs copyWith({
    String? originalLanguage,
    String? expectedType,
    int? expectedSeason,
    int? expectedEpisode,
  }) =>
      RankingPrefs(
        maxHeight: maxHeight,
        excludeTheatrical: excludeTheatrical,
        minSeeders: minSeeders,
        preferredLanguages: preferredLanguages,
        preferDirect: preferDirect,
        allowTorrents: allowTorrents,
        allowDirect: allowDirect,
        allowDebrid: allowDebrid,
        allowUsenet: allowUsenet,
        preferUsenet: preferUsenet,
        preferDebrid: preferDebrid,
        debridCachedOnly: debridCachedOnly,
        autoPlayOff: autoPlayOff,
        capabilities: capabilities,
        originalLanguage: originalLanguage ?? this.originalLanguage,
        expectedType: expectedType ?? this.expectedType,
        expectedSeason: expectedSeason ?? this.expectedSeason,
        expectedEpisode: expectedEpisode ?? this.expectedEpisode,
      );
}

/// Why a candidate is not auto-picked; it still shows in the full list.
enum Demotion {
  none,
  aboveCap,
  hdrNotShown,
  fewSeeders,
  uncachedDebrid,
  theatrical,
  cannotDecode,
  torrentsOff,

  /// Direct or debrid links are turned off in Settings.
  typeOff,

  /// From a source the user keeps out of auto-play: listed, never picked.
  manualOnly,
  wrongEpisode,
  unplayable,
}

class RankedCandidate {
  RankedCandidate(this.candidate, this.demotion, this.effectiveHeight);
  final SourceCandidate candidate;
  final Demotion demotion;
  final int effectiveHeight;

  /// Fit to auto-play.
  bool get autoPlayable =>
      demotion == Demotion.none || demotion == Demotion.hdrNotShown;
}

/// Height used for ordering. Built-in adaptive HLS with no labels sits
/// between 1080p and 720p: it usually tops out at 1080p but cannot be
/// promised.
int effectiveHeight(SourceCandidate c) {
  final h = c.quality.height;
  if (h != null) return h;
  if (c.adaptive) return 1000;
  // Unlabelled add-on streams rank with SD.
  return c.origin == CandidateOrigin.builtIn ? 900 : 400;
}

Demotion demotionOf(SourceCandidate c, RankingPrefs p) {
  if (!c.playable) return Demotion.unplayable;
  final identityDemotion = inspectStreamIdentity(c, p);
  if (identityDemotion != null) return identityDemotion;
  if (c.isUsenet && !p.allowUsenet) return Demotion.typeOff;
  if (c.isTorrent && !c.isNativeDebrid && !p.allowTorrents) {
    return Demotion.torrentsOff;
  }
  if (c.sourceType == SourceType.direct && !p.allowDirect) {
    return Demotion.typeOff;
  }
  if (c.sourceType == SourceType.debrid && !p.allowDebrid) {
    return Demotion.typeOff;
  }
  if (!p.capabilities.decodes(c.quality)) return Demotion.cannotDecode;
  if (p.excludeTheatrical &&
      (c.quality.source.isTheatrical ||
          c.quality.source == ReleaseSource.screener)) {
    return Demotion.theatrical;
  }
  if (c.quality.debrid == DebridCache.uncached &&
      (p.debridCachedOnly || !c.isUsenet)) {
    return Demotion.uncachedDebrid;
  }
  if (c.isTorrent && !c.isDebrid && !c.isUsenet) {
    final s = c.quality.seeders;
    // 4.7.5: German releases often list 1-2 seeders; the minimum hid
    // every one of them behind English. A stream in the app language is
    // only demoted when the add-on claims no seeder at all: the live
    // pre-flight measures the swarm before it plays.
    if (s != null && s < p.minSeeders) {
      final appLang =
          p.preferredLanguages.isEmpty ? null : p.preferredLanguages.first;
      final inAppLang = appLang != null &&
          candidateLanguages(c, p.originalLanguage).contains(appLang);
      // A torrent in the app language keeps its place down to
      // [appLanguageMinSeeders]: the live pre-flight then checks it is
      // fast enough. A single seeder is too fragile to auto-pick.
      if (s < appLanguageMinSeeders || !inAppLang) return Demotion.fewSeeders;
    }
  }
  final cap = p.maxHeight;
  if (cap != null && (c.quality.height ?? 0) > cap) return Demotion.aboveCap;
  final key = c.sourceKey;
  if (key != null && p.autoPlayOff.contains(key)) return Demotion.manualOnly;
  if (c.quality.anyHdr && !p.capabilities.showsHdr(c.quality)) {
    return Demotion.hdrNotShown;
  }
  return Demotion.none;
}

/// Fewest seeders an app-language torrent may have and still be auto-picked
/// ahead of better-seeded streams in another language.
const int appLanguageMinSeeders = 2;

int _demotionRank(Demotion d) => switch (d) {
      Demotion.none || Demotion.hdrNotShown => 0,
      Demotion.manualOnly => 1,
      Demotion.aboveCap => 2,
      Demotion.fewSeeders => 3,
      Demotion.uncachedDebrid => 4,
      Demotion.theatrical => 5,
      Demotion.cannotDecode => 6,
      Demotion.torrentsOff || Demotion.typeOff => 7,
      Demotion.wrongEpisode => 8,
      Demotion.unplayable => 9,
    };

/// The audio languages [c] most likely has: its tags, else the title's
/// original language.
Set<String> candidateLanguages(SourceCandidate c, String? originalLanguage) {
  // 4.7.5 L1: the file's real audio tracks, once it has played, win.
  final proven = AudioEvidence.instance.ofCandidate(c);
  if (proven != null) return proven;
  final langs = c.quality.languages;
  if (langs.isNotEmpty) return langs;
  final o = originalLanguage?.trim().toLowerCase();
  return (o == null || o.isEmpty) ? const <String>{} : <String>{o};
}

/// 0 = the first preferred language, 1 = the second ...; unknown after
/// every preferred one, another known language last.
int languageRankOf(
    SourceCandidate c, List<String> preferred, String? originalLanguage) {
  if (preferred.isEmpty) return 0;
  final langs = candidateLanguages(c, originalLanguage);
  for (var i = 0; i < preferred.length; i++) {
    if (langs.contains(preferred[i])) return i;
  }
  // No language info: most likely the original audio.
  if (langs.isEmpty) return preferred.length;
  return preferred.length + 1;
}

int _sourceRank(ReleaseSource s) => s.index;

/// Seeders a plain torrent needs to stream its bitrate smoothly.
int seedersNeeded(SourceCandidate c, int minSeeders) {
  final h = c.quality.height ?? 0;
  final gb = (c.quality.sizeBytes ?? 0) / (1 << 30);
  var need = h >= 2000
      ? 25
      : h >= 1000
          ? 10
          : 5;
  if (gb >= 40) {
    need += 15;
  } else if (gb >= 15) {
    need += 5;
  }
  return need < minSeeders ? minSeeders : need;
}

/// The built-in preference (4.4.0): AZonne's own streams win when they
/// reach 1080p or more, and over plain torrents short of seeders for their
/// bitrate; else the best torrent/debrid stream does.
/// 0 = built-in at 1080p+, 2 = weak torrent, 1 = everything else.
int _builtInGroupOf(RankedCandidate r, int minSeeders) {
  final c = r.candidate;
  if (c.origin == CandidateOrigin.builtIn && r.effectiveHeight >= 1000) {
    return 0;
  }
  if (c.isTorrent && !c.isDebrid) {
    final s = c.quality.seeders;
    if (s != null && s < seedersNeeded(c, minSeeders)) return 2;
  }
  return 1;
}

/// Delivery tier (lower is better):
///  0 Usenet (direct or via TorBox) when [RankingPrefs.preferUsenet];
///  1 cached Debrid (native TorBox or add-on debrid) when
///    [RankingPrefs.preferDebrid];
///  2 built-in / plain direct / healthy P2P torrent;
///  3 P2P torrent short of seeders for its bitrate.
int deliveryTierOf(SourceCandidate c, RankingPrefs p) {
  if (c.isUsenet && p.preferUsenet) return 0;
  if (c.isDebrid &&
      !c.isUsenet &&
      c.quality.debrid != DebridCache.uncached &&
      p.preferDebrid) {
    return 1;
  }
  if (c.isTorrent && !c.isDebrid && !c.isUsenet) {
    final s = c.quality.seeders;
    if (s != null && s < seedersNeeded(c, p.minSeeders)) return 3;
  }
  return 2;
}

/// Resolution tier: 0 SD/unknown, 1 720p, 2 1080p, 3 1440p, 4 2160p+.
int qualityTier(int height) => height >= 2000
    ? 4
    : height >= 1400
        ? 3
        : height >= 1000
            ? 2
            : height >= 700
                ? 1
                : 0;

/// Sorts best first. Order of keys:
///  1. fit to auto-play (see [Demotion]) - CAM/TS, uncached debrid, too
///     few seeders, above the cap and undecodable go last;
///  2. preferred language (app language, then English; untagged streams
///     count as the title's original language);
///  2b. built-in at 1080p+ first, plain torrents short of seeders last;
///  3. resolution (capped streams compare at the cap);
///  4. direct http/debrid before torrent;
///  5. release source (REMUX > BluRay > WEB-DL > WEBRip > HDTV > DVD);
///  6. HDR the screen shows, then 10-bit;
///  7. torrents: more seeders; direct: cached debrid before plain;
///  8. arrival order.
List<RankedCandidate> rankCandidates(
  Iterable<SourceCandidate> candidates,
  RankingPrefs prefs,
) {
  final ranked = <RankedCandidate>[
    for (final c in candidates)
      RankedCandidate(c, demotionOf(c, prefs), effectiveHeight(c)),
  ];
  // Language beats quality (Winston, 4.5.0): with the app in German a
  // German stream comes first whatever its resolution, then English. Only
  // an unfit match (unplayable, too few seeders, ...) loses, through the
  // demotion key above it.
  int langRank(RankedCandidate r) => languageRankOf(
      r.candidate, prefs.preferredLanguages, prefs.originalLanguage);

  int builtInGroup(RankedCandidate r) => _builtInGroupOf(r, prefs.minSeeders);

  int cmp(RankedCandidate a, RankedCandidate b) {
    // A file on this PC is always first (4.8.0).
    if (a.candidate.isLocal != b.candidate.isLocal) {
      return a.candidate.isLocal ? -1 : 1;
    }
    var r = _demotionRank(a.demotion).compareTo(_demotionRank(b.demotion));
    if (r != 0) return r;
    r = langRank(a).compareTo(langRank(b));
    if (r != 0) return r;
    // HD first, so an SD Usenet/Debrid link never beats an HD stream.
    final hdA = a.effectiveHeight >= 720 ? 0 : 1;
    final hdB = b.effectiveHeight >= 720 ? 0 : 1;
    r = hdA.compareTo(hdB);
    if (r != 0) return r;
    // Usenet > cached Debrid (TorBox) > direct/built-in/torrent > weak torrent.
    final tA = deliveryTierOf(a.candidate, prefs);
    final tB = deliveryTierOf(b.candidate, prefs);
    r = tA.compareTo(tB);
    if (r != 0) return r;
    if (tA == 2) {
      r = builtInGroup(a).compareTo(builtInGroup(b));
      if (r != 0) return r;
    }
    r = b.effectiveHeight.compareTo(a.effectiveHeight);
    if (r != 0) return r;
    if (prefs.preferDirect && a.candidate.isTorrent != b.candidate.isTorrent) {
      return a.candidate.isTorrent ? 1 : -1;
    }
    r = _sourceRank(b.candidate.quality.source)
        .compareTo(_sourceRank(a.candidate.quality.source));
    if (r != 0) return r;
    final ah = a.candidate.quality.anyHdr &&
        prefs.capabilities.showsHdr(a.candidate.quality);
    final bh = b.candidate.quality.anyHdr &&
        prefs.capabilities.showsHdr(b.candidate.quality);
    if (ah != bh) return ah ? -1 : 1;
    if (a.candidate.isTorrent && b.candidate.isTorrent) {
      r = (b.candidate.quality.seeders ?? 0)
          .compareTo(a.candidate.quality.seeders ?? 0);
      if (r != 0) return r;
    } else {
      final ac = a.candidate.quality.debrid == DebridCache.cached;
      final bc = b.candidate.quality.debrid == DebridCache.cached;
      if (ac != bc) return ac ? -1 : 1;
    }
    return a.candidate.order.compareTo(b.candidate.order);
  }

  ranked.sort(cmp);
  return ranked;
}

/// The one to auto-play: the best fit one, else the best one above the
/// quality cap (better than nothing), else null (the user picks).
RankedCandidate? bestCandidate(List<RankedCandidate> ranked) {
  for (final r in ranked) {
    if (r.autoPlayable) return r;
  }
  for (final r in ranked) {
    if (r.demotion == Demotion.aboveCap) return r;
  }
  return null;
}

/// The candidates to try after [failed], in order: fit ones, then above
/// the cap. Never ones the user would not want auto-played.
List<RankedCandidate> fallbackOrder(
  List<RankedCandidate> ranked, {
  Set<String> failed = const <String>{},
}) =>
    <RankedCandidate>[
      for (final r in ranked)
        if (r.autoPlayable && !failed.contains(r.candidate.id)) r,
      for (final r in ranked)
        if (r.demotion == Demotion.aboveCap && !failed.contains(r.candidate.id))
          r,
    ];
