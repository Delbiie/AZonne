import '../l10n/tx.dart';
import '../addons/stremio_models.dart';
import '../video_providers/common.dart';
import '../video_providers/names.dart';
import 'language_policy.dart';
import 'stream_quality.dart';
import 'torrent_aggregator.dart'
    show extractInfoHashFromMagnet, normalizeInfoHash;

enum CandidateOrigin { builtIn, addon }

/// How the stream is fetched: a direct http(s)/HLS/DASH link (built-in
/// server, debrid add-on, direct add-on) or a torrent through the
/// on-device engine.
enum CandidateTransport { direct, torrent }

/// What kind of link a candidate is, as the user thinks of it.
enum SourceType {
  usenet,
  debrid,
  direct,
  torrent;

  /// In the app language (the chooser's type filter).
  String get label => switch (this) {
        usenet => 'Usenet',
        debrid => 'Debrid',
        direct => tx('Direct'),
        torrent => 'Torrent',
      };
}

/// One playable choice gathered for the Play button.
class SourceCandidate {
  SourceCandidate._({
    required this.id,
    required this.origin,
    required this.transport,
    required this.originName,
    required this.label,
    required this.detail,
    required this.quality,
    this.provider,
    this.providerResult,
    this.stream,
    this.order = 0,
    this.isLocal = false,
    this.mergedOrigins = const <String>[],
    this.nativeDebridProvider,
    this.nzbUrl,
  });

  /// A built-in AZonne provider's answer: every quality it returned is
  /// one choice in the player, so the candidate is the provider.
  factory SourceCandidate.builtIn(
    VideoProvider provider,
    ProviderLoadResult result, {
    int order = 0,
  }) {
    final links = result.videoLinks ?? const <RegularVideoLinks>[];
    int? best;
    var adaptive = false;
    for (final l in links) {
      final h = heightFromLabel(l.quality);
      if (h == null) {
        adaptive = adaptive || l.isM3U8 == true || l.isDash == true;
        continue;
      }
      if (best == null || h > best) best = h;
    }
    final langs = builtInLanguages(provider, result);
    return SourceCandidate._(
      id: 'builtin:${provider.codeName}',
      origin: CandidateOrigin.builtIn,
      transport: CandidateTransport.direct,
      originName: provider.displayName,
      label: provider.displayName,
      detail: <String>[
        if (best != null) best >= 2160 ? '4K' : '${best}p',
        if (best == null && adaptive) 'Adaptive',
        '${links.length} link${links.length == 1 ? '' : 's'}',
      ].join(' · '),
      quality: StreamQuality(
        height: best,
        languages: langs,
        multiAudio: langs.length > 1,
      ),
      provider: provider,
      providerResult: result,
      order: order,
    )..adaptive = best == null && adaptive;
  }

  factory SourceCandidate.addon(StremioStream s, {int order = 0}) {
    final q = parseStreamQuality(
      name: s.name,
      title: s.title,
      description: s.description,
      fileName: s.fileName,
      bingeGroup: s.bingeGroup,
      videoSize: s.videoSize,
      seeders: s.seeders,
      language: s.language,
      addonName: s.addonName,
      url: s.url,
    );
    final rawUrl = s.url?.trim() ?? '';
    final lowerUrl = rawUrl.toLowerCase();
    final nzbUrl = (lowerUrl.startsWith('nzb://') ||
            RegExp(r'\.nzb(?:$|[?#])', caseSensitive: false).hasMatch(lowerUrl))
        ? rawUrl
        : null;
    final key = s.infoHash != null
        ? '${s.infoHash}:${s.fileIdx ?? -1}'
        : (s.url ?? s.externalUrl ?? s.ytId ?? '');
    return SourceCandidate._(
      id: 'addon:${s.addonName}:$key',
      origin: CandidateOrigin.addon,
      transport: s.kind == StreamKind.torrent
          ? CandidateTransport.torrent
          : CandidateTransport.direct,
      originName: s.addonName,
      label: s.label.replaceAll('\n', ' ').trim(),
      detail: s.detail,
      quality: q,
      stream: s,
      order: order,
      nzbUrl: nzbUrl,
    );
  }

  /// A Usenet release from a native Newznab indexer (treasure-maps.com).
  /// It becomes playable once a native Debrid provider (TorBox) resolves the
  /// NZB; until then it lists with the Usenet badge.
  factory SourceCandidate.usenetRelease({
    required String id,
    required String nzbUrl,
    required String title,
    required String originName,
    int? sizeBytes,
    String? fileName,
    String? requestId,
    int order = 0,
  }) {
    final q = parseStreamQuality(
      name: originName,
      title: title,
      fileName: fileName,
      videoSize: sizeBytes,
      addonName: originName,
    ).copyWith(isUsenet: true);
    return SourceCandidate._(
      id: 'usenet:$originName:$id',
      origin: CandidateOrigin.addon,
      transport: CandidateTransport.direct,
      originName: originName,
      label: title,
      detail: q.summary(),
      quality: q,
      stream: StremioStream(
        url: nzbUrl,
        name: originName,
        title: title,
        addonName: originName,
        fileName: fileName,
        videoSize: sizeBytes,
        requestId: requestId,
      ),
      order: order,
      nzbUrl: nzbUrl,
    );
  }

  /// Creates a native Debrid (e.g., TorBox) playable view of an existing
  /// P2P torrent or NZB candidate.
  factory SourceCandidate.nativeDebrid(
    SourceCandidate base, {
    required String providerId,
    required String providerName,
    DebridCache cache = DebridCache.cached,
  }) {
    final s = base.stream;
    final hash = s == null
        ? null
        : (normalizeInfoHash(s.infoHash) ?? extractInfoHashFromMagnet(s.url));
    final idx = s?.fileIdx ?? -1;
    final nativeId = hash != null
        ? 'native:$providerId:bt:$hash:$idx'
        : 'native:$providerId:${base.id}';
    return SourceCandidate._(
      id: nativeId,
      origin: base.origin,
      transport: CandidateTransport.direct,
      originName: base.originName,
      label: '$providerName ⚡ ${base.label}'.trim(),
      detail: base.detail,
      quality: base.quality.copyWith(
        debrid: cache,
        debridService: providerName,
      ),
      provider: base.provider,
      providerResult: base.providerResult,
      stream: base.stream,
      order: base.order,
      isLocal: base.isLocal,
      mergedOrigins: base.mergedOrigins,
      nativeDebridProvider: providerId,
      nzbUrl: base.nzbUrl,
    )
      ..sourceKey = base.sourceKey
      ..adaptive = base.adaptive;
  }

  /// A file on this PC (4.8.0 local library): plays the path directly,
  /// always first in the list.
  factory SourceCandidate.local({
    required String path,
    required String label,
    int? sizeBytes,
    int? height,
    Set<String> languages = const <String>{},
  }) =>
      SourceCandidate._(
        id: 'local:$path',
        origin: CandidateOrigin.addon,
        transport: CandidateTransport.direct,
        originName: localSourceName,
        label: label,
        detail: <String>[
          if (height != null) height >= 2000 ? '4K' : '${height}p',
          if (sizeBytes != null)
            '${(sizeBytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB',
        ].join(' · '),
        quality: StreamQuality(
          height: height,
          sizeBytes: sizeBytes,
          languages: languages,
          multiAudio: languages.length > 1,
        ),
        stream: StremioStream(
          url: path,
          name: localSourceName,
          title: label,
          addonName: localSourceName,
          fileName: path,
          videoSize: sizeBytes,
        ),
        isLocal: true,
      )..sourceKey = 'local';

  /// "Lokal" / "On this PC".
  static String get localSourceName => tx('On this PC');

  final bool isLocal;

  final String id;
  final CandidateOrigin origin;
  final CandidateTransport transport;

  /// The built-in provider's or add-on's name.
  final String originName;
  final String label;
  final String detail;
  final StreamQuality quality;
  final VideoProvider? provider;
  final ProviderLoadResult? providerResult;
  final StremioStream? stream;

  /// Arrival order, the last tie-breaker (set by the gatherer).
  int order;

  /// The job it came from: `builtin:<code>` or `addon:<id>` (set by the
  /// gatherer), for per-source settings.
  String? sourceKey;

  /// Add-on names combined into this candidate when identical torrent hashes
  /// were merged across multiple add-ons.
  final List<String> mergedOrigins;

  /// Native Debrid provider id when resolved directly by AZonne (e.g. 'torbox').
  final String? nativeDebridProvider;

  /// Raw `.nzb` or `nzb://` URL when this Usenet stream requires native Debrid resolution.
  final String? nzbUrl;

  SourceCandidate copyWith({
    String? label,
    String? detail,
    StreamQuality? quality,
    StremioStream? stream,
    List<String>? mergedOrigins,
    String? nativeDebridProvider,
    String? nzbUrl,
  }) =>
      SourceCandidate._(
        id: id,
        origin: origin,
        transport: transport,
        originName: originName,
        label: label ?? this.label,
        detail: detail ?? this.detail,
        quality: quality ?? this.quality,
        provider: provider,
        providerResult: providerResult,
        stream: stream ?? this.stream,
        order: order,
        isLocal: isLocal,
        mergedOrigins: mergedOrigins ?? this.mergedOrigins,
        nativeDebridProvider: nativeDebridProvider ?? this.nativeDebridProvider,
        nzbUrl: nzbUrl ?? this.nzbUrl,
      )
        ..sourceKey = sourceKey
        ..adaptive = adaptive;

  /// Built-in server, Usenet, Debrid link, plain direct link, or torrent.
  SourceType get sourceType => isUsenet
      ? SourceType.usenet
      : isDebrid
          ? SourceType.debrid
          : isTorrent
              ? SourceType.torrent
              : SourceType.direct;

  /// A built-in HLS/DASH answer with no labelled qualities (the player
  /// picks the rendition).
  bool adaptive = false;

  bool get isTorrent => transport == CandidateTransport.torrent;

  bool get isUsenet => quality.isUsenet || nzbUrl != null;

  bool get isNativeDebrid => nativeDebridProvider != null;

  /// Can this app play it at all: http(s) links, native Debrid links, and
  /// torrents through the engine. YouTube/external rows and raw unenriched NZBs are not.
  bool get playable {
    if (origin == CandidateOrigin.builtIn) {
      return providerResult?.videoLinks?.isNotEmpty == true;
    }
    if (isLocal) return true;
    final s = stream!;
    if (quality.isPlaceholder) return false;
    if (isNativeDebrid) return true;
    if (nzbUrl != null) return false;
    return switch (s.kind) {
      StreamKind.http => true,
      StreamKind.torrent =>
        normalizeInfoHash(s.infoHash) != null ||
            extractInfoHashFromMagnet(s.url) != null,
      _ => false,
    };
  }

  /// A debrid link (cached, native, or uncached) rather than a plain link.
  bool get isDebrid => quality.debrid != DebridCache.none || isNativeDebrid;

  @override
  String toString() =>
      'SourceCandidate($id, ${quality.summary()}, ${transport.name})';
}

/// ISO 639-1 codes the language detection knows (2-letter codes outside
/// this set are taken for codec or channel tags, not languages).
const _knownLanguageCodes = <String>{
  'en', 'de', 'fr', 'es', 'it', 'pt', 'ru', 'uk', 'ja', 'ko', 'zh', 'hi', //
  'nl', 'pl', 'tr', 'ar', 'he', 'sv', 'no', 'da', 'fi', 'cs', 'sk', 'hu',
  'ro', 'bg', 'el', 'fa', 'th', 'vi', 'id', 'ms', 'tl', 'hr', 'sr', 'sl',
  'lt', 'lv', 'et', 'bn', 'ur', 'ta', 'te', 'ml', 'kn', 'ka',
};

/// The audio languages of a built-in provider's answer (4.5.1): the HLS
/// audio renditions and scraper link tags, plus language words in the
/// provider's name and server labels ("German Dub", "Deutsch", "🇩🇪").
/// Empty: unknown (ranked as the title's original language).
Set<String> builtInLanguages(VideoProvider provider, ProviderLoadResult r) {
  final out = <String>{};
  void add(String raw) {
    final l = normalizeLanguage(raw);
    if (l != null && _knownLanguageCodes.contains(l)) out.add(l);
  }

  for (final l in r.audioLanguages) {
    add(l);
  }
  final labels = <String>[provider.alias ?? '', provider.fullName];
  for (final link in r.videoLinks ?? const <RegularVideoLinks>[]) {
    for (final l in link.audioLanguages) {
      add(l);
    }
    if (link.server != null) labels.add(link.server!);
  }
  final q = parseStreamQuality(title: labels.join('\n'));
  out.addAll(q.languages.where(_knownLanguageCodes.contains));
  return out;
}
