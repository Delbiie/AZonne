import 'dart:async';

import '../source_candidate.dart';
import '../stream_quality.dart';
import '../torrent_aggregator.dart';
import 'debrid_service.dart';

/// Batch-checks direct P2P torrent (and NZB) candidates against an active
/// native [DebridProvider] (such as TorBox) and emits cached native-debrid
/// [SourceCandidate] entries while retaining the original P2P fallback.
Future<List<SourceCandidate>> enrichWithNativeDebrid(
  List<SourceCandidate> candidates, {
  DebridProvider? provider,
  Duration timeout = const Duration(milliseconds: 2500),
}) async {
  if (provider == null || candidates.isEmpty) return candidates;

  final torrentHashes = <String>[];
  final seenHashes = <String>{};
  final candidateHashes = <int, String>{};

  for (var i = 0; i < candidates.length; i++) {
    final c = candidates[i];
    if (!c.isTorrent || c.isDebrid || c.isUsenet) continue;
    final s = c.stream;
    if (s == null) continue;
    final hash = normalizeInfoHash(s.infoHash) ??
        extractInfoHashFromMagnet(s.url);
    if (hash == null) continue;
    candidateHashes[i] = hash;
    if (seenHashes.add(hash)) {
      torrentHashes.add(hash);
    }
  }

  Map<String, DebridCacheHit> cacheHits = const <String, DebridCacheHit>{};
  if (torrentHashes.isNotEmpty) {
    try {
      cacheHits =
          await provider.checkTorrentCache(torrentHashes).timeout(timeout);
    } catch (_) {
      return candidates;
    }
  }

  final out = <SourceCandidate>[];
  final existingIds = <String>{for (final c in candidates) c.id};

  for (var i = 0; i < candidates.length; i++) {
    final c = candidates[i];
    if (c.nzbUrl != null &&
        !c.isNativeDebrid &&
        provider.id == DebridProviderId.torbox) {
      final nativeNzb = SourceCandidate.nativeDebrid(
        c,
        providerId: provider.id.name,
        providerName: provider.displayName,
        cache: DebridCache.cached,
      );
      if (existingIds.add(nativeNzb.id)) {
        out.add(nativeNzb);
      }
      out.add(c);
      continue;
    }
    final hash = candidateHashes[i];
    if (hash != null) {
      final hit = cacheHits[hash];
      if (hit != null && hit.cached) {
        final nativeCandidate = SourceCandidate.nativeDebrid(
          c,
          providerId: provider.id.name,
          providerName: provider.displayName,
          cache: DebridCache.cached,
        );
        if (existingIds.add(nativeCandidate.id)) {
          out.add(nativeCandidate);
        }
      }
    }
    out.add(c);
  }

  return out;
}
