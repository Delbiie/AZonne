import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'addon_discovery.dart';
import 'local/local_host.dart';
import 'stremio_client.dart';
import 'stremio_models.dart';
import '../storage/large_store.dart';

/// What an add-on is for, from its fetched manifest (and, once checked, what
/// it actually returned).
enum AddonPurpose {
  catalogs('Catalogs'),
  streamsDirect('Streams'),
  streamsTorrent('Torrents'),
  debrid('Needs debrid'),
  subtitles('Subtitles'),
  metadata('Info'),
  searchOnly('Search'),
  designs('Designs'),
  layouts('Layouts'),
  sounds('Sounds'),
  features('Tools'),
  tv('TV & live'),
  anime('Anime'),
  regional('Regional');

  const AddonPurpose(this.label);
  final String label;

  static AddonPurpose? byName(String? n) {
    for (final k in values) {
      if (k.name == n) return k;
    }
    return null;
  }
}

/// What a quick live check found.
@immutable
class AddonCheck {
  const AddonCheck({
    required this.at,
    this.reachable = true,
    this.catalogMetas,
    this.streams,
    this.torrentStreams,
    this.httpStreams,
    this.subtitles,
    this.meta,
    this.placeholder = false,
    this.error,
  });

  /// Milliseconds since epoch.
  final int at;
  final bool reachable;

  /// Metas from its first browsable catalog; null when it has none.
  final int? catalogMetas;

  /// Streams for the sample titles; null when it serves none.
  final int? streams;
  final int? torrentStreams;
  final int? httpStreams;

  /// Subtitles for the sample titles; null when it serves none.
  final int? subtitles;

  /// Whether a sample meta came back; null when it serves no metas.
  final bool? meta;

  /// Answered only with a "configure me" / "needs a key" pseudo-stream.
  final bool placeholder;
  final String? error;

  /// Answered with real content (something was actually returned).
  bool get working =>
      reachable &&
      !placeholder &&
      ((catalogMetas ?? 0) > 0 ||
          (streams ?? 0) > 0 ||
          (subtitles ?? 0) > 0 ||
          meta == true);

  Map<String, Object?> toJson() => <String, Object?>{
        'at': at,
        'ok': reachable,
        if (catalogMetas != null) 'c': catalogMetas,
        if (streams != null) 's': streams,
        if (torrentStreams != null) 't': torrentStreams,
        if (httpStreams != null) 'h': httpStreams,
        if (subtitles != null) 'sub': subtitles,
        if (meta != null) 'm': meta,
        if (placeholder) 'p': true,
        if (error != null) 'e': error,
      };

  factory AddonCheck.fromJson(Map m) => AddonCheck(
        at: (m['at'] as num?)?.toInt() ?? 0,
        reachable: m['ok'] != false,
        catalogMetas: (m['c'] as num?)?.toInt(),
        streams: (m['s'] as num?)?.toInt(),
        torrentStreams: (m['t'] as num?)?.toInt(),
        httpStreams: (m['h'] as num?)?.toInt(),
        subtitles: (m['sub'] as num?)?.toInt(),
        meta: m['m'] as bool?,
        placeholder: m['p'] == true,
        error: m['e'] as String?,
      );
}

/// A pseudo-stream that only asks to be configured.
bool isPlaceholderStream(StremioStream s) {
  if (s.infoHash != null) return false;
  final text =
      '${s.name ?? ''} ${s.title ?? ''} ${s.description ?? ''}'.toLowerCase();
  return RegExp(r'configure|set ?up the addon|setup required|not configured|'
          r'needs? \d* ?api keys?|install .*first|please (log ?in|sign ?in)|'
          r'invalid (api )?key|debrid (account|key) required')
      .hasMatch(text);
}

/// Known add-ons whose streams need a debrid (or paid) account, from the
/// 4.3.0 live audit (/workspace/probe/audit_430.md).
const debridOnlyIds = <String>{
  'comet.elfhosted.com',
  'jackettio.elfhosted.com',
  'com.elfhosted.stremthru.store',
  'xyz.13377001.stremthru.store',
  'a1337user.statusio.tv.compatible',
  'community.easynews-plus',
};

/// Torrent add-ons the audit found answering with raw info-hashes without
/// any account: routed to the built-in engine.
const p2pIds = <String>{
  'com.stremio.torrentio.addon',
  'stremio.comet.fast',
  'com.keopps.peerflix',
  'com.torrentsdb.addon',
};

const _languageWords = <String, String>{
  'italian': 'it',
  'italiano': 'it',
  'ita': 'it',
  '🇮🇹': 'it',
  'spanish': 'es',
  'español': 'es',
  'castellano': 'es',
  'latino': 'es',
  '🇪🇸': 'es',
  '🇲🇽': 'es',
  'french': 'fr',
  'français': 'fr',
  'francais': 'fr',
  'vf': 'fr',
  '🇫🇷': 'fr',
  'german': 'de',
  'deutsch': 'de',
  '🇩🇪': 'de',
  'portuguese': 'pt',
  'português': 'pt',
  'brazil': 'pt',
  'brasil': 'pt',
  '🇧🇷': 'pt',
  '🇵🇹': 'pt',
  'russian': 'ru',
  'русский': 'ru',
  '🇷🇺': 'ru',
  'polish': 'pl',
  'polski': 'pl',
  '🇵🇱': 'pl',
  'turkish': 'tr',
  'türkçe': 'tr',
  '🇹🇷': 'tr',
  'arabic': 'ar',
  'عربي': 'ar',
  'hindi': 'hi',
  'bollywood': 'hi',
  'indian': 'hi',
  '🇮🇳': 'hi',
  'korean': 'ko',
  'k-drama': 'ko',
  'kdrama': 'ko',
  '🇰🇷': 'ko',
  'japanese': 'ja',
  '🇯🇵': 'ja',
  'chinese': 'zh',
  'c-drama': 'zh',
  '🇨🇳': 'zh',
  'dutch': 'nl',
  'nederlands': 'nl',
  'greek': 'el',
  'hungarian': 'hu',
  'czech': 'cs',
  'romanian': 'ro',
  'ukrainian': 'uk',
  'thai': 'th',
  'vietnamese': 'vi',
  'indonesian': 'id',
  'persian': 'fa',
  'hebrew': 'he',
};

/// Languages an add-on is about, from its name, description and catalogs
/// (English-only add-ons say nothing and get none).
Set<String> languagesOf(String text) {
  final t = text.toLowerCase();
  final out = <String>{};
  for (final e in _languageWords.entries) {
    final w = e.key;
    final hit = w.length <= 3 && RegExp(r'^[a-z]+$').hasMatch(w)
        ? RegExp('\\b$w\\b').hasMatch(t)
        : t.contains(w);
    if (hit) out.add(e.value);
  }
  return out;
}

/// The add-on's kinds, facets and verdict.
@immutable
class AddonProfile {
  const AddonProfile({
    required this.primary,
    required this.kinds,
    required this.types,
    required this.languages,
    required this.needsSetup,
    required this.needsDebrid,
    this.check,
  });

  final AddonPurpose primary;
  final Set<AddonPurpose> kinds;

  /// movie, series, anime, tv.
  final Set<String> types;
  final Set<String> languages;
  final bool needsSetup;
  final bool needsDebrid;
  final AddonCheck? check;

  bool get worksWithoutDebrid => !needsDebrid;
  bool get verified => check?.working ?? false;
  bool has(AddonPurpose k) => kinds.contains(k);
}

/// Classifies [a]: manifest first, then live evidence ([check]) and the
/// audit's lists. "Catalogs" only when a catalog is browsable and, once
/// checked, actually returned metas.
AddonProfile profileOf(DiscoveredAddon a, {AddonCheck? check}) {
  final fq = a.flixquest;
  if (fq != null) {
    final kinds = <AddonPurpose>{
      if (fq.design != null || !fq.theme.isEmpty) AddonPurpose.designs,
      if (!fq.layout.isEmpty) AddonPurpose.layouts,
      if (!fq.sounds.isEmpty) AddonPurpose.sounds,
      if (fq.stremioAddons.isNotEmpty) AddonPurpose.features,
    };
    if (kinds.isEmpty) kinds.add(AddonPurpose.features);
    final primary = <AddonPurpose>[
      AddonPurpose.designs,
      AddonPurpose.layouts,
      AddonPurpose.sounds,
      AddonPurpose.features,
    ].firstWhere(kinds.contains);
    return AddonProfile(
      primary: primary,
      kinds: kinds,
      types: const <String>{},
      languages: const <String>{},
      needsSetup: false,
      needsDebrid: false,
      check: check,
    );
  }
  final m = a.manifest!;
  final pro = m.raw['pro'] is Map ? m.raw['pro'] as Map : const {};
  final res = <String>{for (final r in m.resources) r.name};
  final text = <String>[
    m.name,
    m.description,
    m.id,
    for (final c in m.catalogs) c.name,
  ].join(' ');
  final lower = text.toLowerCase();
  final types = <String>{
    for (final t in m.types)
      if (t == 'channel' || t == 'tv') 'tv' else t,
    if (lower.contains('anime') ||
        (m.idPrefixes ?? const <String>[]).any((p) =>
            p.startsWith('kitsu') ||
            p.startsWith('mal') ||
            p.startsWith('anilist')))
      'anime',
  }..retainAll(<String>{'movie', 'series', 'anime', 'tv'});
  final languages = languagesOf(text);

  final hasStream = res.contains('stream');
  final debridText = RegExp(
          r'real-?debrid|all-?debrid|premiumize|torbox|debrid-?link|offcloud|'
          r'easynews|usenet|put\.io')
      .hasMatch(lower);
  var needsDebrid = debridOnlyIds.contains(m.id) ||
      (hasStream &&
          !p2pIds.contains(m.id) &&
          debridText &&
          !RegExp(r'p2p|torrent').hasMatch(lower));
  if (check != null && (check.torrentStreams ?? 0) > 0) needsDebrid = false;

  var torrent = pro['streams'] == 'torrent' ||
      p2pIds.contains(m.id) ||
      RegExp(r'torrent|magnet|p2p|peerflix|jackett|knaben|nyaa|1337x|yts\b')
          .hasMatch(lower);
  if (check != null && (check.streams ?? 0) > 0) {
    torrent = (check.torrentStreams ?? 0) >= (check.httpStreams ?? 0);
  }
  if (pro['streams'] == 'direct') torrent = false;

  final browsable =
      res.contains('catalog') && m.catalogs.any((c) => c.isBrowsable);
  final catalogsWork =
      browsable && (check == null || (check.catalogMetas ?? 0) > 0);
  final searchOnly = res.contains('catalog') &&
      m.catalogs.isNotEmpty &&
      !m.catalogs.any((c) => c.isBrowsable);
  final needsSetup = a.needsSetup || (check?.placeholder ?? false);

  final kinds = <AddonPurpose>{
    if (catalogsWork) AddonPurpose.catalogs,
    if (searchOnly) AddonPurpose.searchOnly,
    if (hasStream && needsDebrid) AddonPurpose.debrid,
    if (hasStream && !needsDebrid)
      torrent ? AddonPurpose.streamsTorrent : AddonPurpose.streamsDirect,
    if (res.contains('subtitles')) AddonPurpose.subtitles,
    if (res.contains('meta') && !hasStream && !browsable) AddonPurpose.metadata,
    if (res.contains('addon_catalog')) AddonPurpose.features,
    if (types.contains('tv')) AddonPurpose.tv,
    if (types.contains('anime')) AddonPurpose.anime,
    if (languages.isNotEmpty || pro['category'] == 'regional')
      AddonPurpose.regional,
  };
  final hinted = AddonPurpose.byName(pro['category']?.toString());
  if (hinted != null) kinds.add(hinted);
  if (kinds.isEmpty) kinds.add(AddonPurpose.features);
  final onlyTv = types.isNotEmpty && types.every((t) => t == 'tv');
  final AddonPurpose primary = hinted ??
      <AddonPurpose>[
        if (needsDebrid) AddonPurpose.debrid,
        if (onlyTv) AddonPurpose.tv,
        AddonPurpose.streamsTorrent,
        AddonPurpose.streamsDirect,
        AddonPurpose.subtitles,
        AddonPurpose.catalogs,
        AddonPurpose.searchOnly,
        AddonPurpose.metadata,
        AddonPurpose.features,
      ].firstWhere(kinds.contains, orElse: () => kinds.first);
  return AddonProfile(
    primary: primary,
    kinds: kinds,
    types: types,
    languages: languages,
    needsSetup: needsSetup,
    needsDebrid: needsDebrid,
    check: check,
  );
}

enum AddonSort {
  popular('Popular'),
  name('Name'),
  verified('Recently verified');

  const AddonSort(this.label);
  final String label;
}

/// The Discover filters.
class AddonFilter {
  const AddonFilter({
    this.kind,
    this.type,
    this.language,
    this.needsSetup,
    this.withoutDebrid = false,
    this.showDebrid = false,
    this.verifiedOnly = false,
    this.query = '',
    this.sort = AddonSort.popular,
  });

  final AddonPurpose? kind;
  final String? type;
  final String? language;

  /// null: either; true: only ones needing setup; false: only ready ones.
  final bool? needsSetup;
  final bool withoutDebrid;

  /// "Requires debrid" add-ons are hidden unless this is on (or the Needs
  /// debrid category is picked).
  final bool showDebrid;
  final bool verifiedOnly;
  final String query;
  final AddonSort sort;

  int get activeCount => <bool>[
        type != null,
        language != null,
        needsSetup != null,
        withoutDebrid,
        showDebrid,
        verifiedOnly,
      ].where((b) => b).length;

  AddonFilter copyWith({
    Object? kind = _keep,
    Object? type = _keep,
    Object? language = _keep,
    Object? needsSetup = _keep,
    bool? withoutDebrid,
    bool? showDebrid,
    bool? verifiedOnly,
    String? query,
    AddonSort? sort,
  }) =>
      AddonFilter(
        kind: kind == _keep ? this.kind : kind as AddonPurpose?,
        type: type == _keep ? this.type : type as String?,
        language: language == _keep ? this.language : language as String?,
        needsSetup: needsSetup == _keep ? this.needsSetup : needsSetup as bool?,
        withoutDebrid: withoutDebrid ?? this.withoutDebrid,
        showDebrid: showDebrid ?? this.showDebrid,
        verifiedOnly: verifiedOnly ?? this.verifiedOnly,
        query: query ?? this.query,
        sort: sort ?? this.sort,
      );
}

const Object _keep = Object();

/// Popularity: how many lists carry it, built-ins and hosted picks first,
/// then the order the lists give (official/most-installed first).
int popularityOf(DiscoveredAddon a, int index) {
  var s = a.sources.length * 1000 - index;
  if (a.manifestUrl != null && LocalAddonHost.isLocal(a.manifestUrl!)) {
    s += 5000;
  }
  if (a.hosted != null) s += 3000;
  return s;
}

/// Filters, searches and sorts [all] (in source order).
List<(DiscoveredAddon, AddonProfile)> filterAddons(
  List<DiscoveredAddon> all,
  AddonFilter f, {
  AddonCheck? Function(DiscoveredAddon a)? checkOf,
  bool includeAdult = false,
}) {
  final words = f.query
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  final out = <(int, int, DiscoveredAddon, AddonProfile)>[];
  for (var i = 0; i < all.length; i++) {
    final a = all[i];
    if (!includeAdult && a.adult) continue;
    final p = profileOf(a, check: checkOf?.call(a));
    if (f.kind != null && !p.has(f.kind!)) continue;
    if (p.needsDebrid && !f.showDebrid && f.kind != AddonPurpose.debrid) {
      continue;
    }
    if (f.withoutDebrid && p.needsDebrid) continue;
    if (f.type != null && !p.types.contains(f.type)) continue;
    if (f.language != null && !p.languages.contains(f.language)) continue;
    if (f.needsSetup != null && p.needsSetup != f.needsSetup) continue;
    if (f.verifiedOnly && !p.verified) continue;
    var score = 0;
    if (words.isNotEmpty) {
      final name = a.name.toLowerCase();
      final hay = <String>[
        name,
        a.description.toLowerCase(),
        a.id.toLowerCase(),
        ...a.types,
        for (final c in a.manifest?.catalogs ?? const <ManifestCatalog>[])
          c.name.toLowerCase(),
        for (final k in p.kinds) k.label.toLowerCase(),
      ].join(' ');
      if (!words.every(hay.contains)) continue;
      score = words.where(name.contains).length * 10 +
          (name.startsWith(words.first) ? 5 : 0);
    }
    out.add((score, popularityOf(a, i), a, p));
  }
  int cmp((int, int, DiscoveredAddon, AddonProfile) x,
      (int, int, DiscoveredAddon, AddonProfile) y) {
    if (x.$1 != y.$1) return y.$1.compareTo(x.$1);
    switch (f.sort) {
      case AddonSort.popular:
        return y.$2.compareTo(x.$2);
      case AddonSort.name:
        return x.$3.name.toLowerCase().compareTo(y.$3.name.toLowerCase());
      case AddonSort.verified:
        final a = x.$4.verified ? x.$4.check!.at : 0;
        final b = y.$4.verified ? y.$4.check!.at : 0;
        return a != b ? b.compareTo(a) : y.$2.compareTo(x.$2);
    }
  }

  out.sort(cmp);
  return <(DiscoveredAddon, AddonProfile)>[
    for (final e in out) (e.$3, e.$4),
  ];
}

/// Checks add-ons in the background (first browsable catalog, a couple of
/// public-domain sample titles for streams) and remembers the results.
class AddonChecker extends ChangeNotifier {
  AddonChecker(this.client, {this.maxAge = const Duration(days: 3)});

  static AddonChecker? _instance;
  static AddonChecker get instance =>
      _instance ??= AddonChecker(StremioClient());
  static set instance(AddonChecker c) => _instance = c;

  final StremioClient client;
  final Duration maxAge;
  static const _prefsKey = 'pro.addons.checks.v1';

  /// Night of the Living Dead (1968, public domain); Big Buck Bunny (CC BY).
  static const sampleIds = <String>['tt0063350', 'tt1254207'];

  final Map<String, AddonCheck> _checks = <String, AddonCheck>{};
  final Set<String> _running = <String>{};
  bool _loaded = false;

  AddonCheck? checkOf(DiscoveredAddon a) => _checks[a.key];

  Future<void> load([SharedPreferences? prefs]) async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await LargeStore.instance.getString(_prefsKey, prefs);
      if (raw == null) return;
      final m = jsonDecode(raw) as Map;
      for (final e in m.entries) {
        _checks[e.key as String] = AddonCheck.fromJson(e.value as Map);
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      await LargeStore.instance.setString(
          _prefsKey,
          jsonEncode(<String, Object?>{
            for (final e in _checks.entries) e.key: e.value.toJson(),
          }));
    } catch (_) {}
  }

  /// Checks one add-on now.
  Future<AddonCheck> check(DiscoveredAddon a) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final m = a.manifest;
    if (m == null || a.manifestUrl == null) {
      return _checks[a.key] = AddonCheck(at: now);
    }
    final base = addonBaseUrl(a.manifestUrl!);
    int? metas;
    int? streams, torrents, http, subs;
    bool? meta;
    var placeholder = false;
    String? error;
    var reachable = true;
    try {
      final cat = m.catalogs.where((c) => c.isBrowsable).firstOrNull;
      if (m.hasResource('catalog') && cat != null) {
        metas = (await client.catalog(base, cat.type, cat.id,
                extra: cat.defaultExtra))
            .length;
      }
      if (m.hasResource('stream') && !a.needsSetup) {
        final type = m.types.contains('movie') ? 'movie' : null;
        if (type != null && m.supports('stream', type, sampleIds.first)) {
          streams = torrents = http = 0;
          for (final id in sampleIds) {
            final list = await client.streams(base, type, id);
            final real = list.where((s) => !isPlaceholderStream(s)).toList();
            if (list.isNotEmpty && real.isEmpty) placeholder = true;
            streams = streams! + real.length;
            torrents = torrents! +
                real.where((s) => s.kind == StreamKind.torrent).length;
            http = http! + real.where((s) => s.kind == StreamKind.http).length;
          }
          if (streams! > 0) placeholder = false;
        }
      }
      if (m.hasResource('subtitles') && !a.needsSetup) {
        final type = m.types.contains('movie') ? 'movie' : 'series';
        subs = 0;
        for (final id in sampleIds) {
          if (!m.supports('subtitles', type, id)) continue;
          subs = subs! + (await client.subtitles(base, type, id)).length;
          if (subs > 0) break;
        }
      }
      if (m.hasResource('meta') && metas == null && streams == null) {
        final type = m.types.contains('movie') ? 'movie' : 'series';
        if (m.supports('meta', type, sampleIds.first)) {
          meta = await client.meta(base, type, sampleIds.first) != null;
        }
      }
    } on AddonHttpException catch (e) {
      error = e.toString();
      reachable = e.statusCode != null && e.statusCode! < 500 && metas != null;
      if (e.statusCode == 401 || e.statusCode == 403) placeholder = true;
    } catch (e) {
      error = e.toString();
      reachable = false;
    }
    final c = AddonCheck(
      at: now,
      reachable: reachable,
      catalogMetas: metas,
      streams: streams,
      torrentStreams: torrents,
      httpStreams: http,
      subtitles: subs,
      meta: meta,
      placeholder: placeholder,
      error: error,
    );
    _checks[a.key] = c;
    return c;
  }

  /// Checks the ones not checked within [maxAge], a few at a time.
  Future<void> checkAll(List<DiscoveredAddon> all,
      {int concurrency = 6, int limit = 400}) async {
    await load();
    final now = DateTime.now().millisecondsSinceEpoch;
    final todo = all
        .where((a) =>
            a.manifest != null &&
            !_running.contains(a.key) &&
            now - (_checks[a.key]?.at ?? 0) > maxAge.inMilliseconds)
        .take(limit)
        .toList();
    if (todo.isEmpty) return;
    _running.addAll(todo.map((a) => a.key));
    var i = 0;
    Future<void> worker() async {
      while (i < todo.length) {
        final a = todo[i++];
        try {
          await check(a);
        } catch (_) {}
        _running.remove(a.key);
        if (i % 10 == 0) notifyListeners();
      }
    }

    await Future.wait(<Future<void>>[
      for (var w = 0; w < concurrency; w++) worker(),
    ]);
    notifyListeners();
    await _save();
  }

  @visibleForTesting
  void put(String key, AddonCheck c) {
    _checks[key] = c;
    notifyListeners();
  }
}
