import '../sources/language_policy.dart' show AppLanguage;
import 'dart:async';

import 'addon_store.dart';
import 'addon_taxonomy.dart';
import 'stremio_models.dart';

class AddonAnswer<T> {
  const AddonAnswer(this.addon, this.items, [this.error]);
  final InstalledAddon addon;
  final List<T> items;
  final Object? error;
}

/// Stremio ids for one title, from whatever ids we hold. For series the
/// episode part is appended: `tt0944947:1:1`.
List<String> stremioIdsFor({
  String? imdbId,
  int? tmdbId,
  String? nativeId,
  int? season,
  int? episode,
}) {
  final base = <String>[
    if (nativeId != null && nativeId.isNotEmpty) nativeId,
    if (imdbId != null && imdbId.isNotEmpty) imdbId,
    if (tmdbId != null) 'tmdb:$tmdbId',
  ];
  final seen = <String>{};
  final out = <String>[];
  for (final id in base) {
    final full = season != null && episode != null && !id.contains(':$season:')
        ? '$id:$season:$episode'
        : id;
    if (seen.add(full)) out.add(full);
  }
  return out;
}

/// Asks each add-on that serves [resource] for [type] with the first of
/// [ids] it accepts, with bounded concurrency. One add-on failing does not
/// affect the others. Results keep load order.
Future<List<AddonAnswer<T>>> askAll<T>(
  AddonStore store,
  String resource,
  String type,
  List<String> ids,
  Future<List<T>> Function(InstalledAddon addon, String id) fetch, {
  int maxConcurrency = 6,
  Duration timeout = const Duration(seconds: 10),
}) async {
  final targets = <(InstalledAddon, String)>[];
  for (final addon in store.enabledStremio) {
    final m = addon.stremio!;
    String? id;
    for (final candidate in ids) {
      if (m.supports(resource, type, candidate)) {
        id = candidate;
        break;
      }
    }
    if (id != null) targets.add((addon, id));
  }
  if (targets.isEmpty) return const [];

  final results = List<AddonAnswer<T>?>.filled(targets.length, null);
  var nextIndex = 0;
  final workerCount = maxConcurrency < 1
      ? targets.length
      : (targets.length < maxConcurrency ? targets.length : maxConcurrency);

  Future<void> worker() async {
    while (true) {
      final i = nextIndex++;
      if (i >= targets.length) return;
      final (addon, chosen) = targets[i];
      try {
        final items = await fetch(addon, chosen).timeout(timeout);
        results[i] = AddonAnswer<T>(addon, items);
      } catch (e) {
        results[i] = AddonAnswer<T>(addon, <T>[], e);
      }
    }
  }

  await Future.wait(<Future<void>>[
    for (var w = 0; w < workerCount; w++) worker(),
  ]);
  return <AddonAnswer<T>>[for (final r in results) r!];
}

Future<List<AddonAnswer<StremioStream>>> fetchStreams(
  AddonStore store,
  String type,
  List<String> ids,
) =>
    askAll<StremioStream>(
      store,
      'stream',
      type,
      ids,
      (a, id) async => (await store.client.streams(a.baseUrl!, type, id,
              addonName: a.name, preferLanguage: AppLanguage.current))
          .where((s) => !isPlaceholderStream(s))
          .toList(),
    );

Future<List<AddonAnswer<StremioSubtitle>>> fetchSubtitles(
  AddonStore store,
  String type,
  List<String> ids, {
  Map<String, String> extra = const <String, String>{},
}) =>
    askAll<StremioSubtitle>(
      store,
      'subtitles',
      type,
      ids,
      (a, id) => store.client
          .subtitles(a.baseUrl!, type, id, extra: extra, addonName: a.name),
    );

/// The first add-on in load order that returns a meta for [id].
Future<StremioMeta?> fetchMeta(
  AddonStore store,
  String type,
  String id,
) async {
  for (final a in store.serving('meta', type, id)) {
    try {
      final meta = await store.client.meta(a.baseUrl!, type, id);
      if (meta != null) return meta;
    } catch (_) {}
  }
  return null;
}

/// Subtitles to hand the player: one per language per add-on capped so the
/// menu stays usable, preferred languages first.
List<StremioSubtitle> pickSubtitles(
  List<StremioSubtitle> all, {
  List<String> preferred = const <String>['ger', 'deu', 'eng'],
  int perLanguage = 3,
  int max = 40,
}) {
  final counts = <String, int>{};
  final kept = <StremioSubtitle>[];
  for (final s in all) {
    final n = counts[s.lang] ?? 0;
    if (n >= perLanguage) continue;
    counts[s.lang] = n + 1;
    kept.add(s);
  }
  int rank(StremioSubtitle s) {
    final i = preferred.indexOf(s.lang);
    return i < 0 ? preferred.length : i;
  }

  final indexed = kept.asMap().entries.toList()
    ..sort((a, b) {
      final r = rank(a.value).compareTo(rank(b.value));
      return r != 0 ? r : a.key.compareTo(b.key);
    });
  return indexed.map((e) => e.value).take(max).toList(growable: false);
}
