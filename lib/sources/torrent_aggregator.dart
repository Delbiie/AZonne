import 'dart:math' as math;

import '../addons/stremio_models.dart';
import 'source_candidate.dart';
import 'stream_quality.dart';

/// Curated public fallback trackers appended only when a non-local torrent
/// carries fewer than 3 trackers.
const List<String> curatedFallbackTrackers = <String>[
  'udp://tracker.opentrackr.org:1337/announce',
  'udp://open.stealth.si:80/announce',
  'udp://tracker.torrent.eu.org:451/announce',
  'udp://exodus.desync.com:6969/announce',
];

const String _base32Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
final RegExp _hex40 = RegExp(r'^[0-9a-fA-F]{40}$');
final RegExp _base32_32 = RegExp(r'^[A-Za-z2-7]{32}$');
final RegExp _btihInUri =
    RegExp(r'urn:btih:([A-Za-z0-9]{32,40})', caseSensitive: false);

/// Validates and normalizes a BitTorrent infoHash (40-char hex or 32-char
/// Base32) to 40-char lowercase hex. Extracts `urn:btih:` from magnet URIs or
/// strings when present. Returns null if invalid/malformed.
String? normalizeInfoHash(String? raw) {
  if (raw == null) return null;
  var s = raw.trim();
  if (s.isEmpty) return null;
  final m = _btihInUri.firstMatch(s);
  if (m != null) {
    s = m.group(1)!;
  }
  if (_hex40.hasMatch(s)) return s.toLowerCase();
  if (_base32_32.hasMatch(s)) return _decodeBase32ToHex(s);
  return null;
}

String? _decodeBase32ToHex(String input) {
  final upper = input.toUpperCase();
  var buffer = 0;
  var bitsLeft = 0;
  final out = StringBuffer();
  for (var i = 0; i < upper.length; i++) {
    final val = _base32Alphabet.indexOf(upper[i]);
    if (val < 0) return null;
    buffer = (buffer << 5) | val;
    bitsLeft += 5;
    if (bitsLeft >= 8) {
      bitsLeft -= 8;
      final byte = (buffer >> bitsLeft) & 0xFF;
      out.write(byte.toRadixString(16).padLeft(2, '0'));
    }
  }
  final hex = out.toString();
  return hex.length == 40 ? hex : null;
}

/// Extracts and normalizes the `btih` infoHash from a `magnet:` URI, or null.
String? extractInfoHashFromMagnet(String? url) {
  if (url == null) return null;
  final trimmed = url.trim();
  if (!trimmed.toLowerCase().startsWith('magnet:')) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri != null) {
    final xts = uri.queryParametersAll['xt'] ?? const <String>[];
    for (final xt in xts) {
      final norm = normalizeInfoHash(xt);
      if (norm != null) return norm;
    }
  }
  return normalizeInfoHash(trimmed);
}

bool _isValidTrackerUri(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'udp' &&
      scheme != 'http' &&
      scheme != 'https' &&
      scheme != 'wss') {
    return false;
  }
  return uri.host.trim().isNotEmpty;
}

bool _isLoopbackTracker(String raw) {
  final host = Uri.tryParse(raw)?.host.toLowerCase() ?? '';
  return host == '127.0.0.1' || host == 'localhost' || host == '::1';
}

/// Extracts, validates, and deduplicates tracker URLs from Stremio `sources`
/// (`tracker:...`) and magnet `tr=` query params. Appends curated fallback
/// trackers when non-local torrents have fewer than 3 trackers.
List<String> mergeTorrentTrackers(
  Iterable<String> existingSources, {
  String? magnetUrl,
  Iterable<String> extraTrackers = const <String>[],
  bool includeFallback = true,
}) {
  final trackers = <String>[];
  final seen = <String>{};

  void addTracker(String raw) {
    final clean = raw.trim();
    if (!_isValidTrackerUri(clean)) return;
    final key = clean.toLowerCase();
    if (seen.add(key)) trackers.add(clean);
  }

  for (final s in existingSources) {
    if (s.startsWith('tracker:')) {
      addTracker(s.substring(8));
    }
  }
  if (magnetUrl != null && magnetUrl.toLowerCase().startsWith('magnet:')) {
    final uri = Uri.tryParse(magnetUrl);
    final trs = uri?.queryParametersAll['tr'] ?? const <String>[];
    for (final tr in trs) {
      addTracker(tr);
    }
  }
  for (final extra in extraTrackers) {
    addTracker(extra);
  }

  final hasOnlyLocal =
      trackers.isNotEmpty && trackers.every(_isLoopbackTracker);
  if (includeFallback && !hasOnlyLocal && trackers.length < 3) {
    for (final fb in curatedFallbackTrackers) {
      addTracker(fb);
    }
  }
  return trackers;
}

/// Canonical deduplication key for a candidate across multiple add-ons.
String canonicalCandidateKey(SourceCandidate c) {
  final s = c.stream;
  if (s != null) {
    final hash = normalizeInfoHash(s.infoHash) ??
        extractInfoHashFromMagnet(s.url);
    if (hash != null) {
      final idx = s.fileIdx ?? -1;
      if (c.isTorrent && !c.isDebrid) {
        return 'bt:$hash:$idx';
      }
      if (c.isDebrid) {
        final svc = (c.quality.debridService ?? c.originName)
            .trim()
            .toLowerCase();
        return 'debrid:$svc:$hash:$idx';
      }
    }
  }
  return c.id;
}

/// Merges two P2P torrent candidates pointing to the same `(infoHash, fileIdx)`
/// returned by different add-ons into one richer candidate.
SourceCandidate mergeTorrentCandidates(
  SourceCandidate existing,
  SourceCandidate incoming,
) {
  final es = existing.stream;
  final ins = incoming.stream;
  if (es == null || ins == null) return existing;

  final normHash = normalizeInfoHash(es.infoHash) ??
      normalizeInfoHash(ins.infoHash) ??
      extractInfoHashFromMagnet(es.url) ??
      extractInfoHashFromMagnet(ins.url);

  final mergedTrackers = mergeTorrentTrackers(
    <String>[...es.sources, ...ins.sources],
    magnetUrl: es.url ?? ins.url,
    includeFallback: false,
  );
  final nonTrackerSources = <String>{
    for (final s in <String>[...es.sources, ...ins.sources])
      if (!s.startsWith('tracker:')) s,
  };
  final combinedSources = <String>[
    for (final tr in mergedTrackers) 'tracker:$tr',
    ...nonTrackerSources,
  ];

  final bestSeeders = switch ((es.seeders, ins.seeders)) {
    (final a?, final b?) => math.max(a, b),
    (final a?, null) => a,
    (null, final b?) => b,
    _ => null,
  };
  final bestQualitySeeders = switch ((existing.quality.seeders, incoming.quality.seeders)) {
    (final a?, final b?) => math.max(a, b),
    (final a?, null) => a,
    (null, final b?) => b,
    _ => null,
  };
  final bestSize = switch ((existing.quality.sizeBytes, incoming.quality.sizeBytes)) {
    (final a?, final b?) => math.max(a, b),
    (final a?, null) => a,
    (null, final b?) => b,
    _ => null,
  };
  final bestHeight = switch ((existing.quality.height, incoming.quality.height)) {
    (final a?, final b?) => math.max(a, b),
    (final a?, null) => a,
    (null, final b?) => b,
    _ => null,
  };
  final bestSource =
      incoming.quality.source.index > existing.quality.source.index
          ? incoming.quality.source
          : existing.quality.source;
  final bestCodec = existing.quality.codec != VideoCodec.unknown
      ? existing.quality.codec
      : incoming.quality.codec;
  final bestAudio = existing.quality.audio ?? incoming.quality.audio;

  // Prefer the richer candidate as primary display text, while keeping order/key.
  final incomingIsRicher =
      (incoming.quality.height ?? 0) > (existing.quality.height ?? 0) ||
          ((incoming.quality.seeders ?? 0) > (existing.quality.seeders ?? 0) &&
              (existing.stream?.fileName == null &&
                  incoming.stream?.fileName != null));
  final primary = incomingIsRicher ? incoming : existing;
  final primaryStream = primary.stream!;
  final secondaryStream = incomingIsRicher ? es : ins;

  final mergedStream = primaryStream.copyWith(
    infoHash: normHash ?? primaryStream.infoHash,
    fileIdx: primaryStream.fileIdx ?? secondaryStream.fileIdx,
    fileName: primaryStream.fileName ?? secondaryStream.fileName,
    videoSize: bestSize ?? primaryStream.videoSize ?? secondaryStream.videoSize,
    seeders: bestSeeders ?? bestQualitySeeders,
    torrentUrl: primaryStream.torrentUrl ?? secondaryStream.torrentUrl,
    sources: combinedSources,
    subtitles: <StremioSubtitle>[
      ...primaryStream.subtitles,
      ...secondaryStream.subtitles,
    ],
  );

  final mergedLangs = <String>{
    ...existing.quality.languages,
    ...incoming.quality.languages,
  };
  final mergedQuality = StreamQuality(
    height: bestHeight,
    hdr: existing.quality.hdr || incoming.quality.hdr,
    hdr10Plus: existing.quality.hdr10Plus || incoming.quality.hdr10Plus,
    dolbyVision: existing.quality.dolbyVision || incoming.quality.dolbyVision,
    tenBit: existing.quality.tenBit || incoming.quality.tenBit,
    codec: bestCodec,
    source: bestSource,
    sizeBytes: bestSize,
    seeders: bestQualitySeeders ?? bestSeeders,
    debrid: existing.quality.debrid != DebridCache.none
        ? existing.quality.debrid
        : incoming.quality.debrid,
    debridService:
        existing.quality.debridService ?? incoming.quality.debridService,
    languages: mergedLangs,
    multiAudio: existing.quality.multiAudio ||
        incoming.quality.multiAudio ||
        mergedLangs.length > 1,
    threeD: existing.quality.threeD || incoming.quality.threeD,
    audio: bestAudio,
    isUsenet: existing.quality.isUsenet || incoming.quality.isUsenet,
    isPlaceholder: false,
  );

  final origins = <String>{
    if (existing.mergedOrigins.isNotEmpty)
      ...existing.mergedOrigins
    else if (existing.originName.isNotEmpty)
      existing.originName,
    if (incoming.mergedOrigins.isNotEmpty)
      ...incoming.mergedOrigins
    else if (incoming.originName.isNotEmpty)
      incoming.originName,
  }.toList(growable: false);

  return existing.copyWith(
    label: primary.label,
    detail: primary.detail,
    quality: mergedQuality,
    stream: mergedStream,
    mergedOrigins: origins,
  );
}
