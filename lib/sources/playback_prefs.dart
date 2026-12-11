import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart' show sharedPrefsSingleton;
import '../desktop/platform.dart';
import '../cloud/profile_storage.dart';

enum TorrentCacheLocation { internal, external }

/// Settings for picking sources on Play and for torrent streaming.
class PlaybackPrefs extends ChangeNotifier {
  PlaybackPrefs();

  static const _key = 'fqpro_playback_v1';
  static const personalKey = 'azonne.playback.personal.v1';
  static const _personalFields = {
    'autoPlay',
    'countdownSeconds',
    'maxHeight',
    'preferredLanguages',
    'excludeCam',
    'sourceTimeoutSeconds',
    'softTimeoutSeconds',
    'autoUpgrade',
    'minSeeders',
    'stallSeconds',
    'autoSkipIntro',
    'autoSkipCredits',
    'torrentsEnabled',
    'allowDirect',
    'allowDebrid',
    'allowUsenet',
    'preferUsenet',
    'preferDebrid',
    'debridCachedOnly',
    'searchOff',
    'autoPlayOff',
    'seenSources',
  };

  /// The app's instance; tests make their own.
  static final PlaybackPrefs instance = PlaybackPrefs();

  bool _loaded = false;
  bool get loaded => _loaded;

  // Sources
  bool autoPlay = true;
  int countdownSeconds = 5;

  /// Highest resolution to auto-pick; null: no cap.
  int? maxHeight;

  /// Cap on mobile data; null: same as [maxHeight].
  int? maxHeightOnMobileData = 1080;
  List<String> preferredLanguages = <String>[];
  bool excludeCam = true;

  /// Hard limit per source (4.5.0: 8 s, was 15 s). The chooser decides
  /// earlier: on a good match in the right language, or after
  /// [softTimeoutSeconds] with the best so far.
  int sourceTimeoutSeconds = 8;
  int softTimeoutSeconds = 4;

  /// Start the built-in stream at once and switch to a better torrent in
  /// the same language when it is ready (4.5.0).
  bool autoUpgrade = true;
  int minSeeders = 3;

  /// 4.7.0 item S: pick the best stream the measured connection carries
  /// (bitrate x 1.3 within the speed test result).
  bool limitQualityToConnection = true;

  /// Run the start-up speed test on mobile data too (capped at ~25 MB).
  bool speedTestOnMobile = true;

  /// 4.7.0 item I: skip the intro by itself from the second episode of a
  /// season the user watches (the first one plays it, with a Skip button).
  bool autoSkipIntro = true;

  /// At the credits of an episode: count down into the next one by itself.
  bool autoSkipCredits = true;

  /// Seconds the player may sit buffering at start before the next source.
  int stallSeconds = 30;

  // Torrents
  bool torrentsEnabled = true;
  bool torrentNoticeAccepted = false;
  TorrentCacheLocation cacheLocation = TorrentCacheLocation.internal;
  int cacheMaxMb = 4096;
  bool autoClearCache = true;

  /// Resume cache (4.5.0 item 6): Continue Watching under 8 days old
  /// reuses its last source; torrents watched over 60 s stay on disk up to
  /// this budget (a soft quota: never past the free space minus 2 GB).
  bool resumeCacheEnabled = true;
  int resumeCacheGb = 50;

  /// KB/s; 0: no limit; -1: no upload at all.
  int uploadLimitKBs = 0;

  /// Keep sharing a file after it has fully downloaded.
  bool seedAfterFinish = false;
  bool wifiOnly = false;
  int maxConnections = 55;

  /// Kinds of link to use at all (torrents: [torrentsEnabled]).
  bool allowDirect = true;
  bool allowDebrid = true;
  bool allowUsenet = true;
  bool preferUsenet = true;
  bool preferDebrid = true;
  bool debridCachedOnly = true;

  /// Source keys (`builtin:<code>`, `addon:<id>`) left out of the search.
  Set<String> searchOff = <String>{};

  /// Source keys searched and listed but never auto-played.
  Set<String> autoPlayOff = <String>{};

  /// Every source seen so far (key → name), for the selection screen.
  Map<String, String> seenSources = <String, String>{};

  bool searches(String key) => !searchOff.contains(key);
  bool autoPlays(String key) => !autoPlayOff.contains(key);

  Map<String, Object?> toJson() => <String, Object?>{
    'autoPlay': autoPlay,
    'countdownSeconds': countdownSeconds,
    'maxHeight': maxHeight,
    'maxHeightOnMobileData': maxHeightOnMobileData,
    'preferredLanguages': preferredLanguages,
    'excludeCam': excludeCam,
    'v': 450,
    'sourceTimeoutSeconds': sourceTimeoutSeconds,
    'softTimeoutSeconds': softTimeoutSeconds,
    'autoUpgrade': autoUpgrade,
    'minSeeders': minSeeders,
    'stallSeconds': stallSeconds,
    'limitQualityToConnection': limitQualityToConnection,
    'speedTestOnMobile': speedTestOnMobile,
    'autoSkipIntro': autoSkipIntro,
    'autoSkipCredits': autoSkipCredits,
    'torrentsEnabled': torrentsEnabled,
    'torrentNoticeAccepted': torrentNoticeAccepted,
    'cacheLocation': cacheLocation.name,
    'cacheMaxMb': cacheMaxMb,
    'autoClearCache': autoClearCache,
    'resumeCacheEnabled': resumeCacheEnabled,
    'resumeCacheGb': resumeCacheGb,
    'uploadLimitKBs': uploadLimitKBs,
    'seedAfterFinish': seedAfterFinish,
    'wifiOnly': wifiOnly,
    'maxConnections': maxConnections,
    'allowDirect': allowDirect,
    'allowDebrid': allowDebrid,
    'allowUsenet': allowUsenet,
    'preferUsenet': preferUsenet,
    'preferDebrid': preferDebrid,
    'debridCachedOnly': debridCachedOnly,
    'searchOff': searchOff.toList()..sort(),
    'autoPlayOff': autoPlayOff.toList()..sort(),
    'seenSources': seenSources,
  };

  void _fromJson(Map<String, Object?> m) {
    T v<T>(String k, T fallback) => m[k] is T ? m[k] as T : fallback;
    autoPlay = v('autoPlay', autoPlay);
    countdownSeconds = v('countdownSeconds', countdownSeconds).clamp(0, 30);
    maxHeight = m.containsKey('maxHeight') ? m['maxHeight'] as int? : maxHeight;
    maxHeightOnMobileData = m.containsKey('maxHeightOnMobileData')
        ? m['maxHeightOnMobileData'] as int?
        : maxHeightOnMobileData;
    preferredLanguages = <String>[
      for (final l in (m['preferredLanguages'] as List?) ?? const <Object?>[])
        if (l is String) l,
    ];
    excludeCam = v('excludeCam', excludeCam);
    sourceTimeoutSeconds = v(
      'sourceTimeoutSeconds',
      sourceTimeoutSeconds,
    ).clamp(3, 60);
    // Saved before 4.5.0 with the old 15 s default: the new default.
    if (m['v'] == null && sourceTimeoutSeconds == 15) sourceTimeoutSeconds = 8;
    softTimeoutSeconds = v(
      'softTimeoutSeconds',
      softTimeoutSeconds,
    ).clamp(1, sourceTimeoutSeconds);
    autoUpgrade = v('autoUpgrade', autoUpgrade);
    minSeeders = v('minSeeders', minSeeders).clamp(0, 1000);
    stallSeconds = v('stallSeconds', stallSeconds).clamp(10, 180);
    limitQualityToConnection = v(
      'limitQualityToConnection',
      limitQualityToConnection,
    );
    speedTestOnMobile = v('speedTestOnMobile', speedTestOnMobile);
    autoSkipIntro = v('autoSkipIntro', autoSkipIntro);
    autoSkipCredits = v('autoSkipCredits', autoSkipCredits);
    torrentsEnabled = v('torrentsEnabled', torrentsEnabled);
    torrentNoticeAccepted = v('torrentNoticeAccepted', torrentNoticeAccepted);
    cacheLocation = TorrentCacheLocation.values.firstWhere(
      (l) => l.name == m['cacheLocation'],
      orElse: () => cacheLocation,
    );
    cacheMaxMb = v('cacheMaxMb', cacheMaxMb).clamp(256, 512000);
    autoClearCache = v('autoClearCache', autoClearCache);
    resumeCacheEnabled = v('resumeCacheEnabled', resumeCacheEnabled);
    resumeCacheGb = v('resumeCacheGb', resumeCacheGb).clamp(1, 2000);
    uploadLimitKBs = v('uploadLimitKBs', uploadLimitKBs);
    seedAfterFinish = v('seedAfterFinish', seedAfterFinish);
    wifiOnly = v('wifiOnly', wifiOnly);
    maxConnections = v('maxConnections', maxConnections).clamp(5, 200);
    allowDirect = v('allowDirect', allowDirect);
    allowDebrid = v('allowDebrid', allowDebrid);
    allowUsenet = v('allowUsenet', allowUsenet);
    preferUsenet = v('preferUsenet', preferUsenet);
    preferDebrid = v('preferDebrid', preferDebrid);
    debridCachedOnly = v('debridCachedOnly', debridCachedOnly);
    Set<String> keys(Object? l) => <String>{
      if (l is List)
        for (final k in l)
          if (k is String) k,
    };
    searchOff = keys(m['searchOff']);
    autoPlayOff = keys(m['autoPlayOff']);
    final seen = m['seenSources'];
    seenSources = <String, String>{
      if (seen is Map)
        for (final e in seen.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
    };
  }

  /// Remembers [jobs]' names for the selection screen; saves only if new.
  Future<void> noteSources(Map<String, String> sources) async {
    var changed = false;
    for (final e in sources.entries) {
      if (seenSources[e.key] != e.value) {
        seenSources[e.key] = e.value;
        changed = true;
      }
    }
    if (changed) await update((_) {});
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _fromJson(PlaybackPrefs().toJson());
    final raw = prefs.getString(_key);
    if (raw != null) {
      try {
        _fromJson(Map<String, Object?>.from(jsonDecode(raw) as Map));
      } catch (_) {}
    }
    if (isDesktop) {
      // A signed-in viewer inherits device constraints, never another viewer's
      // personal playback choices. Guest settings retain the legacy values.
      if (ProfileStorage.profileId != null) {
        final defaults = PlaybackPrefs().toJson();
        _fromJson({
          ...toJson(),
          for (final key in _personalFields) key: defaults[key],
        });
      }
      final personal = sharedPrefsSingleton.getString(personalKey);
      if (personal != null) {
        try {
          final fields = Map<String, Object?>.from(jsonDecode(personal) as Map);
          _fromJson({
            ...toJson(),
            for (final key in _personalFields)
              if (fields.containsKey(key)) key: fields[key],
          });
        } catch (_) {}
      }
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> ensureLoaded() async {
    if (!_loaded) await load();
  }

  /// Applies [change] and saves.
  Future<void> update(void Function(PlaybackPrefs p) change) async {
    change(this);
    notifyListeners();
    final values = toJson();
    if (isDesktop) {
      await sharedPrefsSingleton.setString(
        personalKey,
        jsonEncode({for (final key in _personalFields) key: values[key]}),
      );
    }
    final prefs = await SharedPreferences.getInstance();
    // Keep the legacy guest choices while updating machine-specific settings.
    if (isDesktop && ProfileStorage.profileId != null) {
      Map<String, dynamic> guest = {};
      try {
        guest = Map<String, dynamic>.from(
          jsonDecode(prefs.getString(_key) ?? '{}') as Map,
        );
      } catch (_) {}
      for (final key in _personalFields) {
        if (guest.containsKey(key)) {
          values[key] = guest[key];
        } else {
          values.remove(key);
        }
      }
    }
    await prefs.setString(_key, jsonEncode(values));
  }

  /// The cap in force on this network.
  int? capFor({required bool mobileData}) {
    if (!mobileData) return maxHeight;
    final m = maxHeightOnMobileData;
    final c = maxHeight;
    if (m == null) return c;
    if (c == null) return m;
    return m < c ? m : c;
  }

  @visibleForTesting
  void resetForTest() {
    _fromJson(PlaybackPrefs().toJson());
    torrentNoticeAccepted = false;
    _loaded = true;
  }
}
