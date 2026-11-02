import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'addon_classify.dart';
import 'addon_health.dart';
import 'addon_store.dart';
import 'flixquest_addon.dart';
import 'local/local_host.dart';
import 'stremio_client.dart';
import 'stremio_models.dart';
import '../storage/large_store.dart';

enum SourceKind {
  /// A JSON list: `[descriptor]`, `{"addons": [descriptor]}` or a AZonne
  /// catalog `{"flixquestCatalog": 1, "addons": [flixquest add-on]}`.
  collection,

  /// A Stremio add-on that serves `addon_catalog`: every catalog it lists
  /// is fetched.
  addonCatalogManifest,

  /// A JSON file shipped inside the app.
  asset,

  /// The add-ons built into the app (flixquest-local://).
  builtIn,
}

class DiscoverySource {
  const DiscoverySource(this.name, this.url,
      {this.kind = SourceKind.collection, this.custom = false});
  final String name;
  final String url;
  final SourceKind kind;
  final bool custom;
}

const builtInCatalogAsset = 'assets/addons/flixquest_catalog.json';

/// Free public instances of popular add-ons, each checked with curl on
/// 2026-10-17 (tool data in README_ADDONS.md).
const hostedInstancesAsset = 'assets/addons/hosted_instances.json';
const hostedInstancesSource = 'Hosted instances';

/// Built-in sources; each checked with curl on 2026-10-17 (see
/// README_ADDONS.md for the ones dropped).
const builtInSourceName = 'Built into AZonne';

const discoverySources = <DiscoverySource>[
  DiscoverySource(builtInSourceName, 'flixquest-local://',
      kind: SourceKind.builtIn),
  DiscoverySource('AZonne picks', builtInCatalogAsset,
      kind: SourceKind.asset),
  DiscoverySource(hostedInstancesSource, hostedInstancesAsset,
      kind: SourceKind.asset),
  DiscoverySource(
      'Stremio official', 'https://api.strem.io/addonsofficialcollection.json'),
  DiscoverySource(
      'Stremio community', 'https://api.strem.io/addonscollection.json'),
  DiscoverySource('stremio-addons.net',
      'https://stremio-addons.net/api/addon_catalog/all/stremio-addons.net.json'),
  DiscoverySource('Stremio official-addons (GitHub)',
      'https://raw.githubusercontent.com/Stremio/stremio-official-addons/master/index.json'),
  DiscoverySource(
      'Cinemeta registry', 'https://v3-cinemeta.strem.io/manifest.json',
      kind: SourceKind.addonCatalogManifest),
];

/// An add-on found in a source: a Stremio add-on (by manifest URL) or a
/// AZonne add-on (inline JSON, optionally with its own URL).
class DiscoveredAddon {
  DiscoveredAddon.stremio({
    required String this.manifestUrl,
    required StremioManifest this.manifest,
    required this.sources,
    this.hosted,
  })  : flixquest = null,
        flixquestJson = null,
        classification = classifyStremio(manifest);

  DiscoveredAddon.flixquest({
    required AZonneAddon this.flixquest,
    required Map<String, dynamic> this.flixquestJson,
    required this.sources,
    this.manifestUrl,
  })  : manifest = null,
        hosted = null,
        classification = classifyAZonne(flixquest);

  final String? manifestUrl;
  final StremioManifest? manifest;
  final AZonneAddon? flixquest;
  final Map<String, dynamic>? flixquestJson;
  final List<String> sources;
  final AddonClass classification;

  /// Set for an entry of the hosted-instances list: who runs it.
  final HostedInfo? hosted;

  bool get isAZonne => flixquest != null;
  String get key => manifestUrl ?? 'flixquest:${flixquest!.id}';
  String get id => manifest?.id ?? flixquest!.id;
  String get name => manifest?.name ?? flixquest!.name;
  String get description => manifest?.description ?? flixquest!.description;
  String? get logo => manifest?.logo ?? flixquest?.logo;
  List<String> get types => manifest?.types ?? const <String>[];
  bool get adult => manifest?.adult ?? false;
  bool get configurationRequired => manifest?.configurationRequired ?? false;

  /// Has to be set up before it does anything useful.
  bool get needsSetup =>
      (manifest?.needsSetup ?? false) || (hosted?.webSetupFirst ?? false);

  /// Its settings can be filled in in the app.
  bool get hasConfigForm =>
      !(hosted?.webSetupFirst ?? false) &&
      (manifest?.configFields.isNotEmpty ?? false);

  /// A short line about what it does.
  String get summary {
    final m = manifest;
    if (m != null) {
      final r = <String>{for (final x in m.resources) x.name}.join(', ');
      return '$r · ${m.types.join(', ')}';
    }
    return flixquest!.provides.join(', ');
  }

  /// For the on-device cache; read back with [discoveredFromJson].
  Map<String, Object?> toJson() => isAZonne
      ? <String, Object?>{
          'fq': flixquestJson,
          if (manifestUrl != null) 'url': manifestUrl,
          'sources': sources,
        }
      : <String, Object?>{
          'url': manifestUrl,
          'manifest': manifest!.raw,
          'sources': sources,
          if (hosted != null) 'hosted': hosted!.toJson(),
        };

  DiscoveredAddon withSource(String s) => isAZonne
      ? DiscoveredAddon.flixquest(
          flixquest: flixquest!,
          flixquestJson: flixquestJson!,
          manifestUrl: manifestUrl,
          sources: <String>[...sources, s])
      : DiscoveredAddon.stremio(
          manifestUrl: manifestUrl!,
          manifest: manifest!,
          hosted: hosted,
          sources: <String>[...sources, s]);

  bool isInstalledIn(AddonStore store) => isAZonne
      ? store.isInstalled('flixquest:${flixquest!.id}')
      : store.isUrlInstalled(manifestUrl!);

  Future<InstalledAddon> installInto(AddonStore store) async {
    if (isAZonne) return store.installJson(flixquestJson, url: manifestUrl);
    final h = hosted;
    if (h != null && h.webSetupFirst) {
      // Straight to its own page; the in-app form would not fit it.
      throw AddonNeedsSetupException(
        '$name has to be set up on its own page first.',
        manifestUrl: manifestUrl!,
        manifest: <String, dynamic>{...manifest!.raw}..remove('config'),
        configurePage: h.configure,
      );
    }
    return store.installFromUrl(manifestUrl!);
  }
}

DiscoveredAddon? discoveredFromJson(Object? j) {
  if (j is! Map) return null;
  try {
    final sources = <String>[
      for (final s in (j['sources'] as List? ?? const <Object?>[])) '$s'
    ];
    if (j['fq'] is Map) {
      final map = Map<String, dynamic>.from(j['fq'] as Map);
      return DiscoveredAddon.flixquest(
          flixquest: AZonneAddon.fromJson(map),
          flixquestJson: map,
          manifestUrl: j['url'] as String?,
          sources: sources);
    }
    return DiscoveredAddon.stremio(
      manifestUrl: j['url'] as String,
      manifest: StremioManifest.fromJson(j['manifest']),
      sources: sources,
      hosted: HostedInfo.fromJson(j['hosted']),
    );
  } catch (_) {
    return null;
  }
}

/// Who runs a hosted instance and how to start with it.
class HostedInfo {
  const HostedInfo(
      {required this.by, this.note, this.checked, this.configure, this.setup});
  static HostedInfo? fromJson(Object? json) {
    if (json is! Map || json['by'] == null) return null;
    return HostedInfo(
      by: json['by'].toString(),
      note: json['note']?.toString(),
      checked: json['checked']?.toString(),
      configure: json['configure']?.toString(),
      setup: json['setup']?.toString(),
    );
  }

  final String by;
  final String? note;
  final String? checked;

  /// Its own setup page.
  final String? configure;

  /// `"web"`: has to be set up on its own page first, whatever its manifest
  /// says (it refuses unconfigured requests, or its settings are not in the
  /// SDK URL format).
  final String? setup;

  bool get webSetupFirst => setup == 'web';

  Map<String, Object?> toJson() => <String, Object?>{
        'by': by,
        if (note != null) 'note': note,
        if (checked != null) 'checked': checked,
        if (configure != null) 'configure': configure,
        if (setup != null) 'setup': setup,
      };
}

bool _isLocalHost(String url) {
  final host = Uri.tryParse(url)?.host ?? '';
  return host == 'localhost' || host.startsWith('127.') || host == '0.0.0.0';
}

/// Reads one list. Accepts `[entry]` or `{"addons": [entry]}`, where an
/// entry is a Stremio descriptor `{transportUrl, manifest}` (also
/// `manifestUrl`), or a AZonne add-on (inline, with `flixquest`), or
/// `{"url": ..., "addon": {flixquest add-on}}`. Unusable entries are
/// skipped: no http(s) URL, a localhost URL, or a manifest without an id.
List<DiscoveredAddon> parseAddonCollection(Object? json, String sourceName) {
  final list = json is List
      ? json
      : json is Map && json['addons'] is List
          ? json['addons'] as List
          : const <Object?>[];
  final out = <DiscoveredAddon>[];
  for (final entry in list) {
    if (entry is! Map) continue;
    final inline = AZonneAddon.looksLike(entry)
        ? entry
        : AZonneAddon.looksLike(entry['addon'])
            ? entry['addon'] as Map
            : null;
    if (inline != null) {
      try {
        final map = Map<String, dynamic>.from(inline);
        final url = entry['url']?.toString();
        out.add(DiscoveredAddon.flixquest(
          flixquest: AZonneAddon.fromJson(map),
          flixquestJson: map,
          manifestUrl: url == null || url.isEmpty ? null : url,
          sources: <String>[sourceName],
        ));
      } catch (_) {}
      continue;
    }
    final transport = entry['transportUrl']?.toString().trim() ??
        entry['manifestUrl']?.toString().trim();
    if (transport == null || transport.isEmpty) continue;
    final String url;
    try {
      url = normalizeManifestUrl(transport);
    } catch (_) {
      continue;
    }
    final scheme = Uri.tryParse(url)?.scheme;
    if (scheme != 'https' && scheme != 'http') continue;
    if (_isLocalHost(url)) continue;
    try {
      out.add(DiscoveredAddon.stremio(
        manifestUrl: url,
        manifest: StremioManifest.fromJson(entry['manifest']),
        sources: <String>[sourceName],
        hosted: HostedInfo.fromJson(entry['hosted']),
      ));
    } catch (_) {
      continue;
    }
  }
  return out;
}

/// The `addonCatalogs` a manifest lists, `all`-typed first; when an `all`
/// catalog exists the per-type copies of the same id are skipped.
List<(String, String)> addonCatalogRequests(Map<String, dynamic> manifest) {
  final raw = manifest['addonCatalogs'];
  if (raw is! List) return const <(String, String)>[];
  final entries = <(String, String)>[
    for (final c in raw)
      if (c is Map && c['type'] != null && c['id'] != null)
        (c['type'].toString(), c['id'].toString()),
  ];
  final allIds = {
    for (final e in entries)
      if (e.$1 == 'all') e.$2
  };
  return <(String, String)>[
    for (final e in entries)
      if (e.$1 == 'all' || !allIds.contains(e.$2)) e,
  ];
}

/// Merges lists; the first occurrence of a key wins and gathers the other
/// source names.
List<DiscoveredAddon> mergeDiscovered(Iterable<List<DiscoveredAddon>> lists) {
  final byKey = <String, DiscoveredAddon>{};
  for (final list in lists) {
    for (final a in list) {
      // Dead, broken, paid-only (live audit) and hoster scrapers: not listed.
      if (!a.isAZonne && addonHiddenReason(a.manifestUrl, a.name) != null) {
        continue;
      }
      final existing = byKey[a.key];
      byKey[a.key] = existing == null
          ? a
          : existing.sources.contains(a.sources.first)
              ? existing
              : existing.withSource(a.sources.first);
    }
  }
  return byKey.values.toList(growable: false);
}

/// Every word must match name, description, id, types, catalog names or
/// category; name hits rank first. [category] keeps add-ons tagged with it.
List<DiscoveredAddon> searchDiscovered(
  List<DiscoveredAddon> all,
  String query, {
  bool includeAdult = false,
  bool includeConfigRequired = true,
  AddonCategory? category,
}) {
  final words = query
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  final scored = <(int, int, DiscoveredAddon)>[];
  var i = 0;
  for (final a in all) {
    final index = i++;
    if (!includeAdult && a.adult) continue;
    if (!includeConfigRequired && a.configurationRequired) continue;
    if (category != null && !a.classification.has(category)) continue;
    final name = a.name.toLowerCase();
    final hay = <String>[
      name,
      a.description.toLowerCase(),
      a.id.toLowerCase(),
      ...a.types,
      for (final c in a.manifest?.catalogs ?? const <ManifestCatalog>[])
        c.name.toLowerCase(),
      for (final t in a.classification.tags) t.label.toLowerCase(),
      ...?a.flixquest?.provides,
    ].join(' ');
    if (!words.every(hay.contains)) continue;
    var score = words.isEmpty
        ? 0
        : words.where(name.contains).length * 10 +
            (name.startsWith(words.first) ? 5 : 0);
    // Primary-category matches before mere tags.
    if (category != null && a.classification.primary == category) score += 3;
    scored.add((-score, index, a));
  }
  scored.sort(
      (x, y) => x.$1 != y.$1 ? x.$1.compareTo(y.$1) : x.$2.compareTo(y.$2));
  return scored.map((e) => e.$3).toList(growable: false);
}

class DiscoveryResult {
  const DiscoveryResult(this.addons, this.failures,
      [this.counts = const {}, this.cachedAt]);
  final List<DiscoveredAddon> addons;

  /// Set when this came from the device cache (an older copy).
  final DateTime? cachedAt;

  /// Source name -> why it failed.
  final Map<String, String> failures;

  /// Source name -> add-ons it returned.
  final Map<String, int> counts;
}

typedef AssetLoader = Future<String> Function(String path);

class AddonDiscovery {
  AddonDiscovery(
    this.client, {
    this.sources = discoverySources,
    this.loadAsset,
    this.extraSources,
    this.installed,
  });

  final StremioClient client;
  final List<DiscoverySource> sources;
  final AssetLoader? loadAsset;

  /// Custom source URLs the user added.
  final List<DiscoverySource> Function()? extraSources;

  /// Installed add-ons; those serving `addon_catalog` become sources too.
  final List<InstalledAddon> Function()? installed;
  DiscoveryResult? _cache;

  List<DiscoverySource> get allSources {
    final list = <DiscoverySource>[...sources, ...?extraSources?.call()];
    final urls = {for (final s in list) s.url};
    for (final a in installed?.call() ?? const <InstalledAddon>[]) {
      final m = a.stremio;
      if (m == null || a.url == null || !m.hasResource('addon_catalog')) {
        continue;
      }
      if (urls.add(a.url!)) {
        list.add(DiscoverySource(a.name, a.url!,
            kind: SourceKind.addonCatalogManifest));
      }
    }
    return list;
  }

  Future<List<DiscoveredAddon>> fetchSource(DiscoverySource s) async {
    switch (s.kind) {
      case SourceKind.builtIn:
        return <DiscoveredAddon>[
          for (final a in LocalAddonHost.instance.addons)
            DiscoveredAddon.stremio(
              manifestUrl: LocalAddonHost.manifestUrlOf(a.key),
              manifest: StremioManifest.fromJson(a.manifest),
              sources: <String>[s.name],
            ),
        ];
      case SourceKind.asset:
        final load = loadAsset;
        if (load == null) throw StateError('no asset loader');
        return parseAddonCollection(client.decode(await load(s.url)), s.name);
      case SourceKind.collection:
        final json = await client.getJson(s.url);
        // A custom URL may turn out to be an add-on that lists add-ons.
        if (json is Map &&
            json['id'] != null &&
            json['addonCatalogs'] is List) {
          return _fromManifest(Map<String, dynamic>.from(json), s);
        }
        return parseAddonCollection(json, s.name);
      case SourceKind.addonCatalogManifest:
        final json = await client.getJson(s.url);
        if (json is! Map) {
          throw const FormatException('manifest is not an object');
        }
        return _fromManifest(Map<String, dynamic>.from(json), s);
    }
  }

  Future<List<DiscoveredAddon>> _fromManifest(
      Map<String, dynamic> manifest, DiscoverySource s) async {
    final base = addonBaseUrl(normalizeManifestUrl(s.url));
    final lists = await Future.wait(addonCatalogRequests(manifest).map(
      (r) => client
          .getJson(resourceUrl(base, 'addon_catalog', r.$1, r.$2))
          .then((j) => parseAddonCollection(j, s.name))
          .catchError((Object _) => const <DiscoveredAddon>[]),
    ));
    return mergeDiscovered(lists);
  }

  /// Fetches every source in parallel; a dead source is reported, not fatal.
  Future<DiscoveryResult> fetchAll(
      {bool refresh = false, bool persist = true}) async {
    final cached = _cache;
    if (cached != null && !refresh) return cached;
    final failures = <String, String>{};
    final counts = <String, int>{};
    final srcs = allSources;
    final lists = await Future.wait(srcs.map((s) async {
      try {
        final list = await fetchSource(s);
        if (list.isNotEmpty || s.kind != SourceKind.builtIn) {
          counts[s.name] = list.length;
        }
        if (list.isEmpty && s.kind != SourceKind.builtIn) {
          failures[s.name] = 'no add-ons in response';
        }
        return list;
      } catch (e) {
        failures[s.name] = e.toString();
        return const <DiscoveredAddon>[];
      }
    }));
    final result = DiscoveryResult(mergeDiscovered(lists), failures, counts);
    if (result.addons.isNotEmpty) {
      _cache = result;
      if (persist) unawaited(_save(result));
    }
    return result;
  }

  void invalidate() => _cache = null;

  static const cacheKey = 'pro.addons.discovery.v1';

  /// The last good result saved on the device (null when none), for an
  /// instant list while [fetchAll] refreshes in the background.
  Future<DiscoveryResult?> cached([SharedPreferences? prefs]) async {
    if (_cache != null) return _cache;
    try {
      // 4.8.1: its own file on the PC (LargeStore), prefs elsewhere.
      final raw = await LargeStore.instance.getString(cacheKey, prefs);
      if (raw == null) return null;
      final m = jsonDecode(raw) as Map;
      final list = <DiscoveredAddon>[
        for (final j in (m['addons'] as List? ?? const <Object?>[]))
          if (discoveredFromJson(j) case final a?) a,
      ];
      if (list.isEmpty) return null;
      // Built-ins always come from this build, not the cache.
      final builtIns = await fetchSource(sources.firstWhere(
          (s) => s.kind == SourceKind.builtIn,
          orElse: () =>
              const DiscoverySource('', '', kind: SourceKind.builtIn)));
      return DiscoveryResult(
        mergeDiscovered(<List<DiscoveredAddon>>[
          builtIns,
          list.where((a) => !a.sources.contains(builtInSourceName)).toList(),
        ]),
        const <String, String>{},
        <String, int>{
          for (final e in ((m['counts'] as Map?) ?? const {}).entries)
            '${e.key}': (e.value as num).toInt(),
        },
        DateTime.fromMillisecondsSinceEpoch((m['at'] as num?)?.toInt() ?? 0),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _save(DiscoveryResult r) async {
    try {
      await LargeStore.instance.setString(
          cacheKey,
          jsonEncode(<String, Object?>{
            'at': DateTime.now().millisecondsSinceEpoch,
            'counts': r.counts,
            'addons': <Object?>[
              for (final a in r.addons)
                if (!(a.manifestUrl?.startsWith(LocalAddonHost.scheme) ??
                    false))
                  a.toJson(),
            ],
          }));
    } catch (_) {}
  }
}
