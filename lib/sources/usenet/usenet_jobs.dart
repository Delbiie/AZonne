import 'dart:async';

import 'package:flutter/foundation.dart';

import '../debrid/debrid_enricher.dart';
import '../debrid/debrid_service.dart';
import '../debrid/debrid_store.dart';
import '../source_candidate.dart';
import '../source_gatherer.dart';
import '../stream_quality.dart';
import 'newznab_client.dart';
import 'usenet_store.dart';

/// A `SourceJob` for the native NZB indexer (treasure-maps.com). It only
/// produces playable rows when a native Debrid provider (TorBox) is set up,
/// since Usenet streams are resolved through it.
SourceJob usenetJob({
  required String stremioType,
  required Future<List<String>> ids,
  required String? title,
  int? year,
  int? season,
  int? episode,
  Duration? timeout,
  UsenetStore? store,
  DebridProvider? provider,
}) {
  const key = 'usenet:treasuremaps';
  return SourceJob(
    key: key,
    name: UsenetIndexerSettings.name,
    isAddon: true,
    timeout: timeout,
    fetch: () => _load(stremioType, ids, title, year, season, episode,
        store ?? UsenetStore.instance, provider),
    fetchWithCancel: (token) => _load(stremioType, ids, title, year, season,
        episode, store ?? UsenetStore.instance, provider),
  );
}

Future<List<SourceCandidate>> _load(
  String stremioType,
  Future<List<String>> ids,
  String? title,
  int? year,
  int? season,
  int? episode,
  UsenetStore store,
  DebridProvider? provider,
) async {
  final native = provider ?? await _nativeProvider();
  if (native == null) return const <SourceCandidate>[];
  await store.ensureLoaded();
  final settings = store.settings;
  if (settings == null) return const <SourceCandidate>[];

  final resolvedIds = await ids.timeout(
    const Duration(seconds: 4),
    onTimeout: () => const <String>[],
  );
  final imdbId = resolvedIds
      .cast<String?>()
      .map((i) => i == null ? null : RegExp(r'^(tt\d+)').firstMatch(i))
      .whereType<RegExpMatch>()
      .map((m) => m.group(1))
      .firstOrNull;

  final client = NewznabClient(indexer: settings.indexer);
  final series = stremioType == 'series';
  final items = <NewznabItem>[];
  try {
    items.addAll(await (series
        ? client.searchSeries(
            title: title ?? '',
            season: season,
            episode: episode,
            imdbId: imdbId,
          )
        : client.searchMovie(
            title: title ?? '',
            year: year,
            imdbId: imdbId,
          )));
    // German catalogue first: treasure-maps indexes many German releases.
    if (title != null && title.trim().isNotEmpty) {
      try {
        items.addAll(await client.searchGerman(title));
      } catch (_) {
        // Fail-soft: the main search already answered.
      }
    }
  } catch (e) {
    debugPrint('NZB search failed: $e');
    return const <SourceCandidate>[];
  }

  final seen = <String>{};
  final requestId = <String>[
    if (imdbId != null) imdbId,
    if (series && season != null) '$season',
    if (series && episode != null) '$episode',
  ].join(':');

  final out = <SourceCandidate>[];
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    if (!seen.add(item.id)) continue;
    final lower = item.title.toLowerCase();
    if (lower.contains('.exe') || lower.contains('.scr')) continue;
    final candidate = SourceCandidate.usenetRelease(
      id: item.id,
      nzbUrl: client.nzbUrlFor(item),
      title: item.title,
      originName: UsenetIndexerSettings.name,
      sizeBytes: item.sizeBytes,
      fileName: item.title,
      requestId: requestId.isEmpty ? null : requestId,
      order: i,
    );
    // A real video extension beats a bare release name.
    if (!_hasVideoName(item.title)) {
      out.add(candidate);
      continue;
    }
    out.add(candidate);
  }
  if (out.isEmpty) return const <SourceCandidate>[];
  final enriched = await enrichWithNativeDebrid(out, provider: native);
  // Only playable ones are useful; keep the rest out of the list.
  return <SourceCandidate>[
    for (final c in enriched)
      if (c.playable && c.quality.debrid != DebridCache.uncached) c,
  ];
}

bool _hasVideoName(String title) {
  final lower = title.toLowerCase();
  const exts = <String>[
    '.mkv', '.mp4', '.avi', '.m4v', '.ts', '.m2ts', '.mov', '.webm', '.wmv',
  ];
  return exts.any(lower.contains);
}

Future<DebridProvider?> _nativeProvider() async {
  try {
    await DebridStore.instance.ensureLoaded();
    return DebridStore.instance.activeProvider();
  } catch (_) {
    return null;
  }
}
